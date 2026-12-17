/// M3U / M3U8 playlist parsing, detected by CONTENT, never by file
/// extension: a `.txt` link serving `#EXTM3U…` is a playlist, a
/// `.m3u8` link serving HTML is not.
///
/// Three shapes are distinguished, because they mean different things
/// to the player:
/// * [PlaylistKind.catalog] — an IPTV-style channel/track list
///   (`#EXTINF` entries). Many entries, each independently playable.
/// * [PlaylistKind.hlsMaster] — ONE HLS stream offered at several
///   bitrates (`#EXT-X-STREAM-INF` variants). [ParsedPlaylist.entries]
///   is empty; pick [ParsedPlaylist.bestVariant] and fetch it.
/// * [PlaylistKind.hlsMedia] — ONE HLS stream's segment list
///   (`#EXT-X-TARGETDURATION` + segments). Entries empty; live when
///   there is no `#EXT-X-ENDLIST`.
///
/// The parser itself performs no network or safety checks: resolve /
/// validate entry URLs with SafeUrl before fetching or playing them.
enum PlaylistKind { catalog, hlsMaster, hlsMedia, unknown }

enum PlaylistEntryKind {
  audioFile,
  videoFile,
  hlsStream,
  nestedPlaylist,
  unknown,
}

class PlaylistEntry {
  const PlaylistEntry({
    required this.title,
    required this.url,
    required this.kind,
    this.group,
    this.logoUrl,
    this.durationSeconds,
    this.tvgId,
  });

  final String title;
  final Uri url;
  final PlaylistEntryKind kind;
  final String? group;
  final Uri? logoUrl;

  /// From `#EXTINF`; null when the playlist said -1 / unknown (live).
  final int? durationSeconds;
  final String? tvgId;

  /// Route to the video player: video files and HLS streams.
  bool get isVideo =>
      kind == PlaylistEntryKind.videoFile ||
      kind == PlaylistEntryKind.hlsStream;
}

class HlsVariant {
  const HlsVariant({
    required this.url,
    this.bandwidth,
    this.resolution,
    this.codecs,
  });

  final Uri url;

  /// Bits per second from `BANDWIDTH`, when present.
  final int? bandwidth;

  /// e.g. `1280x720`, when present.
  final String? resolution;
  final String? codecs;
}

class HlsSegment {
  const HlsSegment({
    required this.url,
    required this.durationSeconds,
    required this.sequence,
  });

  final Uri url;
  final double durationSeconds;

  /// Absolute sequence: media sequence + position in the playlist.
  final int sequence;
}

class ParsedPlaylist {
  const ParsedPlaylist({
    required this.kind,
    this.entries = const [],
    this.variants = const [],
    this.segments = const [],
    this.isLive = false,
    this.hasEndList = false,
    this.keyMethod,
    this.keyUri,
    this.keyIvHex,
    this.mapUri,
    this.targetDuration,
    this.mediaSequence = 0,
    this.baseUrl,
  });

  final PlaylistKind kind;

  /// Catalog entries only; empty for HLS master/media.
  final List<PlaylistEntry> entries;

  /// HLS master variants only.
  final List<HlsVariant> variants;

  /// HLS media segments only.
  final List<HlsSegment> segments;

  /// HLS (master or media) without `#EXT-X-ENDLIST`. A master
  /// playlist has no ENDLIST of its own, so it reads as live until
  /// the chosen variant's media playlist proves VOD.
  final bool isLive;
  final bool hasEndList;

  /// `#EXT-X-KEY` / `#EXT-X-SESSION-KEY` METHOD, e.g. `AES-128`,
  /// `SAMPLE-AES`, `NONE`; null when no key tag was present.
  final String? keyMethod;
  final Uri? keyUri;

  /// Key IV as hex without the `0x` prefix, lower-case.
  final String? keyIvHex;

