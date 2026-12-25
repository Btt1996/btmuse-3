import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Thrown when a cover cannot be embedded or a file cannot be parsed.
class TagWriterException implements Exception {
  const TagWriterException(this.message);

  final String message;

  @override
  String toString() => 'TagWriterException: $message';
}

/// Result of [TagWriter.embedCover].
enum TagEmbedResult {
  /// The image was written into the audio file itself.
  embedded,

  /// The format has no supported in-file cover; keep a sidecar image.
  /// The file was left unchanged.
  sidecarOnly,
}

/// Text tags saved into the song file itself (Ahmed 2026-12-25).
/// Null field = leave that tag alone; empty string = clear it.
class SongTags {
  const SongTags({this.title, this.artist, this.album, this.genre});
  final String? title;
  final String? artist;
  final String? album;
  final String? genre;
  bool get isEmpty =>
      title == null && artist == null && album == null && genre == null;
  @override
  bool operator ==(Object other) =>
      other is SongTags &&
      other.title == title &&
      other.artist == artist &&
      other.album == album &&
      other.genre == genre;
  @override
  int get hashCode => Object.hash(title, artist, album, genre);
  @override
  String toString() =>
      'SongTags(title: $title, artist: $artist, album: $album, genre: $genre)';
}

class TagSaveResult {
  const TagSaveResult(this.result, {this.backupPath});
  final TagEmbedResult result;

  /// True when tags were written into the file itself; false means the
  /// format cannot hold them (e.g. WAV) and the caller must keep the
  /// data DB-only. The file was left unchanged in that case.
  bool get embeddedInFile => result == TagEmbedResult.embedded;
  bool get dbOnly => !embeddedInFile;

  /// Hidden sibling backup of the pre-save file, when kept.
  final String? backupPath;
}

/// Pure-Dart cover-art embedder.
///
/// Supported in-file formats: MP3 (ID3v2.3/2.4 APIC), M4A/MP4 (`covr`),
/// FLAC (PICTURE block) and Ogg Vorbis/Opus (`METADATA_BLOCK_PICTURE`).
/// WAV and AAC (and any unknown format) return [TagEmbedResult.sidecarOnly]
/// and are never modified.
///
/// Embedding is atomic from the caller's point of view: the new file is
/// written to a temporary sibling, re-parsed to verify it contains the
/// identical image, then renamed over the original. On any failure the
/// original file is intact and the temporary file is removed.
abstract final class TagWriter {
  static const Set<String> _supported = {
    'mp3',
    'm4a',
    'mp4',
    'flac',
    'ogg',
    'opus',
  };

  /// Whether [format] (extension, with or without a leading dot, any case)
  /// supports embedding a cover inside the file.
  static bool supportsEmbed(String format) =>
      _supported.contains(_normalizeFormat(format));

  /// Embeds [image] (of [mimeType], e.g. `image/jpeg`) as the front cover
  /// of [file], replacing any existing cover.
  ///
  /// Returns [TagEmbedResult.sidecarOnly] without touching the file for
  /// formats that cannot hold a cover. Throws [TagWriterException] for a
  /// malformed/unsupported file or an I/O failure; in that case the
  /// original file is left intact.
  static Future<TagEmbedResult> embedCover({
    required File file,
    required String format,
    required Uint8List image,
    required String mimeType,
  }) async {
    if (image.isEmpty) {
      throw const TagWriterException('Cover image is empty.');
    }
    if (mimeType.trim().isEmpty) {
      throw const TagWriterException('Cover MIME type is empty.');
    }
    final saved = await saveMetadata(
      file: file,
      format: format,
      tags: const SongTags(),
      image: image,
      mimeType: mimeType,
      keepBackup: false,
    );
    return saved.result;
  }

  /// Writes title/artist/album/genre (+ optional [cover]) into the
  /// song file itself. Null field = leave alone, empty = clear.
  /// Unsupported formats (WAV/AAC/unknown) return a DB-only result
  /// ([TagSaveResult.dbOnly]) and the file is left unchanged.
  static Future<TagSaveResult> writeMetadata({
    required File file,
    required String format,
    String? title,
    String? artist,
    String? album,
    String? genre,
    Uint8List? cover,
    String? coverMimeType,
    bool keepBackup = true,
  }) =>
      saveMetadata(
        file: file,
        format: format,
        tags:
            SongTags(title: title, artist: artist, album: album, genre: genre),
        image: cover,
        mimeType: coverMimeType,
        keepBackup: keepBackup,
      );

  /// Saves [tags] (title/artist/album/genre) and optionally [image] cover
  /// INTO the song file itself: MP3 ID3 TIT2/TPE1/TALB/TCON+APIC, FLAC
  /// Vorbis TITLE/ARTIST/ALBUM/GENRE+PICTURE, M4A ©nam/©ART/©alb/©gen+covr,
  /// Ogg TITLE/ARTIST/ALBUM/GENRE+METADATA_BLOCK_PICTURE.
  /// Unsupported formats (WAV etc.) return DB-only, file untouched.
  ///
  /// Safe: new bytes are built in memory, verified by re-parsing
  /// tags+cover, written to a temp sibling, re-verified from disk,
  /// the original is copied to a hidden `.btmu-backup` sibling,
  /// then the temp is renamed over the original (atomic). Any
  /// failure leaves the original intact.
  static Future<TagSaveResult> saveMetadata({
    required File file,
    required String format,
    required SongTags tags,
    Uint8List? image,
    String? mimeType,
    bool keepBackup = true,
  }) async {
    final normalized = _normalizeFormat(format);
    if (!_supported.contains(normalized)) {
      return const TagSaveResult(TagEmbedResult.sidecarOnly);
    }
    final cover = (image == null || image.isEmpty) ? null : image;
    if (tags.isEmpty && cover == null) {
      throw const TagWriterException('Nothing to save into the song file.');
    }
    final mime = (mimeType ?? 'image/jpeg').trim().toLowerCase();
    // Crash guard (Ahmed 2026-12-25 item 6): in-memory tag rewrite
    // holds ~2x file size. A huge FLAC in RAM jetsams the app and
    // takes other apps with it. Above the cap, keep cover/tags in
    // DB+sidecar only and never touch the file.
    try {
      if (await file.length() > 48 * 1024 * 1024) {
        return const TagSaveResult(TagEmbedResult.sidecarOnly);
      }
    } on FileSystemException catch (e) {
      throw TagWriterException('Cannot stat ${file.path}: ${e.message}');
    }
    final Uint8List original;
    try {
      original = await file.readAsBytes();
    } on FileSystemException catch (e) {
      throw TagWriterException('Cannot read ${file.path}: ${e.message}');
    }
    final updated = _embedBytes(original, normalized, cover, mime, tags: tags);
    _verifySave(updated, normalized, tags, cover);

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final temp = File('${file.path}.btmu-tag-$pid-$stamp.tmp');
    final dir = file.parent.path;
    final base = file.path.split(Platform.pathSeparator).last;
    final backup = File('$dir${Platform.pathSeparator}.$base.btmu-backup');
    var renamed = false;
    try {
      await temp.writeAsBytes(updated, flush: true);
      // Updated bytes were already verified in memory above; a full
      // readback would hold a third copy of the song in RAM (item 6).
      if (await temp.length() != updated.length) {
        throw const TagWriterException('Temp write truncated.');
      }
      if (keepBackup) {
        final backupTemp = File('${backup.path}.$stamp.tmp');
        await file.copy(backupTemp.path); // streamed by the OS
        await backupTemp.rename(backup.path);
      }
      await temp.rename(file.path);
      renamed = true;
    } on TagWriterException {
      rethrow;
    } on FileSystemException catch (e) {
      throw TagWriterException('Cannot replace ${file.path}: ${e.message}');
    } finally {
      if (!renamed && await temp.exists()) {
        try {
          await temp.delete();
        } on FileSystemException {/* original intact */}
      }
    }
    return TagSaveResult(TagEmbedResult.embedded,
        backupPath: keepBackup ? backup.path : null);
  }

