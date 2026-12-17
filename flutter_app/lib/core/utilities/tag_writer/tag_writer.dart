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
    final mime = mimeType.trim().toLowerCase();
    if (mime.isEmpty) {
      throw const TagWriterException('Cover MIME type is empty.');
    }
    final normalized = _normalizeFormat(format);
    if (!_supported.contains(normalized)) {
      return TagEmbedResult.sidecarOnly;
    }

    final Uint8List original;
    try {
      original = await file.readAsBytes();
    } on FileSystemException catch (e) {
      throw TagWriterException('Cannot read ${file.path}: ${e.message}');
    }

    final updated = _embedBytes(original, normalized, image, mime);
    _verify(updated, normalized, image);

    final temp = File(
      '${file.path}.btmu-tag-$pid-'
      '${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    var renamed = false;
    try {
      await temp.writeAsBytes(updated, flush: true);
      // Re-parse what actually landed on disk before replacing anything.
      _verify(await temp.readAsBytes(), normalized, image);
      await temp.rename(file.path);
      renamed = true;
    } on TagWriterException {
      rethrow;
    } on FileSystemException catch (e) {
      throw TagWriterException(
        'Cannot replace ${file.path}: ${e.message}',
      );
    } finally {
      if (!renamed) {
        try {
          if (await temp.exists()) {
            await temp.delete();
          }
        } on FileSystemException {
          // Best effort: the original is intact either way.
        }
      }
    }
    return TagEmbedResult.embedded;
  }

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
  Uint8List image,
  String mime,
) {
  try {
    return switch (format) {
      'mp3' => _embedMp3(bytes, image, mime),
      'm4a' || 'mp4' => _embedMp4(bytes, image, mime),
      'flac' => _embedFlac(bytes, image, mime),
      _ => _embedOgg(bytes, image, mime),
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

Uint8List _embedMp3(Uint8List bytes, Uint8List image, String mime) {
  if (bytes.isEmpty) {
    throw const TagWriterException('MP3 file is empty.');
  }
  final existing = _parseId3(bytes);
  final version = existing?.version ?? 3;
  final audioStart = existing?.audioStart ?? 0;

  // APIC: encoding, MIME + NUL, picture type 3, description + terminator,
  // image bytes. UTF-8 (3) exists in v2.4; v2.3 uses ISO-8859-1 (0).
  final apic = BytesBuilder(copy: false)
    ..addByte(version == 4 ? 3 : 0)
    ..add(ascii.encode(mime))
    ..addByte(0)
    ..addByte(3)
    ..addByte(0)
    ..add(image);

  final frames = <_Id3Frame>[
    ...?existing?.frames.where((frame) => frame.id != 'APIC'),
    _Id3Frame('APIC', 0, apic.toBytes()),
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

Uint8List _embedFlac(Uint8List bytes, Uint8List image, String mime) {
  final (blocks, audioStart) = _parseFlac(bytes);
  final kept = blocks.where((block) => block.type != 6).toList()
    ..add(_FlacBlock(6, _pictureStructure(image, mime)));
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

Uint8List _embedMp4(Uint8List bytes, Uint8List image, String mime) {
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
  ilst.children!.removeWhere((child) => child.type == 'covr');

  final dataPayload = BytesBuilder(copy: false);
  _addU32be(dataPayload, _mp4DataType(mime));
  _addU32be(dataPayload, 0); // Locale.
  dataPayload.add(image);
  ilst.children!.add(
    _Atom(
      'covr',
      children: [_Atom('data', payload: dataPayload.toBytes())],
    ),
  );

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
  Uint8List image,
  String mime,
) {
  final entries =
      comment.entries.where((entry) => !_isPictureEntry(entry)).toList()
        ..add(
          utf8.encode(
            'METADATA_BLOCK_PICTURE='
            '${base64.encode(_pictureStructure(image, mime))}',
          ),
        );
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

Uint8List _embedOgg(Uint8List bytes, Uint8List image, String mime) {
  final stream = _parseOgg(bytes);
  final comment = _parseOggComment(stream);
  stream.packets[0]
    ..granule = 0
    ..flushAfter = true;
  stream.packets[1]
    ..bytes = _buildOggCommentPacket(comment, image, mime)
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