  /// `#EXT-X-MAP` init-segment URI (fMP4), resolved vs base.
  final Uri? mapUri;
  final int? targetDuration;
  final int mediaSequence;
  final Uri? baseUrl;

  /// True when encryption is something other than plain AES-128
  /// (SAMPLE-AES, FairPlay / Widevine / PlayReady identifiers, …):
  /// Btmus cannot decrypt it and must say so instead of failing
  /// silently in the player.
  bool get isDrmProtected {
    final method = keyMethod?.trim().toUpperCase();
    return method != null &&
        method.isNotEmpty &&
        method != 'NONE' &&
        method != 'AES-128';
  }

  /// Highest-bandwidth variant (first one wins ties / missing
  /// bandwidths); null when there are no variants.
  HlsVariant? get bestVariant {
    HlsVariant? best;
    for (final variant in variants) {
      if (best == null || (variant.bandwidth ?? -1) > (best.bandwidth ?? -1)) {
        best = variant;
      }
    }
    return best;
  }

  /// Distinct catalog groups in first-seen order.
  List<String> get groups {
    final seen = <String>{};
    final result = <String>[];
    for (final entry in entries) {
      final group = entry.group;
      if (group != null && group.isNotEmpty && seen.add(group)) {
        result.add(group);
      }
    }
    return result;
  }
}

abstract final class M3uParser {
  /// Hard limits, enforced with [FormatException]: a hostile or
  /// broken "playlist" must not exhaust memory.
  static const int maxLineLength = 16384;
  static const int maxLines = 200000;
  static const int maxContentLength = 16 * 1024 * 1024;

  static const _audioExts = {
    'mp3',
    'm4a',
    'aac',
    'flac',
    'ogg',
    'wav',
    'opus',
  };
  static const _videoExts = {'mp4', 'mov', 'mkv', 'webm', 'ts', 'm4v'};

  /// Content detection: a `#EXTM3U`, `#EXTINF` or `#EXT-X-` tag among
  /// the first 20 non-empty lines. Extension is never consulted.
  static bool isPlaylistContent(String content) {
    var checked = 0;
    for (final raw in _lines(content)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (++checked > 20) return false;
      if (_isMarker(line)) return true;
    }
    return false;
  }