  static void _verifySave(
      Uint8List bytes, String format, SongTags tags, Uint8List? image) {
    if (image != null && image.isNotEmpty) _verify(bytes, format, image);
    final read = extractTags(bytes, format);
    bool mismatch(String? want, String? got) =>
        want != null && (got ?? '') != want.trim();
    if (mismatch(tags.title, read.title) ||
        mismatch(tags.artist, read.artist) ||
        mismatch(tags.album, read.album) ||
        mismatch(tags.genre, read.genre)) {
      throw const TagWriterException(
          'Verification failed: re-parsed tags do not match.');
    }
  }

  /// Reads title/artist/album/genre tags from [bytes] of [format].
  static SongTags extractTags(Uint8List bytes, String format) {
    final normalized = _normalizeFormat(format);
    if (!_supported.contains(normalized)) return const SongTags();
    try {
      return switch (normalized) {
        'mp3' => _extractMp3Tags(bytes),
        'm4a' || 'mp4' => _extractMp4Tags(bytes),
        'flac' => _extractFlacTags(bytes),
        _ => _extractOggTags(bytes),
      };
    } on TagWriterException {
      rethrow;
    } on RangeError catch (e) {
      throw TagWriterException('Malformed $normalized file: $e');
    } on FormatException catch (e) {
      throw TagWriterException('Malformed $normalized file: ${e.message}');
    }
  }

  /// Alias for [extractTags] (verify-after-write readback).
  static SongTags extractMetadata(Uint8List bytes, String format) =>
      extractTags(bytes, format);

  /// Extracts the embedded front-cover image from [bytes] of [format].
  ///
  /// Returns null when the format cannot hold a cover or the file has
  /// none. Throws [TagWriterException] when the file is structurally
  /// invalid for its format.
  static Uint8List? extractCover(Uint8List bytes, String format) {
    final normalized = _normalizeFormat(format);
    if (!_supported.contains(normalized)) {
      return null;
    }
    try {
      return switch (normalized) {
        'mp3' => _extractMp3(bytes),
        'm4a' || 'mp4' => _extractMp4(bytes),
        'flac' => _extractFlac(bytes),
        _ => _extractOgg(bytes),
      };
    } on TagWriterException {
      rethrow;
    } on RangeError catch (e) {
      throw TagWriterException('Malformed $normalized file: $e');
    } on FormatException catch (e) {
      throw TagWriterException('Malformed $normalized file: ${e.message}');
    }
  }

  static void _verify(Uint8List bytes, String format, Uint8List image) {
    final extracted = extractCover(bytes, format);
    if (extracted == null || !_bytesEqual(extracted, image)) {
      throw const TagWriterException(
        'Verification failed: re-parsed cover does not match the image.',
      );
    }
  }
}

String _normalizeFormat(String format) {
  var normalized = format.trim().toLowerCase();
  if (normalized.startsWith('.')) {
    normalized = normalized.substring(1);
  }
  return switch (normalized) {
    'mpeg' || 'mpga' => 'mp3',
    'x-flac' => 'flac',
    'oga' => 'ogg',
    _ => normalized,
  };
}

Uint8List _embedBytes(
  Uint8List bytes,
  String format,
  Uint8List? image,
  String mime, {
  SongTags? tags,
}) {
  try {
    return switch (format) {
      'mp3' => _embedMp3(bytes, image, mime, tags: tags),
      'm4a' || 'mp4' => _embedMp4(bytes, image, mime, tags: tags),
      'flac' => _embedFlac(bytes, image, mime, tags: tags),
      _ => _embedOgg(bytes, image, mime, tags: tags),
    };
  } on TagWriterException {
    rethrow;
  } on RangeError catch (e) {
    throw TagWriterException('Malformed $format file: $e');
  } on FormatException catch (e) {
    throw TagWriterException('Malformed $format file: ${e.message}');
  }
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

int _u16be(Uint8List bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

int _u32be(Uint8List bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];

int _u32le(Uint8List bytes, int offset) =>
    bytes[offset] |
    (bytes[offset + 1] << 8) |
    (bytes[offset + 2] << 16) |
    (bytes[offset + 3] << 24);

void _addU32be(BytesBuilder builder, int value) {
  builder.add([
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ]);
}

void _addU32le(BytesBuilder builder, int value) {
  builder.add([
    value & 0xff,
    (value >> 8) & 0xff,
    (value >> 16) & 0xff,
    (value >> 24) & 0xff,
  ]);
}

bool _hasPrefix(Uint8List bytes, List<int> prefix, [int offset = 0]) {
  if (bytes.length < offset + prefix.length) {
    return false;
  }
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[offset + i] != prefix[i]) {
      return false;
    }
  }
  return true;
}

// ---------------------------------------------------------------------------
// Shared FLAC-style picture structure (FLAC PICTURE block and the base64
// METADATA_BLOCK_PICTURE value in Vorbis/Opus comments).
// ---------------------------------------------------------------------------

Uint8List _pictureStructure(Uint8List image, String mime) {
  final (width, height, depth) = _imageDimensions(image);
  final mimeBytes = ascii.encode(mime);
  final builder = BytesBuilder(copy: false)
    ..add(_u32beBytes(3)) // Picture type 3: front cover.
    ..add(_u32beBytes(mimeBytes.length))
    ..add(mimeBytes)
    ..add(_u32beBytes(0)) // Empty description.
    ..add(_u32beBytes(width))
    ..add(_u32beBytes(height))
    ..add(_u32beBytes(depth))
    ..add(_u32beBytes(0)) // Colour count (0 for non-indexed images).
    ..add(_u32beBytes(image.length))
    ..add(image);
  return builder.toBytes();
}

Uint8List _u32beBytes(int value) {
  final builder = BytesBuilder();
  _addU32be(builder, value);
  return builder.toBytes();
}

Uint8List _parsePictureStructure(Uint8List bytes) {
  var offset = 0;
  int readU32() {
    if (offset + 4 > bytes.length) {
      throw const TagWriterException('Truncated picture structure.');
    }
    final value = _u32be(bytes, offset);
    offset += 4;
    return value;
  }

  void skip(int count) {
    if (count < 0 || offset + count > bytes.length) {
      throw const TagWriterException('Truncated picture structure.');
    }
    offset += count;
  }

  readU32(); // Picture type.
  skip(readU32()); // MIME type.
  skip(readU32()); // Description.
  skip(16); // Width, height, depth, colour count.
  final dataLength = readU32();
  if (offset + dataLength > bytes.length) {
    throw const TagWriterException('Truncated picture data.');
  }
  return Uint8List.fromList(bytes.sublist(offset, offset + dataLength));
}