  /// Parses [content], resolving relative entry / logo / variant /
  /// segment / key / map URLs against [baseUrl] when given.
  /// Throws [FormatException] past [maxEntries] items (entries,
  /// variants or segments) or the hard line/content limits.
  /// Non-playlist content yields [PlaylistKind.unknown], empty.
  static ParsedPlaylist parse(
    String content, {
    Uri? baseUrl,
    int maxEntries = 10000,
  }) {
    if (maxEntries <= 0) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'must be positive');
    }
    if (content.length > maxContentLength) {
      throw const FormatException('Playlist is too large.');
    }
    final lines = _lines(content);
    if (lines.length > maxLines) {
      throw const FormatException('Playlist has too many lines.');
    }
    for (final line in lines) {
      if (line.length > maxLineLength) {
        throw const FormatException('Playlist has an absurdly long line.');
      }
    }

    // Pass 1: shape detection. #EXTINF means catalog entries OR HLS
    // segments — only the surrounding tags tell which.
    var hasExtM3u = false;
    var hasExtInf = false;
    var hasStreamInf = false;
    var hasTargetDuration = false;
    var hasMediaSequence = false;
    var hasEndList = false;
    var hasMap = false;
    var hasKey = false;
    for (final raw in lines) {
      final line = raw.trim();
      if (!line.startsWith('#')) continue;
      final upper = line.toUpperCase();
      if (upper.startsWith('#EXTM3U')) hasExtM3u = true;
      if (upper.startsWith('#EXTINF')) hasExtInf = true;
      if (upper.startsWith('#EXT-X-STREAM-INF')) hasStreamInf = true;
      if (upper.startsWith('#EXT-X-TARGETDURATION')) hasTargetDuration = true;
      if (upper.startsWith('#EXT-X-MEDIA-SEQUENCE')) hasMediaSequence = true;
      if (upper.startsWith('#EXT-X-ENDLIST')) hasEndList = true;
      if (upper.startsWith('#EXT-X-MAP')) hasMap = true;
      if (upper.startsWith('#EXT-X-KEY') ||
          upper.startsWith('#EXT-X-SESSION-KEY')) {
        hasKey = true;
      }
    }

    final PlaylistKind kind;
    if (hasStreamInf) {
      kind = PlaylistKind.hlsMaster;
    } else if (hasTargetDuration ||
        hasMediaSequence ||
        hasEndList ||
        hasMap ||
        (hasKey && hasExtInf)) {
      kind = PlaylistKind.hlsMedia;
    } else if (hasExtInf || hasExtM3u) {
      kind = PlaylistKind.catalog;
    } else {
      return ParsedPlaylist(kind: PlaylistKind.unknown, baseUrl: baseUrl);
    }

    // Pass 2: collect.
    final entries = <PlaylistEntry>[];
    final variants = <HlsVariant>[];
    final segmentUrls = <Uri>[];
    final segmentDurations = <double>[];
    String? keyMethod;
    Uri? keyUri;
    String? keyIvHex;
    Uri? mapUri;
    int? targetDuration;
    var mediaSequence = 0;
    String? currentGroup;
    _PendingEntry? pendingEntry;
    Map<String, String>? pendingVariant;
    double? pendingSegmentDuration;

    void checkLimit(int count) {
      if (count > maxEntries) {
        throw FormatException(
          'Playlist has more than $maxEntries entries.',
        );
      }
    }

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (!line.startsWith('#')) {
        final url = _resolve(line, baseUrl);
        switch (kind) {
          case PlaylistKind.catalog:
            final pending = pendingEntry;
            pendingEntry = null;
            entries.add(
              pending == null
                  ? PlaylistEntry(
                      title: _titleFromUrl(url, line),
                      url: url,
                      kind: classifyUrl(url),
                      group: currentGroup,
                    )
                  : PlaylistEntry(
                      title: pending.title.isNotEmpty
                          ? pending.title
                          : _titleFromUrl(url, line),
                      url: url,
                      kind: classifyUrl(url),
                      group: pending.group ?? currentGroup,
                      logoUrl: pending.logoUrl,
                      durationSeconds: pending.durationSeconds,
                      tvgId: pending.tvgId,
                    ),
            );
            checkLimit(entries.length);
          case PlaylistKind.hlsMaster:
            final attrs = pendingVariant;
            pendingVariant = null;
            if (attrs != null) {
              variants.add(
                HlsVariant(
                  url: url,
                  bandwidth: int.tryParse(attrs['bandwidth'] ?? ''),
                  resolution: _emptyToNull(attrs['resolution']),
                  codecs: _emptyToNull(attrs['codecs']),
                ),
              );
              checkLimit(variants.length);
            }
          case PlaylistKind.hlsMedia:
            final duration = pendingSegmentDuration;
            pendingSegmentDuration = null;
            if (duration != null) {
              segmentUrls.add(url);
              segmentDurations.add(duration);
              checkLimit(segmentUrls.length);
            }
          case PlaylistKind.unknown:
            break;
        }
        continue;
      }

      final upper = line.toUpperCase();
      if (upper.startsWith('#EXTINF')) {
        final rest = line.substring(line.indexOf(':') + 1);
        final parsed = _parseExtInf(rest, baseUrl);
        if (kind == PlaylistKind.hlsMedia) {
          pendingSegmentDuration = parsed.duration ?? 0;
        } else if (kind == PlaylistKind.catalog) {
          pendingEntry = parsed;
        }
      } else if (upper.startsWith('#EXT-X-STREAM-INF')) {
        pendingVariant = _parseAttrs(line.substring(line.indexOf(':') + 1));
      } else if (upper.startsWith('#EXTGRP')) {
        final group = line.substring(line.indexOf(':') + 1).trim();
        currentGroup = group.isEmpty ? null : group;
      } else if (upper.startsWith('#EXT-X-TARGETDURATION')) {
        targetDuration = _parseIntTag(line);
      } else if (upper.startsWith('#EXT-X-MEDIA-SEQUENCE')) {
        mediaSequence = _parseIntTag(line) ?? 0;
      } else if (upper.startsWith('#EXT-X-KEY') ||
          upper.startsWith('#EXT-X-SESSION-KEY')) {
        // First key tag wins; later rotations keep the method.
        final attrs = _parseAttrs(line.substring(line.indexOf(':') + 1));
        keyMethod ??= _emptyToNull(attrs['method']);
        final uri = _emptyToNull(attrs['uri']);
        if (keyUri == null && uri != null) keyUri = _resolve(uri, baseUrl);
        final iv = _emptyToNull(attrs['iv']);
        if (keyIvHex == null && iv != null) {
          keyIvHex = iv.toLowerCase().replaceFirst(RegExp(r'^0x'), '');
        }
      } else if (upper.startsWith('#EXT-X-MAP')) {
        final attrs = _parseAttrs(line.substring(line.indexOf(':') + 1));
        final uri = _emptyToNull(attrs['uri']);
        if (uri != null) mapUri = _resolve(uri, baseUrl);
      }
      // All other tags (#EXTM3U, #EXT-X-VERSION, #EXTVLCOPT, …) are
      // recognised-or-ignored: they never cancel a pending entry.
    }

    final segments = <HlsSegment>[
      for (var i = 0; i < segmentUrls.length; i++)
        HlsSegment(
          url: segmentUrls[i],
          durationSeconds: segmentDurations[i],
          sequence: mediaSequence + i,
        ),
    ];
    final isHls =
        kind == PlaylistKind.hlsMaster || kind == PlaylistKind.hlsMedia;
    return ParsedPlaylist(
      kind: kind,
      entries: entries,
      variants: variants,
      segments: segments,
      isLive: isHls && !hasEndList,
      hasEndList: hasEndList,
      keyMethod: keyMethod,
      keyUri: keyUri,
      keyIvHex: keyIvHex,
      mapUri: mapUri,
      targetDuration: targetDuration,
      mediaSequence: mediaSequence,
      baseUrl: baseUrl,
    );
  }

  /// Entry kind from the URL path extension (query/fragment ignored).
  static PlaylistEntryKind classifyUrl(Uri url) {
    final segments = url.pathSegments;
    if (segments.isEmpty) return PlaylistEntryKind.unknown;
    final last = segments.last;
    final dot = last.lastIndexOf('.');
    if (dot < 0 || dot == last.length - 1) return PlaylistEntryKind.unknown;
    final ext = last.substring(dot + 1).toLowerCase();
    if (_audioExts.contains(ext)) return PlaylistEntryKind.audioFile;
    if (_videoExts.contains(ext)) return PlaylistEntryKind.videoFile;
    if (ext == 'm3u8') return PlaylistEntryKind.hlsStream;
    if (ext == 'm3u') return PlaylistEntryKind.nestedPlaylist;
    return PlaylistEntryKind.unknown;
  }

  static bool _isMarker(String line) {
    final upper = line.toUpperCase();
    return upper.startsWith('#EXTM3U') ||
        upper.startsWith('#EXTINF') ||
        upper.startsWith('#EXT-X-');
  }

  static List<String> _lines(String content) {
    var text = content;
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    return text.split(RegExp(r'\r\n|\n|\r'));
  }

  static Uri _resolve(String raw, Uri? baseUrl) {
    final value = raw.trim();
    if (baseUrl != null) {
      try {
        return baseUrl.resolve(value);
      } on FormatException {
        // Fall through to a plain parse.
      }
    }
    return Uri.tryParse(value) ?? Uri.parse(Uri.encodeFull(value));
  }

  static String? _emptyToNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  static int? _parseIntTag(String line) {
    final value = line.substring(line.indexOf(':') + 1).trim();
    return int.tryParse(value) ?? double.tryParse(value)?.round();
  }

  static String _titleFromUrl(Uri url, String raw) {
    var name = '';
    if (url.pathSegments.isNotEmpty) name = url.pathSegments.last;
    if (name.isEmpty) {
      name = raw.split(RegExp(r'[/\\]')).last.split('?').first;
    }
    try {
      name = Uri.decodeComponent(name);
    } on FormatException {
      // Keep the encoded name.
    }
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    if (name.isNotEmpty) return name;
    return url.host.isNotEmpty ? url.host : raw;
  }

  /// `#EXTINF:-1 tvg-id="…" tvg-logo="…" group-title="News, World",Title`
  /// — the title comma is the first comma OUTSIDE quotes.
  static _PendingEntry _parseExtInf(String rest, Uri? baseUrl) {
    var inQuotes = false;
    var comma = -1;
    for (var i = 0; i < rest.length; i++) {
      final ch = rest[i];
      if (ch == '\\' && inQuotes) {
        i++;
      } else if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (ch == ',' && !inQuotes) {
        comma = i;
        break;
      }
    }
    final head = (comma < 0 ? rest : rest.substring(0, comma)).trim();
    var title = comma < 0 ? '' : rest.substring(comma + 1).trim();

    final space = head.indexOf(RegExp(r'\s'));
    final durationText = space < 0 ? head : head.substring(0, space);
    final attrsText = space < 0 ? '' : head.substring(space + 1);
    final duration = double.tryParse(durationText);
    final attrs = _parseAttrs(attrsText);

    if (title.isEmpty) title = attrs['tvg-name']?.trim() ?? '';
    final logo = _emptyToNull(attrs['tvg-logo']);
    return _PendingEntry(
      title: title,
      duration: duration,
      durationSeconds:
          (duration == null || duration < 0) ? null : duration.round(),
      group: _emptyToNull(attrs['group-title']),
      logoUrl: logo == null ? null : _resolve(logo, baseUrl),
      tvgId: _emptyToNull(attrs['tvg-id']),
    );
  }

  /// `key=value` pairs; values may be quoted (commas/spaces inside
  /// quotes are kept) or bare (ending at space or comma). Keys are
  /// lower-cased.
  static Map<String, String> _parseAttrs(String text) {
    final attrs = <String, String>{};
    var i = 0;
    while (i < text.length) {
      while (i < text.length &&
          (text[i] == ' ' || text[i] == '\t' || text[i] == ',')) {
        i++;
      }
      if (i >= text.length) break;
      final eq = text.indexOf('=', i);
      if (eq < 0) break;
      final key = text.substring(i, eq).trim().toLowerCase();
      i = eq + 1;
      String value;
      if (i < text.length && text[i] == '"') {
        final end = text.indexOf('"', i + 1);
        if (end < 0) {
          value = text.substring(i + 1);
          i = text.length;
        } else {
          value = text.substring(i + 1, end);
          i = end + 1;
        }
      } else {
        final start = i;
        while (i < text.length &&
            text[i] != ' ' &&
            text[i] != '\t' &&
            text[i] != ',') {
          i++;
        }
        value = text.substring(start, i);
      }
      if (key.isNotEmpty) attrs[key] = value;
    }
    return attrs;
  }
}

class _PendingEntry {
  const _PendingEntry({
    required this.title,
    required this.duration,
    required this.durationSeconds,
    required this.group,
    required this.logoUrl,
    required this.tvgId,
  });

  final String title;
  final double? duration;
  final int? durationSeconds;
  final String? group;
  final Uri? logoUrl;
  final String? tvgId;
}