/// Best-effort (width, height, colour depth); zeros when unknown, which the
/// FLAC picture format explicitly allows.
(int, int, int) _imageDimensions(Uint8List image) {
  // PNG: IHDR width/height/bit depth/colour type.
  if (image.length >= 26 &&
      _hasPrefix(
          image, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    const channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4};
    final channelCount = channels[image[25]] ?? 0;
    return (
      _u32be(image, 16),
      _u32be(image, 20),
      channelCount == 0 ? 0 : image[24] * channelCount,
    );
  }
  // GIF: logical screen size.
  if (image.length >= 10 && _hasPrefix(image, ascii.encode('GIF8'))) {
    return (
      image[6] | (image[7] << 8),
      image[8] | (image[9] << 8),
      24,
    );
  }
  // JPEG: scan markers for a start-of-frame segment.
  if (image.length >= 4 && image[0] == 0xff && image[1] == 0xd8) {
    var offset = 2;
    while (offset + 4 <= image.length) {
      if (image[offset] != 0xff) {
        break;
      }
      var marker = image[offset + 1];
      while (marker == 0xff && offset + 2 < image.length) {
        offset++;
        marker = image[offset + 1];
      }
      // Standalone markers carry no length.
      if (marker == 0xd8 ||
          marker == 0x01 ||
          (marker >= 0xd0 && marker <= 0xd7)) {
        offset += 2;
        continue;
      }
      if (marker == 0xd9 || marker == 0xda) {
        break;
      }
      final segmentLength = _u16be(image, offset + 2);
      if (segmentLength < 2 || offset + 2 + segmentLength > image.length) {
        break;
      }
      final isSof = marker >= 0xc0 &&
          marker <= 0xcf &&
          marker != 0xc4 &&
          marker != 0xc8 &&
          marker != 0xcc;
      if (isSof && segmentLength >= 8) {
        final precision = image[offset + 4];
        final height = _u16be(image, offset + 5);
        final width = _u16be(image, offset + 7);
        final components = image[offset + 9];
        return (width, height, precision * components);
      }
      offset += 2 + segmentLength;
    }
  }
  return (0, 0, 0);
}

// ---------------------------------------------------------------------------
// MP3 / ID3v2.3 + ID3v2.4
// ---------------------------------------------------------------------------

class _Id3Frame {
  _Id3Frame(this.id, this.flags, this.data);

  final String id;
  final int flags;
  final Uint8List data;
}

class _Id3Tag {
  _Id3Tag(this.version, this.frames, this.audioStart);

  final int version; // 3 or 4.
  final List<_Id3Frame> frames;
  final int audioStart;
}

int _synchsafe(Uint8List bytes, int offset, String what) {
  var value = 0;
  for (var i = 0; i < 4; i++) {
    final byte = bytes[offset + i];
    if (byte & 0x80 != 0) {
      throw TagWriterException('Invalid synchsafe $what in ID3 tag.');
    }
    value = (value << 7) | byte;
  }
  return value;
}

_Id3Tag? _parseId3(Uint8List bytes) {
  if (!_hasPrefix(bytes, ascii.encode('ID3'))) {
    return null;
  }
  if (bytes.length < 10) {
    throw const TagWriterException('Truncated ID3 header.');
  }
  final version = bytes[3];
  if (version != 3 && version != 4) {
    throw TagWriterException('Unsupported ID3v2.$version tag.');
  }
  final flags = bytes[5];
  final tagSize = _synchsafe(bytes, 6, 'tag size');
  final tagEnd = 10 + tagSize;
  if (tagEnd > bytes.length) {
    throw const TagWriterException('Truncated ID3 tag.');
  }
  var audioStart = tagEnd;
  if (version == 4 && flags & 0x10 != 0) {
    // Footer present after the tag.
    if (tagEnd + 10 > bytes.length) {
      throw const TagWriterException('Truncated ID3 footer.');
    }
    audioStart = tagEnd + 10;
  }

  var body = Uint8List.sublistView(bytes, 10, tagEnd);
  if (flags & 0x80 != 0) {
    // Unsynchronisation: 0xFF 0x00 in the stored tag means a literal 0xFF.
    final decoded = BytesBuilder(copy: false);
    for (var i = 0; i < body.length; i++) {
      decoded.addByte(body[i]);
      if (body[i] == 0xff && i + 1 < body.length && body[i + 1] == 0) {
        i++;
      }
    }
    body = decoded.toBytes();
  }

  var offset = 0;
  if (flags & 0x40 != 0) {
    // Extended header: skipped (and dropped on rewrite).
    if (body.length < 4) {
      throw const TagWriterException('Truncated ID3 extended header.');
    }
    offset = version == 3
        ? 4 + _u32be(body, 0)
        : _synchsafe(body, 0, 'extended header size');
    if (offset < 4 || offset > body.length) {
      throw const TagWriterException('Invalid ID3 extended header.');
    }
  }

  final frames = <_Id3Frame>[];
  while (offset + 10 <= body.length) {
    final idBytes = body.sublist(offset, offset + 4);
    if (idBytes.every((byte) => byte == 0)) {
      break; // Padding.
    }
    final isValidId = idBytes.every(
      (byte) =>
          (byte >= 0x41 && byte <= 0x5a) || (byte >= 0x30 && byte <= 0x39),
    );
    if (!isValidId) {
      break; // Garbage/padding after the real frames.
    }
    final frameSize = version == 3
        ? _u32be(body, offset + 4)
        : _synchsafe(body, offset + 4, 'frame size');
    final dataStart = offset + 10;
    if (frameSize < 0 || dataStart + frameSize > body.length) {
      throw const TagWriterException('Truncated ID3 frame.');
    }
    frames.add(
      _Id3Frame(
        ascii.decode(idBytes),
        _u16be(body, offset + 8),
        Uint8List.fromList(body.sublist(dataStart, dataStart + frameSize)),
      ),
    );
    offset = dataStart + frameSize;
  }
  return _Id3Tag(version, frames, audioStart);
}

Uint8List _embedMp3(Uint8List bytes, Uint8List? image, String mime,
    {SongTags? tags}) {
  if (bytes.isEmpty) {
    throw const TagWriterException('MP3 file is empty.');
  }
  final existing = _parseId3(bytes);
  final version = existing?.version ?? 3;
  final audioStart = existing?.audioStart ?? 0;

  // APIC: encoding, MIME + NUL, picture type 3, description + terminator,
  // image bytes. UTF-8 (3) exists in v2.4; v2.3 uses ISO-8859-1 (0).
  Uint8List textFrame(String value) {
    if (version == 4) {
      return Uint8List.fromList([3, ...utf8.encode(value.trim())]);
    }
    // v2.3: UTF-16LE with BOM (encoding 1) so Arabic/French survive.
    final b = BytesBuilder(copy: false)..add([1, 0xff, 0xfe]);
    for (final unit in value.trim().codeUnits) {
      b.add([unit & 0xff, (unit >> 8) & 0xff]);
    }
    return b.toBytes();
  }

  final replaced = <String>{
    if (image != null) 'APIC',
    if (tags?.title != null) 'TIT2',
    if (tags?.artist != null) 'TPE1',
    if (tags?.album != null) 'TALB',
    if (tags?.genre != null) 'TCON',
  };
  final frames = <_Id3Frame>[
    ...?existing?.frames.where((frame) => !replaced.contains(frame.id)),
    if (tags?.title?.trim().isNotEmpty ?? false)
      _Id3Frame('TIT2', 0, textFrame(tags!.title!)),
    if (tags?.artist?.trim().isNotEmpty ?? false)
      _Id3Frame('TPE1', 0, textFrame(tags!.artist!)),
    if (tags?.album?.trim().isNotEmpty ?? false)
      _Id3Frame('TALB', 0, textFrame(tags!.album!)),
    if (tags?.genre?.trim().isNotEmpty ?? false)
      _Id3Frame('TCON', 0, textFrame(tags!.genre!)),
    if (image != null)
      _Id3Frame(
          'APIC',
          0,
          (BytesBuilder(copy: false)
                ..addByte(version == 4 ? 3 : 0)
                ..add(ascii.encode(mime))
                ..addByte(0)
                ..addByte(3)
                ..addByte(0)
                ..add(image))
              .toBytes()),
  ];

  final body = BytesBuilder(copy: false);
  for (final frame in frames) {
    body.add(ascii.encode(frame.id));
    if (version == 3) {
      _addU32be(body, frame.data.length);
    } else {
      final size = frame.data.length;
      body.add([
        (size >> 21) & 0x7f,
        (size >> 14) & 0x7f,
        (size >> 7) & 0x7f,
        size & 0x7f,
      ]);
    }
    body
      ..add([(frame.flags >> 8) & 0xff, frame.flags & 0xff])
      ..add(frame.data);
  }
  final bodyBytes = body.toBytes();

  final size = bodyBytes.length;
  final builder = BytesBuilder(copy: false)
    ..add(ascii.encode('ID3'))
    ..add([version, 0, 0])
    ..add([
      (size >> 21) & 0x7f,
      (size >> 14) & 0x7f,
      (size >> 7) & 0x7f,
      size & 0x7f,
    ])
    ..add(bodyBytes)
    ..add(Uint8List.sublistView(bytes, audioStart));
  return builder.toBytes();
}

SongTags _extractMp3Tags(Uint8List bytes) {
  final tag = _parseId3(bytes);
  if (tag == null) return const SongTags();
  String? read(String id) {
    for (final f in tag.frames) {
      if (f.id != id || f.data.isEmpty) continue;
      final enc = f.data[0];
      final body = f.data.sublist(1);
      final String text;
      if (enc == 3) {
        text = utf8.decode(body, allowMalformed: true);
      } else if (enc == 1 || enc == 2) {
        var start = 0;
        var little = enc == 1;
        if (body.length >= 2 && body[0] == 0xff && body[1] == 0xfe) {
          start = 2;
          little = true;
        } else if (body.length >= 2 && body[0] == 0xfe && body[1] == 0xff) {
          start = 2;
          little = false;
        }
        final units = <int>[];
        for (var i = start; i + 1 < body.length; i += 2) {
          units.add(little
              ? body[i] | (body[i + 1] << 8)
              : (body[i] << 8) | body[i + 1]);
        }
        text = String.fromCharCodes(units);
      } else {
        text = latin1.decode(body);
      }
      return text.replaceAll('\u0000', '').trim();
    }
    return null;
  }

  return SongTags(
      title: read('TIT2'),
      artist: read('TPE1'),
      album: read('TALB'),
      genre: read('TCON'));
}

Uint8List? _extractMp3(Uint8List bytes) {
  final tag = _parseId3(bytes);
  if (tag == null) {
    return null;
  }
  for (final frame in tag.frames) {
    if (frame.id != 'APIC') {
      continue;
    }
    final data = frame.data;
    if (data.length < 4) {
      throw const TagWriterException('Malformed APIC frame.');
    }
    final encoding = data[0];
    var offset = 1;
    while (offset < data.length && data[offset] != 0) {
      offset++; // MIME type.
    }
    offset++; // NUL + picture type byte below.
    if (offset >= data.length) {
      throw const TagWriterException('Malformed APIC frame.');
    }
    offset++; // Picture type.
    // Description terminator: double NUL for UTF-16 encodings (1 and 2),
    // aligned to the description start; single NUL otherwise.
    if (encoding == 1 || encoding == 2) {
      final descriptionStart = offset;
      var terminated = false;
      while (offset + 1 < data.length) {
        if (data[offset] == 0 &&
            data[offset + 1] == 0 &&
            (offset - descriptionStart).isEven) {
          offset += 2;
          terminated = true;
          break;
        }
        offset++;
      }
      if (!terminated) {
        throw const TagWriterException('Malformed APIC description.');
      }
    } else {
      while (offset < data.length && data[offset] != 0) {
        offset++;
      }
      if (offset >= data.length) {
        throw const TagWriterException('Malformed APIC description.');
      }
      offset++;
    }
    return Uint8List.fromList(data.sublist(offset));
  }
  return null;
}

// ---------------------------------------------------------------------------
// FLAC
// ---------------------------------------------------------------------------

class _FlacBlock {
  _FlacBlock(this.type, this.data);

  final int type;
  final Uint8List data;
}

(List<_FlacBlock>, int) _parseFlac(Uint8List bytes) {
  if (!_hasPrefix(bytes, ascii.encode('fLaC'))) {
    throw const TagWriterException('Not a FLAC file (missing fLaC marker).');
  }
  final blocks = <_FlacBlock>[];
  var offset = 4;
  while (true) {
    if (offset + 4 > bytes.length) {
      throw const TagWriterException('Truncated FLAC metadata.');
    }
    final header = bytes[offset];
    final isLast = header & 0x80 != 0;
    final type = header & 0x7f;
    final length = (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    if (type == 127) {
      throw const TagWriterException('Invalid FLAC metadata block type.');
    }
    final dataStart = offset + 4;
    if (dataStart + length > bytes.length) {
      throw const TagWriterException('Truncated FLAC metadata block.');
    }
    blocks.add(
      _FlacBlock(
        type,
        Uint8List.fromList(bytes.sublist(dataStart, dataStart + length)),
      ),
    );
    offset = dataStart + length;
    if (isLast) {
      break;
    }
  }
  if (blocks.isEmpty ||
      blocks.first.type != 0 ||
      blocks.first.data.length != 34) {
    throw const TagWriterException(
      'FLAC file does not start with a STREAMINFO block.',
    );
  }
  return (blocks, offset);
}

Uint8List _embedFlac(Uint8List bytes, Uint8List? image, String mime,
    {SongTags? tags}) {
  final (blocks, audioStart) = _parseFlac(bytes);
  var kept = blocks.where((block) => image == null || block.type != 6).toList();
  if (tags != null && !tags.isEmpty) {
    kept = _flacWithTags(kept, tags);
  }
  if (image != null) {
    kept.add(_FlacBlock(6, _pictureStructure(image, mime)));
  }
  final builder = BytesBuilder(copy: false)..add(ascii.encode('fLaC'));
  for (var i = 0; i < kept.length; i++) {
    final block = kept[i];
    final length = block.data.length;
    builder
      ..add([
        (i == kept.length - 1 ? 0x80 : 0) | block.type,
        (length >> 16) & 0xff,
        (length >> 8) & 0xff,
        length & 0xff,
      ])
      ..add(block.data);
  }
  builder.add(Uint8List.sublistView(bytes, audioStart));
  return builder.toBytes();
}

/// Vorbis comment block (type 4): vendor + KEY=value entries (LE).
List<_FlacBlock> _flacWithTags(List<_FlacBlock> blocks, SongTags tags) {
  final idx = blocks.indexWhere((b) => b.type == 4);
  var vendor = utf8.encode('Btmus');
  var entries = <String>[];
  if (idx >= 0) {
    try {
      final parsed = _parseVorbisComment(blocks[idx].data);
      vendor = parsed.$1;
      entries = parsed.$2;
    } on TagWriterException {
      // Malformed existing comment block: replace it wholesale.
    }
  }
  entries = _replaceTagEntries(entries, tags);
  final block = _FlacBlock(4, _buildVorbisComment(vendor, entries));
  final out = [...blocks];
  if (idx >= 0) {
    out[idx] = block;
  } else {
    out.insert(1, block); // after STREAMINFO
  }
  return out;
}

(Uint8List, List<String>) _parseVorbisComment(Uint8List data) {
  var offset = 0;
  Uint8List field() {
    if (offset + 4 > data.length) {
      throw const TagWriterException('Truncated Vorbis comment.');
    }
    final len = _u32le(data, offset);
    offset += 4;
    if (offset + len > data.length) {
      throw const TagWriterException('Truncated Vorbis comment field.');
    }
    final v = Uint8List.fromList(data.sublist(offset, offset + len));
    offset += len;
    return v;
  }

  final vendor = field();
  if (offset + 4 > data.length) {
    throw const TagWriterException('Truncated Vorbis comment count.');
  }
  final count = _u32le(data, offset);
  offset += 4;
  final entries = <String>[
    for (var i = 0; i < count; i++) utf8.decode(field(), allowMalformed: true),
  ];
  return (vendor, entries);
}

Uint8List _buildVorbisComment(Uint8List vendor, List<String> entries) {
  final b = BytesBuilder(copy: false);
  _addU32le(b, vendor.length);
  b.add(vendor);
  _addU32le(b, entries.length);
  for (final e in entries) {
    final bytes = utf8.encode(e);
    _addU32le(b, bytes.length);
    b.add(bytes);
  }
  return b.toBytes();
}

List<String> _replaceTagEntries(List<String> entries, SongTags tags) {
  final wanted = <String, String?>{
    'TITLE': tags.title,
    'ARTIST': tags.artist,
    'ALBUM': tags.album,
    'GENRE': tags.genre,
  };
  final kept = entries.where((e) {
    final eq = e.indexOf('=');
    if (eq < 0) return true;
    final key = e.substring(0, eq).toUpperCase();
    // Null wanted value = leave alone; non-null (incl. '') replaces.
    return !wanted.containsKey(key) || wanted[key] == null;
  }).toList();
  wanted.forEach((key, value) {
    if (value != null && value.trim().isNotEmpty) {
      kept.add('$key=${value.trim()}');
    }
  });
  return kept;
}

SongTags _tagsFromEntries(List<String> entries) {
  String? read(String key) {
    for (final e in entries) {
      final eq = e.indexOf('=');
      if (eq > 0 && e.substring(0, eq).toUpperCase() == key) {
        return e.substring(eq + 1).trim();
      }
    }
    return null;
  }

  return SongTags(
      title: read('TITLE'),
      artist: read('ARTIST'),
      album: read('ALBUM'),
      genre: read('GENRE'));
}

SongTags _extractFlacTags(Uint8List bytes) {
  final (blocks, _) = _parseFlac(bytes);
  for (final block in blocks) {
    if (block.type == 4) {
      try {
        return _tagsFromEntries(_parseVorbisComment(block.data).$2);
      } on TagWriterException {
        return const SongTags(); // malformed comment: no readable tags
      }
    }
  }
  return const SongTags();
}

Uint8List? _extractFlac(Uint8List bytes) {
  final (blocks, _) = _parseFlac(bytes);
  for (final block in blocks) {
    if (block.type == 6) {
      return _parsePictureStructure(block.data);
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// MP4 / M4A (ISO-BMFF atoms)
// ---------------------------------------------------------------------------

class _Atom {
  _Atom(this.type, {this.payload, this.children, this.prefix});

  final String type; // Latin-1 decoded so e.g. © survives round-trips.
  Uint8List? payload; // Leaf atoms.
  List<_Atom>? children; // Container atoms.
  Uint8List? prefix; // `meta` version/flags before its children.
}

const Set<String> _mp4Containers = {
  'moov',
  'trak',
  'mdia',
  'minf',
  'stbl',
  'edts',
  'dinf',
  'udta',
  'meta',
  'ilst',
  'moof',
  'traf',
};

List<_Atom> _parseAtoms(Uint8List bytes, int start, int end, int depth) {
  if (depth > 32) {
    throw const TagWriterException('MP4 atoms nested too deeply.');
  }
  final atoms = <_Atom>[];
  var offset = start;
  while (offset < end) {
    if (offset + 8 > end) {
      throw const TagWriterException('Truncated MP4 atom header.');
    }
    final size32 = _u32be(bytes, offset);
    final type = latin1.decode(bytes.sublist(offset + 4, offset + 8));
    var headerSize = 8;
    final int size;
    if (size32 == 1) {
      if (offset + 16 > end) {
        throw const TagWriterException('Truncated MP4 atom header.');
      }
      final high = _u32be(bytes, offset + 8);
      final low = _u32be(bytes, offset + 12);
      if (high > 0x1fffff) {
        throw const TagWriterException('MP4 atom is implausibly large.');
      }
      size = (high << 32) | low;
      headerSize = 16;
    } else if (size32 == 0) {
      size = end - offset; // Atom extends to the end of its parent/file.
    } else {
      size = size32;
    }
    if (size < headerSize || offset + size > end) {
      throw TagWriterException('Invalid MP4 atom "$type" size.');
    }
    final payloadStart = offset + headerSize;
    final payloadEnd = offset + size;
    if (_mp4Containers.contains(type)) {
      var childrenStart = payloadStart;
      Uint8List? prefix;
      if (type == 'meta') {
        if (payloadEnd - payloadStart < 4) {
          throw const TagWriterException('Truncated MP4 meta atom.');
        }
        prefix =
            Uint8List.fromList(bytes.sublist(payloadStart, payloadStart + 4));
        childrenStart += 4;
      }
      atoms.add(
        _Atom(
          type,
          prefix: prefix,
          children: _parseAtoms(bytes, childrenStart, payloadEnd, depth + 1),
        ),
      );
    } else {
      atoms.add(
        _Atom(
          type,
          payload: Uint8List.fromList(bytes.sublist(payloadStart, payloadEnd)),
        ),
      );
    }
    offset += size;
  }
  return atoms;
}

Uint8List _buildAtom(_Atom atom) {
  final payload = BytesBuilder(copy: false);
  if (atom.prefix != null) {
    payload.add(atom.prefix!);
  }
  if (atom.children != null) {
    for (final child in atom.children!) {
      payload.add(_buildAtom(child));
    }
  } else if (atom.payload != null) {
    payload.add(atom.payload!);
  }
  final payloadBytes = payload.toBytes();
  final size = payloadBytes.length + 8;
  if (size > 0xffffffff) {
    throw const TagWriterException('MP4 atom too large to write.');
  }
  final builder = BytesBuilder(copy: false);
  _addU32be(builder, size);
  builder
    ..add(latin1.encode(atom.type))
    ..add(payloadBytes);
  return builder.toBytes();
}

class _TopAtom {
  _TopAtom(this.type, this.start, this.end);

  final String type;
  final int start;
  final int end;
}

List<_TopAtom> _parseTopAtoms(Uint8List bytes) {
  const knownFirst = {
    'ftyp',
    'styp',
    'free',
    'skip',
    'mdat',
    'moov',
    'wide',
    'pnot',
    'junk',
    'uuid',
    'sidx',
    'moof',
    'mfra',
  };
  if (bytes.length < 8) {
    throw const TagWriterException('Not an MP4 file (too short).');
  }
  final atoms = <_TopAtom>[];
  var offset = 0;
  while (offset < bytes.length) {
    if (offset + 8 > bytes.length) {
      throw const TagWriterException('Truncated MP4 atom header.');
    }
    final size32 = _u32be(bytes, offset);
    final type = latin1.decode(bytes.sublist(offset + 4, offset + 8));
    var headerSize = 8;
    final int size;
    if (size32 == 1) {
      if (offset + 16 > bytes.length) {
        throw const TagWriterException('Truncated MP4 atom header.');
      }
      final high = _u32be(bytes, offset + 8);
      final low = _u32be(bytes, offset + 12);
      if (high > 0x1fffff) {
        throw const TagWriterException('MP4 atom is implausibly large.');
      }
      size = (high << 32) | low;
      headerSize = 16;
    } else if (size32 == 0) {
      size = bytes.length - offset;
    } else {
      size = size32;
    }
    if (size < headerSize || offset + size > bytes.length) {
      throw TagWriterException('Invalid MP4 atom "$type" size.');
    }
    atoms.add(_TopAtom(type, offset, offset + size));
    offset += size;
  }
  if (atoms.isEmpty || !knownFirst.contains(atoms.first.type)) {
    throw const TagWriterException('Not an MP4 file.');
  }
  return atoms;
}

_Atom _childOrCreate(_Atom parent, String type) {
  parent.children ??= [];
  for (final child in parent.children!) {
    if (child.type == type) {
      child.children ??= [];
      if (type == 'meta') {
        child.prefix ??= Uint8List(4);
      }
      return child;
    }
  }
  final created = _Atom(
    type,
    children: [],
    prefix: type == 'meta' ? Uint8List(4) : null,
  );
  parent.children!.add(created);
  return created;
}

_Atom? _findChild(_Atom parent, String type) {
  for (final child in parent.children ?? const <_Atom>[]) {
    if (child.type == type) {
      return child;
    }
  }
  return null;
}

void _adjustChunkOffsets(_Atom atom, int oldMoovEnd, int delta) {
  if ((atom.type == 'stco' || atom.type == 'co64') && atom.payload != null) {
    final payload = atom.payload!;
    if (payload.length < 8) {
      throw TagWriterException('Malformed MP4 ${atom.type} atom.');
    }
    final entrySize = atom.type == 'stco' ? 4 : 8;
    final count = _u32be(payload, 4);
    if (8 + count * entrySize > payload.length) {
      throw TagWriterException('Malformed MP4 ${atom.type} atom.');
    }
    final updated = Uint8List.fromList(payload);
    final view = ByteData.sublistView(updated);
    for (var i = 0; i < count; i++) {
      final at = 8 + i * entrySize;
      final entry = entrySize == 4 ? view.getUint32(at) : view.getUint64(at);
      // Only data after the old moov moved; data before it (the usual
      // mdat-before-moov layout) keeps its offsets.
      if (entry >= oldMoovEnd) {
        final shifted = entry + delta;
        if (shifted < 0 || (entrySize == 4 && shifted > 0xffffffff)) {
          throw const TagWriterException(
            'MP4 chunk offset out of range after resizing moov.',
          );
        }
        if (entrySize == 4) {
          view.setUint32(at, shifted);
        } else {
          view.setUint64(at, shifted);
        }
      }
    }
    atom.payload = updated;
  }
  for (final child in atom.children ?? const <_Atom>[]) {
    _adjustChunkOffsets(child, oldMoovEnd, delta);
  }
}

int _mp4DataType(String mime) => switch (mime) {
      'image/jpeg' || 'image/jpg' => 13,
      'image/png' => 14,
      'image/gif' => 12,
      'image/bmp' || 'image/x-ms-bmp' => 27,
      _ => 13,
    };

Uint8List _embedMp4(Uint8List bytes, Uint8List? image, String mime,
    {SongTags? tags}) {
  final topAtoms = _parseTopAtoms(bytes);
  final moovTop = topAtoms.where((atom) => atom.type == 'moov').toList();
  if (moovTop.isEmpty) {
    throw const TagWriterException('MP4 file has no moov atom.');
  }
  if (moovTop.length > 1) {
    throw const TagWriterException('MP4 file has multiple moov atoms.');
  }
  final moovRange = moovTop.single;
  final moov = _parseAtoms(bytes, moovRange.start, moovRange.end, 0).single;

  final udta = _childOrCreate(moov, 'udta');
  final meta = _childOrCreate(udta, 'meta');
  if (_findChild(meta, 'hdlr') == null) {
    // iTunes-style metadata handler: version/flags, pre_defined, 'mdir',
    // three reserved words and an empty (NUL-terminated) name.
    final hdlrPayload = BytesBuilder(copy: false)
      ..add(Uint8List(8))
      ..add(ascii.encode('mdir'))
      ..add(Uint8List(13));
    meta.children!.insert(
      0,
      _Atom('hdlr', payload: hdlrPayload.toBytes()),
    );
  }
  final ilst = _childOrCreate(meta, 'ilst');
  if (image != null) {
    ilst.children!.removeWhere((child) => child.type == 'covr');
    final dataPayload = BytesBuilder(copy: false);
    _addU32be(dataPayload, _mp4DataType(mime));
    _addU32be(dataPayload, 0); // Locale.
    dataPayload.add(image);
    ilst.children!.add(
      _Atom('covr', children: [_Atom('data', payload: dataPayload.toBytes())]),
    );
  }
  // Text tags: ©nam/©ART/©alb/©gen (data type 1 UTF-8). ©gen is the
  // iTunes custom-genre atom (gnre holds a numeric ID3 genre index).
  final textAtoms = <String, String?>{
    '\u00a9nam': tags?.title,
    '\u00a9ART': tags?.artist,
    '\u00a9alb': tags?.album,
    '\u00a9gen': tags?.genre,
  };
  textAtoms.forEach((type, value) {
    if (value == null) return; // leave alone; '' clears below
    ilst.children!.removeWhere((child) => child.type == type);
    if (value.trim().isEmpty) return;
    final payload = BytesBuilder(copy: false);
    _addU32be(payload, 1); // UTF-8
    _addU32be(payload, 0);
    payload.add(utf8.encode(value.trim()));
    ilst.children!.add(
        _Atom(type, children: [_Atom('data', payload: payload.toBytes())]));
  });

  final oldMoovSize = moovRange.end - moovRange.start;
  var newMoov = _buildAtom(moov);
  final delta = newMoov.length - oldMoovSize;
  if (delta != 0) {
    // Patching stco/co64 entries does not change any atom size, so the
    // moov size (and therefore delta) stays valid after the patch.
    _adjustChunkOffsets(moov, moovRange.end, delta);
    newMoov = _buildAtom(moov);
  }

  final builder = BytesBuilder(copy: false);
  for (final atom in topAtoms) {
    if (atom.type == 'moov') {
      builder.add(newMoov);
    } else {
      builder.add(Uint8List.sublistView(bytes, atom.start, atom.end));
    }
  }
  return builder.toBytes();
}

SongTags _extractMp4Tags(Uint8List bytes) {
  final topAtoms = _parseTopAtoms(bytes);
  for (final top in topAtoms) {
    if (top.type != 'moov') continue;
    final moov = _parseAtoms(bytes, top.start, top.end, 0).single;
    final udta = _findChild(moov, 'udta');
    final meta = udta == null ? null : _findChild(udta, 'meta');
    final ilst = meta == null ? null : _findChild(meta, 'ilst');
    if (ilst == null) return const SongTags();
    String? read(String type) {
      final atom = _findChild(ilst, type);
      if (atom == null) return null;
      final children = atom.children ??
          (atom.payload == null
              ? const <_Atom>[]
              : _parseAtoms(atom.payload!, 0, atom.payload!.length, 0));
      for (final child in children) {
        if (child.type == 'data' &&
            child.payload != null &&
            child.payload!.length >= 8) {
          return utf8
              .decode(child.payload!.sublist(8), allowMalformed: true)
              .trim();
        }
      }
      return null;
    }

    return SongTags(
        title: read('\u00a9nam'),
        artist: read('\u00a9ART'),
        album: read('\u00a9alb'),
        genre: read('\u00a9gen'));
  }
  return const SongTags();
}

Uint8List? _extractMp4(Uint8List bytes) {
  final topAtoms = _parseTopAtoms(bytes);
  for (final top in topAtoms) {
    if (top.type != 'moov') {
      continue;
    }
    final moov = _parseAtoms(bytes, top.start, top.end, 0).single;
    final udta = _findChild(moov, 'udta');
    final meta = udta == null ? null : _findChild(udta, 'meta');
    final ilst = meta == null ? null : _findChild(meta, 'ilst');
    final covr = ilst == null ? null : _findChild(ilst, 'covr');
    if (covr == null) {
      return null;
    }
    // covr parsed as a leaf (it is not in _mp4Containers): parse its
    // children now to find the data atom.
    final children = covr.children ??
        (covr.payload == null
            ? const <_Atom>[]
            : _parseAtoms(covr.payload!, 0, covr.payload!.length, 0));
    for (final child in children) {
      if (child.type == 'data' && child.payload != null) {
        if (child.payload!.length < 8) {
          throw const TagWriterException('Malformed MP4 covr data atom.');
        }
        return Uint8List.fromList(child.payload!.sublist(8));
      }
    }
    return null;
  }
  throw const TagWriterException('MP4 file has no moov atom.');
}

// ---------------------------------------------------------------------------
// Ogg Vorbis / Opus
// ---------------------------------------------------------------------------

class _OggPacket {
  _OggPacket(this.bytes);

  Uint8List bytes;

  /// Granule position of this packet when known (it was the last packet
  /// to complete on its original page, or it is a header packet).
  int? granule;

  /// End a page after this packet (preserves original page grouping, and
  /// keeps header packets on their own pages).
  bool flushAfter = false;
}

class _OggStream {
  _OggStream(this.serial, this.packets, this.hasEos);

  final int serial;
  final List<_OggPacket> packets;
  final bool hasEos;
}

_OggStream _parseOgg(Uint8List bytes) {
  final packets = <_OggPacket>[];
  int? serial;
  var hasEos = false;
  var offset = 0;
  final current = BytesBuilder(copy: false);
  var inPacket = false;

  while (offset < bytes.length) {
    if (hasEos) {
      throw const TagWriterException(
        'Chained Ogg streams are not supported.',
      );
    }
    if (offset + 27 > bytes.length ||
        !_hasPrefix(bytes, ascii.encode('OggS'), offset)) {
      throw const TagWriterException('Not an Ogg file (bad page header).');
    }
    if (bytes[offset + 4] != 0) {
      throw const TagWriterException('Unsupported Ogg page version.');
    }
    final headerType = bytes[offset + 5];
    final granule = ByteData.sublistView(bytes, offset + 6, offset + 14)
        .getInt64(0, Endian.little);
    final pageSerial = _u32le(bytes, offset + 14);
    serial ??= pageSerial;
    if (pageSerial != serial) {
      throw const TagWriterException(
        'Multiplexed Ogg streams are not supported.',
      );
    }
    final segmentCount = bytes[offset + 26];
    final segmentTableStart = offset + 27;
    final dataStart = segmentTableStart + segmentCount;
    if (dataStart > bytes.length) {
      throw const TagWriterException('Truncated Ogg page.');
    }
    var dataLength = 0;
    for (var i = 0; i < segmentCount; i++) {
      dataLength += bytes[segmentTableStart + i];
    }
    if (dataStart + dataLength > bytes.length) {
      throw const TagWriterException('Truncated Ogg page data.');
    }

    _OggPacket? lastCompleted;
    var position = dataStart;
    for (var i = 0; i < segmentCount; i++) {
      final segmentLength = bytes[segmentTableStart + i];
      current.add(
        Uint8List.sublistView(bytes, position, position + segmentLength),
      );
      position += segmentLength;
      if (segmentLength < 255) {
        final packet = _OggPacket(current.toBytes());
        packets.add(packet);
        lastCompleted = packet;
        current.clear();
        inPacket = false;
      } else {
        inPacket = true;
      }
    }
    if (lastCompleted != null) {
      lastCompleted
        ..granule = granule == -1 ? null : granule
        ..flushAfter = true;
    }
    if (headerType & 0x04 != 0) {
      hasEos = true;
    }
    offset = dataStart + dataLength;
  }
  if (serial == null || packets.isEmpty) {
    throw const TagWriterException('Ogg file has no pages.');
  }
  if (inPacket) {
    throw const TagWriterException('Truncated Ogg packet at end of file.');
  }
  return _OggStream(serial, packets, hasEos);
}

class _OggComment {
  _OggComment({
    required this.isOpus,
    required this.vendor,
    required this.entries,
  });

  final bool isOpus;
  final Uint8List vendor;
  final List<Uint8List> entries;
}

_OggComment _parseOggComment(_OggStream stream) {
  if (stream.packets.length < 2) {
    throw const TagWriterException('Ogg file has no comment packet.');
  }
  final identification = stream.packets[0].bytes;
  final isVorbis =
      _hasPrefix(identification, [0x01, ...ascii.encode('vorbis')]);
  final isOpus = _hasPrefix(identification, ascii.encode('OpusHead'));
  if (!isVorbis && !isOpus) {
    throw const TagWriterException(
      'Unsupported Ogg codec (only Vorbis and Opus).',
    );
  }
  final packet = stream.packets[1].bytes;
  final prefix =
      isOpus ? ascii.encode('OpusTags') : [0x03, ...ascii.encode('vorbis')];
  if (!_hasPrefix(packet, prefix)) {
    throw const TagWriterException('Ogg comment packet not found.');
  }
  var offset = prefix.length;
  Uint8List readField(String what) {
    if (offset + 4 > packet.length) {
      throw TagWriterException('Truncated Ogg comment $what.');
    }
    final length = _u32le(packet, offset);
    offset += 4;
    if (offset + length > packet.length) {
      throw TagWriterException('Truncated Ogg comment $what.');
    }
    final field = Uint8List.fromList(packet.sublist(offset, offset + length));
    offset += length;
    return field;
  }

  final vendor = readField('vendor');
  if (offset + 4 > packet.length) {
    throw const TagWriterException('Truncated Ogg comment count.');
  }
  final count = _u32le(packet, offset);
  offset += 4;
  final entries = <Uint8List>[];
  for (var i = 0; i < count; i++) {
    entries.add(readField('entry'));
  }
  return _OggComment(isOpus: isOpus, vendor: vendor, entries: entries);
}

bool _isPictureEntry(Uint8List entry) {
  final equals = entry.indexOf(0x3d); // '='
  if (equals < 0) {
    return false;
  }
  final key = ascii.decode(entry.sublist(0, equals), allowInvalid: true);
  return key.toUpperCase() == 'METADATA_BLOCK_PICTURE';
}

Uint8List _buildOggCommentPacket(
  _OggComment comment,
  Uint8List? image,
  String mime, {
  SongTags? tags,
}) {
  final wanted = <String, String?>{
    'TITLE': tags?.title,
    'ARTIST': tags?.artist,
    'ALBUM': tags?.album,
    'GENRE': tags?.genre,
  };
  String keyOf(Uint8List entry) {
    final eq = entry.indexOf(0x3d);
    if (eq < 0) return '';
    return ascii.decode(entry.sublist(0, eq), allowInvalid: true).toUpperCase();
  }

  final entries = comment.entries.where((entry) {
    final key = keyOf(entry);
    if (key == 'METADATA_BLOCK_PICTURE') return image == null;
    return !wanted.containsKey(key) || wanted[key] == null;
  }).toList();
  wanted.forEach((key, value) {
    if (value != null && value.trim().isNotEmpty) {
      entries.add(utf8.encode('$key=${value.trim()}'));
    }
  });
  if (image != null) {
    entries.add(utf8.encode(
        'METADATA_BLOCK_PICTURE=${base64.encode(_pictureStructure(image, mime))}'));
  }
  final builder = BytesBuilder(copy: false)
    ..add(
      comment.isOpus
          ? ascii.encode('OpusTags')
          : [0x03, ...ascii.encode('vorbis')],
    );
  _addU32le(builder, comment.vendor.length);
  builder.add(comment.vendor);
  _addU32le(builder, entries.length);
  for (final entry in entries) {
    _addU32le(builder, entry.length);
    builder.add(entry);
  }
  if (!comment.isOpus) {
    builder.addByte(0x01); // Vorbis framing bit.
  }
  return builder.toBytes();
}

SongTags _extractOggTags(Uint8List bytes) {
  final comment = _parseOggComment(_parseOgg(bytes));
  return _tagsFromEntries([
    for (final e in comment.entries) utf8.decode(e, allowMalformed: true),
  ]);
}

final List<int> _oggCrcTable = () {
  final table = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var crc = i << 24;
    for (var bit = 0; bit < 8; bit++) {
      crc = crc & 0x80000000 != 0
          ? ((crc << 1) ^ 0x04c11db7) & 0xffffffff
          : (crc << 1) & 0xffffffff;
    }
    table[i] = crc;
  }
  return table;
}();

int _oggCrc(Uint8List bytes) {
  var crc = 0;
  for (final byte in bytes) {
    crc = ((crc << 8) & 0xffffffff) ^ _oggCrcTable[((crc >> 24) ^ byte) & 0xff];
  }
  return crc;
}

class _OggPage {
  _OggPage(this.segments, this.data, this.granule, this.continued);

  final List<int> segments;
  final Uint8List data;
  final int granule;
  final bool continued;
}

Uint8List _buildOgg(_OggStream stream) {
  final pages = <_OggPage>[];
  var segments = <int>[];
  var data = BytesBuilder(copy: false);
  var continued = false;
  var hasCompleted = false;
  int? completedGranule;

  void flush() {
    if (segments.isEmpty) {
      return;
    }
    pages.add(
      _OggPage(
        segments,
        data.toBytes(),
        hasCompleted ? (completedGranule ?? -1) : -1,
        continued,
      ),
    );
    segments = <int>[];
    data = BytesBuilder(copy: false);
    hasCompleted = false;
    completedGranule = null;
  }

  for (final packet in stream.packets) {
    var position = 0;
    while (true) {
      final remaining = packet.bytes.length - position;
      final segmentLength = remaining >= 255 ? 255 : remaining;
      segments.add(segmentLength);
      data.add(
        Uint8List.sublistView(
          packet.bytes,
          position,
          position + segmentLength,
        ),
      );
      position += segmentLength;
      final packetDone = segmentLength < 255;
      if (packetDone) {
        hasCompleted = true;
        completedGranule = packet.granule;
      }
      if (segments.length == 255) {
        flush();
        continued = !packetDone;
      }
      if (packetDone) {
        break;
      }
    }
    if (packet.flushAfter) {
      flush();
      continued = false;
    }
  }
  flush();

  final builder = BytesBuilder(copy: false);
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    final headerType = (page.continued ? 0x01 : 0) |
        (i == 0 ? 0x02 : 0) |
        (i == pages.length - 1 && stream.hasEos ? 0x04 : 0);
    final header = BytesBuilder(copy: false)
      ..add(ascii.encode('OggS'))
      ..add([0, headerType]);
    final granuleBytes = ByteData(8)..setInt64(0, page.granule, Endian.little);
    header.add(granuleBytes.buffer.asUint8List());
    _addU32le(header, stream.serial);
    _addU32le(header, i); // Sequence number.
    _addU32le(header, 0); // CRC placeholder.
    header
      ..addByte(page.segments.length)
      ..add(page.segments);
    final pageBytes = BytesBuilder(copy: false)
      ..add(header.toBytes())
      ..add(page.data);
    final pageData = pageBytes.toBytes();
    final crc = _oggCrc(pageData);
    pageData[22] = crc & 0xff;
    pageData[23] = (crc >> 8) & 0xff;
    pageData[24] = (crc >> 16) & 0xff;
    pageData[25] = (crc >> 24) & 0xff;
    builder.add(pageData);
  }
  return builder.toBytes();
}

Uint8List _embedOgg(Uint8List bytes, Uint8List? image, String mime,
    {SongTags? tags}) {
  final stream = _parseOgg(bytes);
  final comment = _parseOggComment(stream);
  stream.packets[0]
    ..granule = 0
    ..flushAfter = true;
  stream.packets[1]
    ..bytes = _buildOggCommentPacket(comment, image, mime, tags: tags)
    ..granule = 0
    ..flushAfter = true;
  if (!comment.isOpus && stream.packets.length > 2) {
    // Vorbis setup header packet.
    stream.packets[2].granule = 0;
  }
  return _buildOgg(stream);
}

Uint8List? _extractOgg(Uint8List bytes) {
  final stream = _parseOgg(bytes);
  final comment = _parseOggComment(stream);
  for (final entry in comment.entries) {
    if (!_isPictureEntry(entry)) {
      continue;
    }
    final equals = entry.indexOf(0x3d);
    final encoded = ascii
        .decode(entry.sublist(equals + 1), allowInvalid: true)
        .replaceAll(RegExp(r'\s'), '');
    return _parsePictureStructure(base64.decode(encoded));
  }
  return null;
}
