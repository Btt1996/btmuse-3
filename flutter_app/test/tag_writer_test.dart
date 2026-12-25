import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:btmu/core/utilities/tag_writer/tag_writer.dart';
import 'package:flutter_test/flutter_test.dart';

final Uint8List image = Uint8List.fromList([
  0xff,
  0xd8,
  0xff,
  0xe0,
  ...List.generate(300, (i) => (i * 13 + 7) % 60),
  0xff,
  0xd9,
]);

final Uint8List image2 = Uint8List.fromList([
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  ...List.generate(180, (i) => (i * 29 + 3) % 60),
]);

final Uint8List oldImage = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

/// Distinctive audio payload with no ASCII letters, so substring searches
/// for frame/atom names cannot match inside it.
final Uint8List audio = Uint8List.fromList(
  List.generate(512, (i) => (i % 16) + 1),
);

bool containsBytes(Uint8List haystack, List<int> needle) {
  if (needle.isEmpty) {
    return true;
  }
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      return true;
    }
  }
  return false;
}

int countBytes(Uint8List haystack, List<int> needle) {
  var count = 0;
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      count++;
    }
  }
  return count;
}

bool endsWithBytes(Uint8List bytes, Uint8List suffix) =>
    bytes.length >= suffix.length &&
    containsBytes(
      Uint8List.sublistView(bytes, bytes.length - suffix.length),
      suffix,
    ) &&
    bytes.sublist(bytes.length - suffix.length).toString() == suffix.toString();

Uint8List u32be(int value) => Uint8List.fromList([
      (value >> 24) & 0xff,
      (value >> 16) & 0xff,
      (value >> 8) & 0xff,
      value & 0xff,
    ]);

Uint8List u32le(int value) => Uint8List.fromList([
      value & 0xff,
      (value >> 8) & 0xff,
      (value >> 16) & 0xff,
      (value >> 24) & 0xff,
    ]);

int readU32be(Uint8List bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];

Uint8List joinBytes(List<List<int>> parts) {
  final builder = BytesBuilder(copy: false);
  for (final part in parts) {
    builder.add(part);
  }
  return builder.toBytes();
}

// --- MP3 helpers -----------------------------------------------------------

Uint8List id3Frame(String id, List<int> data, int version) {
  final size = data.length;
  final sizeBytes = version == 3
      ? u32be(size)
      : Uint8List.fromList([
          (size >> 21) & 0x7f,
          (size >> 14) & 0x7f,
          (size >> 7) & 0x7f,
          size & 0x7f,
        ]);
  return joinBytes([
    ascii.encode(id),
    sizeBytes,
    [0, 0],
    data
  ]);
}

Uint8List apicData(Uint8List picture, String mime, int version) {
  return joinBytes([
    [version == 4 ? 3 : 0],
    ascii.encode(mime),
    [0, 3, 0],
    picture,
  ]);
}

Uint8List id3Tag(int version, List<Uint8List> frames) {
  final body = joinBytes(frames);
  final size = body.length;
  return joinBytes([
    ascii.encode('ID3'),
    [version, 0, 0],
    [
      (size >> 21) & 0x7f,
      (size >> 14) & 0x7f,
      (size >> 7) & 0x7f,
      size & 0x7f,
    ],
    body,
  ]);
}

// --- MP4 helpers -----------------------------------------------------------

Uint8List atom(String type, List<int> payload) =>
    joinBytes([u32be(payload.length + 8), ascii.encode(type), payload]);

Uint8List covrAtom(Uint8List picture, int dataType) {
  return atom(
    'covr',
    atom('data', joinBytes([u32be(dataType), u32be(0), picture])),
  );
}

Uint8List stcoAtom(int offset) =>
    atom('stco', joinBytes([u32be(0), u32be(1), u32be(offset)]));

Uint8List trakAtom(int chunkOffset) {
  return atom(
    'trak',
    atom(
      'mdia',
      atom('minf', atom('stbl', stcoAtom(chunkOffset))),
    ),
  );
}

int readStcoEntry(Uint8List bytes) {
  final marker = ascii.encode('stco');
  for (var i = 0; i + marker.length <= bytes.length; i++) {
    if (containsBytes(Uint8List.sublistView(bytes, i, i + 4), marker)) {
      // size(4) type(4) version/flags(4) count(4) then the entry.
      return readU32be(bytes, i + 12);
    }
  }
  fail('stco atom not found');
}

// --- FLAC helpers ----------------------------------------------------------

Uint8List pictureStructure(Uint8List picture, String mime) {
  final mimeBytes = ascii.encode(mime);
  return joinBytes([
    u32be(3),
    u32be(mimeBytes.length),
    mimeBytes,
    u32be(0),
    u32be(0),
    u32be(0),
    u32be(0),
    u32be(0),
    u32be(picture.length),
    picture,
  ]);
}

Uint8List flacBlock(int type, List<int> data, {bool last = false}) {
  return joinBytes([
    [
      (last ? 0x80 : 0) | type,
      (data.length >> 16) & 0xff,
      (data.length >> 8) & 0xff,
      data.length & 0xff,
    ],
    data,
  ]);
}

// --- Ogg helpers -----------------------------------------------------------

final List<int> _crcTable = () {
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

int oggCrc(Uint8List bytes) {
  var crc = 0;
  for (final byte in bytes) {
    crc = ((crc << 8) & 0xffffffff) ^ _crcTable[((crc >> 24) ^ byte) & 0xff];
  }
  return crc;
}

Uint8List oggPage({
  required List<Uint8List> packets,
  required int granule,
  required int sequence,
  int headerType = 0,
  int serial = 0x1234,
}) {
  final segments = <int>[];
  final data = BytesBuilder(copy: false);
  for (final packet in packets) {
    var position = 0;
    while (true) {
      final remaining = packet.length - position;
      final segmentLength = remaining >= 255 ? 255 : remaining;
      segments.add(segmentLength);
      data.add(packet.sublist(position, position + segmentLength));
      position += segmentLength;
      if (segmentLength < 255) {
        break;
      }
    }
  }
  final granuleBytes = ByteData(8)..setInt64(0, granule, Endian.little);
  final page = joinBytes([
    ascii.encode('OggS'),
    [0, headerType],
    granuleBytes.buffer.asUint8List(),
    u32le(serial),
    u32le(sequence),
    u32le(0),
    [segments.length],
    segments,
    data.toBytes(),
  ]);
  final crc = oggCrc(page);
  page[22] = crc & 0xff;
  page[23] = (crc >> 8) & 0xff;
  page[24] = (crc >> 16) & 0xff;
  page[25] = (crc >> 24) & 0xff;
  return page;
}

class ParsedOgg {
  ParsedOgg(this.packets, this.sequences, this.headerTypes, this.crcsValid);

  final List<Uint8List> packets;
  final List<int> sequences;
  final List<int> headerTypes;
  final bool crcsValid;
}

ParsedOgg parseOgg(Uint8List bytes) {
  final packets = <Uint8List>[];
  final sequences = <int>[];
  final headerTypes = <int>[];
  var crcsValid = true;
  var offset = 0;
  final current = BytesBuilder(copy: false);
  while (offset < bytes.length) {
    expect(bytes.sublist(offset, offset + 4), ascii.encode('OggS'));
    headerTypes.add(bytes[offset + 5]);
    sequences.add(
      bytes[offset + 18] |
          (bytes[offset + 19] << 8) |
          (bytes[offset + 20] << 16) |
          (bytes[offset + 21] << 24),
    );
    final segmentCount = bytes[offset + 26];
    final dataStart = offset + 27 + segmentCount;
    var dataLength = 0;
    for (var i = 0; i < segmentCount; i++) {
      dataLength += bytes[offset + 27 + i];
    }
    final page = Uint8List.fromList(
      bytes.sublist(offset, dataStart + dataLength),
    );
    final storedCrc =
        page[22] | (page[23] << 8) | (page[24] << 16) | (page[25] << 24);
    page[22] = 0;
    page[23] = 0;
    page[24] = 0;
    page[25] = 0;
    if (oggCrc(page) != storedCrc) {
      crcsValid = false;
    }
    var position = dataStart;
    for (var i = 0; i < segmentCount; i++) {
      final segmentLength = bytes[offset + 27 + i];
      current.add(bytes.sublist(position, position + segmentLength));
      position += segmentLength;
      if (segmentLength < 255) {
        packets.add(current.toBytes());
        current.clear();
      }
    }
    offset = dataStart + dataLength;
  }
  return ParsedOgg(packets, sequences, headerTypes, crcsValid);
}

Uint8List vorbisCommentPacket(List<String> entries) {
  final builder = BytesBuilder(copy: false)
    ..add([0x03, ...ascii.encode('vorbis')]);
  final vendor = ascii.encode('test-vendor');
  builder
    ..add(u32le(vendor.length))
    ..add(vendor)
    ..add(u32le(entries.length));
  for (final entry in entries) {
    final entryBytes = utf8.encode(entry);
    builder
      ..add(u32le(entryBytes.length))
      ..add(entryBytes);
  }
  builder.addByte(0x01);
  return builder.toBytes();
}

Uint8List opusTagsPacket(List<String> entries) {
  final builder = BytesBuilder(copy: false)..add(ascii.encode('OpusTags'));
  final vendor = ascii.encode('test-vendor');
  builder
    ..add(u32le(vendor.length))
    ..add(vendor)
    ..add(u32le(entries.length));
  for (final entry in entries) {
    final entryBytes = utf8.encode(entry);
    builder
      ..add(u32le(entryBytes.length))
      ..add(entryBytes);
  }
  return builder.toBytes();
}

String pictureEntry(Uint8List picture) => 'METADATA_BLOCK_PICTURE='
    '${base64.encode(pictureStructure(picture, 'image/jpeg'))}';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('tag_writer_test_');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  Future<File> writeFile(String name, List<int> bytes) async {
    final file = File('${directory.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  test('supportsEmbed by format', () {
    for (final format in ['mp3', '.MP3', 'm4a', 'mp4', 'flac', 'ogg', 'opus']) {
      expect(TagWriter.supportsEmbed(format), isTrue, reason: format);
    }
    for (final format in ['wav', 'aac', 'wma', '']) {
      expect(TagWriter.supportsEmbed(format), isFalse, reason: format);
    }
  });

  test('mp3 ID3v2.3: replaces APIC, preserves frames and audio', () async {
    final title = joinBytes([
      [0],
      ascii.encode('My Title'),
    ]);
    final original = joinBytes([
      id3Tag(3, [
        id3Frame('TIT2', title, 3),
        id3Frame('APIC', apicData(oldImage, 'image/jpeg', 3), 3),
      ]),
      audio,
    ]);
    final file = await writeFile('song.mp3', original);

    final result = await TagWriter.embedCover(
      file: file,
      format: 'mp3',
      image: image,
      mimeType: 'image/jpeg',
    );

    expect(result, TagEmbedResult.embedded);
    final bytes = await file.readAsBytes();
    expect(TagWriter.extractCover(bytes, 'mp3'), image);
    expect(endsWithBytes(bytes, audio), isTrue);
    expect(containsBytes(bytes, title), isTrue);
    expect(countBytes(bytes, ascii.encode('APIC')), 1);

    // Replacing again swaps the cover, still exactly one APIC.
    await TagWriter.embedCover(
      file: file,
      format: 'mp3',
      image: image2,
      mimeType: 'image/png',
    );
    final replaced = await file.readAsBytes();
    expect(TagWriter.extractCover(replaced, 'mp3'), image2);
    expect(endsWithBytes(replaced, audio), isTrue);
    expect(countBytes(replaced, ascii.encode('APIC')), 1);
  });

  test('mp3 ID3v2.4 and untagged mp3', () async {
    final title = joinBytes([
      [3],
      utf8.encode('Tïtle'),
    ]);
    final v24 = joinBytes([
      id3Tag(4, [id3Frame('TIT2', title, 4)]),
      audio,
    ]);
    final file24 = await writeFile('v24.mp3', v24);
    await TagWriter.embedCover(
      file: file24,
      format: 'mp3',
      image: image,
      mimeType: 'image/jpeg',
    );
    final bytes24 = await file24.readAsBytes();
    expect(bytes24[3], 4); // Version preserved.
    expect(TagWriter.extractCover(bytes24, 'mp3'), image);
    expect(containsBytes(bytes24, title), isTrue);
    expect(endsWithBytes(bytes24, audio), isTrue);

    final untagged = await writeFile('raw.mp3', audio);
    expect(TagWriter.extractCover(audio, 'mp3'), isNull);
    await TagWriter.embedCover(
      file: untagged,
      format: 'mp3',
      image: image,
      mimeType: 'image/jpeg',
    );
    final tagged = await untagged.readAsBytes();
    expect(TagWriter.extractCover(tagged, 'mp3'), image);
    expect(endsWithBytes(tagged, audio), isTrue);
  });

  test('m4a: creates covr path and shifts stco when moov precedes mdat',
      () async {
    final ftyp = atom(
      'ftyp',
      joinBytes([
        ascii.encode('M4A '),
        u32be(0),
        ascii.encode('M4A '),
        ascii.encode('mp42'),
      ]),
    );
    // Build moov once to learn its size, then with the real chunk offset.
    final moovSize = atom('moov', trakAtom(0)).length;
    final chunkOffset = ftyp.length + moovSize + 8; // + mdat header.
    final original = joinBytes([
      ftyp,
      atom('moov', trakAtom(chunkOffset)),
      atom('mdat', audio),
    ]);
    expect(original.sublist(chunkOffset, chunkOffset + audio.length), audio);
    final file = await writeFile('song.m4a', original);

    final result = await TagWriter.embedCover(
      file: file,
      format: 'm4a',
      image: image,
      mimeType: 'image/jpeg',
    );

    expect(result, TagEmbedResult.embedded);
    final bytes = await file.readAsBytes();
    expect(TagWriter.extractCover(bytes, 'm4a'), image);
    final newOffset = readStcoEntry(bytes);
    expect(newOffset, greaterThan(chunkOffset));
    expect(bytes.sublist(newOffset, newOffset + audio.length), audio);
  });

  test('mp4: replaces covr and leaves stco alone when mdat precedes moov',
      () async {
    final ftyp = atom(
      'ftyp',
      joinBytes([ascii.encode('isom'), u32be(0), ascii.encode('isom')]),
    );
    final chunkOffset = ftyp.length + 8; // mdat payload starts here.
    final ilst = atom(
      'ilst',
      joinBytes([
        atom(
          'covr',
          atom('data', joinBytes([u32be(13), u32be(0), oldImage])),
        ),
      ]),
    );
    final meta = atom(
      'meta',
      joinBytes([
        u32be(0),
        atom(
          'hdlr',
          joinBytes([u32be(0), u32be(0), ascii.encode('mdir'), Uint8List(13)]),
        ),
        ilst,
      ]),
    );
    final original = joinBytes([
      ftyp,
      atom('mdat', audio),
      atom(
        'moov',
        joinBytes([trakAtom(chunkOffset), atom('udta', meta)]),
      ),
    ]);
    final file = await writeFile('song.mp4', original);

    await TagWriter.embedCover(
      file: file,
      format: 'mp4',
      image: image2,
      mimeType: 'image/png',
    );

    final bytes = await file.readAsBytes();
    expect(TagWriter.extractCover(bytes, 'mp4'), image2);
    expect(countBytes(bytes, ascii.encode('covr')), 1);
    expect(readStcoEntry(bytes), chunkOffset);
    expect(bytes.sublist(chunkOffset, chunkOffset + audio.length), audio);
  });

  test('flac: replaces PICTURE, preserves other blocks and audio', () async {
    final streamInfo = Uint8List.fromList(List.generate(34, (i) => i + 1));
    final comment = ascii.encode('a-vorbis-comment-block');
    final original = joinBytes([
      ascii.encode('fLaC'),
      flacBlock(0, streamInfo),
      flacBlock(4, comment),
      flacBlock(6, pictureStructure(oldImage, 'image/jpeg'), last: true),
      audio,
    ]);
    final file = await writeFile('song.flac', original);

    final result = await TagWriter.embedCover(
      file: file,
      format: 'flac',
      image: image,
      mimeType: 'image/jpeg',
    );

    expect(result, TagEmbedResult.embedded);
    final bytes = await file.readAsBytes();
    expect(TagWriter.extractCover(bytes, 'flac'), image);
    expect(endsWithBytes(bytes, audio), isTrue);
    expect(containsBytes(bytes, streamInfo), isTrue);
    expect(containsBytes(bytes, comment), isTrue);

    // No-picture FLAC extracts as null, then embeds cleanly.
    final bare = joinBytes([
      ascii.encode('fLaC'),
      flacBlock(0, streamInfo, last: true),
      audio,
    ]);
    expect(TagWriter.extractCover(bare, 'flac'), isNull);
    final bareFile = await writeFile('bare.flac', bare);
    await TagWriter.embedCover(
      file: bareFile,
      format: 'flac',
      image: image2,
      mimeType: 'image/png',
    );
    final bareBytes = await bareFile.readAsBytes();
    expect(TagWriter.extractCover(bareBytes, 'flac'), image2);
    expect(endsWithBytes(bareBytes, audio), isTrue);
  });

  test('ogg vorbis: rebuilds comment pages, preserves audio packets', () async {
    final identification = joinBytes([
      [0x01],
      ascii.encode('vorbis'),
      Uint8List(23),
    ]);
    final setup = joinBytes([
      [0x05],
      ascii.encode('vorbis'),
      List.generate(100, (i) => (i % 16) + 1),
    ]);
    final audioPackets = List.generate(
      4,
      (packet) => Uint8List.fromList(
        List.generate(200 + packet * 37, (i) => ((i + packet) % 16) + 1),
      ),
    );
    final original = joinBytes([
      oggPage(
        packets: [identification],
        granule: 0,
        sequence: 0,
        headerType: 0x02,
      ),
      oggPage(
        packets: [
          vorbisCommentPacket(['TITLE=Song', pictureEntry(oldImage)]),
          setup,
        ],
        granule: 0,
        sequence: 1,
      ),
      oggPage(
        packets: [audioPackets[0], audioPackets[1]],
        granule: 1024,
        sequence: 2,
      ),
      oggPage(
        packets: [audioPackets[2], audioPackets[3]],
        granule: 2048,
        sequence: 3,
        headerType: 0x04,
      ),
    ]);
    final file = await writeFile('song.ogg', original);

    // Large enough that the comment packet spans multiple pages.
    final bigImage = Uint8List.fromList([
      0xff,
      0xd8,
      ...List.generate(70000, (i) => (i * 7 + 1) % 251),
      0xff,
      0xd9,
    ]);
    final result = await TagWriter.embedCover(
      file: file,
      format: 'ogg',
      image: bigImage,
      mimeType: 'image/jpeg',
    );

    expect(result, TagEmbedResult.embedded);
    final bytes = await file.readAsBytes();
    expect(TagWriter.extractCover(bytes, 'ogg'), bigImage);

    final parsed = parseOgg(bytes);
    expect(parsed.crcsValid, isTrue);
    expect(
      parsed.sequences,
      List.generate(parsed.sequences.length, (i) => i),
    );
    expect(parsed.headerTypes.first & 0x02, 0x02); // BOS.
    expect(parsed.headerTypes.last & 0x04, 0x04); // EOS.
    expect(parsed.packets.first, identification);
    expect(
      containsBytes(parsed.packets[1], utf8.encode('TITLE=Song')),
      isTrue,
    );
    expect(parsed.packets[2], setup);
    expect(parsed.packets.sublist(3), audioPackets);
  });

  test('ogg opus: replaces METADATA_BLOCK_PICTURE, preserves audio', () async {
    final head = joinBytes([ascii.encode('OpusHead'), Uint8List(11)]);
    final audioPackets = List.generate(
      3,
      (packet) => Uint8List.fromList(
        List.generate(80 + packet * 20, (i) => ((i + packet) % 16) + 1),
      ),
    );
    final original = joinBytes([
      oggPage(packets: [head], granule: 0, sequence: 0, headerType: 0x02),
      oggPage(
        packets: [
          opusTagsPacket(['TITLE=Opus Song', pictureEntry(oldImage)]),
        ],
        granule: 0,
        sequence: 1,
      ),
      oggPage(packets: audioPackets, granule: 960, sequence: 2),
      oggPage(
        packets: [audioPackets[0]],
        granule: 1920,
        sequence: 3,
        headerType: 0x04,
      ),
    ]);
    final file = await writeFile('song.opus', original);

    await TagWriter.embedCover(
      file: file,
      format: 'opus',
      image: image,
      mimeType: 'image/jpeg',
    );

    final bytes = await file.readAsBytes();
    expect(TagWriter.extractCover(bytes, 'opus'), image);
    final parsed = parseOgg(bytes);
    expect(parsed.crcsValid, isTrue);
    expect(parsed.packets.first, head);
    expect(
      containsBytes(parsed.packets[1], utf8.encode('TITLE=Opus Song')),
      isTrue,
    );
    expect(
      parsed.packets.sublist(2),
      [...audioPackets, audioPackets[0]],
    );
  });

  test('wav and aac return sidecarOnly and stay unchanged', () async {
    for (final format in ['wav', 'aac']) {
      final original = joinBytes([
        ascii.encode(format == 'wav' ? 'RIFF' : 'ADTS'),
        audio,
      ]);
      final file = await writeFile('song.$format', original);
      final result = await TagWriter.embedCover(
        file: file,
        format: format,
        image: image,
        mimeType: 'image/jpeg',
      );
      expect(result, TagEmbedResult.sidecarOnly);
      expect(await file.readAsBytes(), original);
      expect(TagWriter.extractCover(original, format), isNull);
    }
  });

  test('invalid file: throws, original intact, no temp left behind', () async {
    final garbage = Uint8List.fromList(List.generate(200, (i) => i % 256));
    final flacFile = await writeFile('broken.flac', garbage);
    await expectLater(
      TagWriter.embedCover(
        file: flacFile,
        format: 'flac',
        image: image,
        mimeType: 'image/jpeg',
      ),
      throwsA(isA<TagWriterException>()),
    );
    expect(await flacFile.readAsBytes(), garbage);

    // Truncated ID3 tag claiming far more bytes than the file holds.
    final truncated = joinBytes([
      ascii.encode('ID3'),
      [3, 0, 0, 0, 0, 0x7f, 0x7f],
      audio,
    ]);
    final mp3File = await writeFile('broken.mp3', truncated);
    await expectLater(
      TagWriter.embedCover(
        file: mp3File,
        format: 'mp3',
        image: image,
        mimeType: 'image/jpeg',
      ),
      throwsA(isA<TagWriterException>()),
    );
    expect(await mp3File.readAsBytes(), truncated);

    final leftovers = await directory
        .list()
        .where((entity) => entity.path.contains('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });

  group('writeMetadata (scan/manual save)', () {
    const tags = SongTags(
        title: 'أغنية جديدة',
        artist: 'Real Artist',
        album: 'Real Album',
        genre: 'Rock');

    test('mp3: title/artist/album/genre + cover in ID3, audio kept', () async {
      final file = await writeFile('meta.mp3', audio);
      final r = await TagWriter.writeMetadata(
        file: file,
        format: 'mp3',
        title: tags.title,
        artist: tags.artist,
        album: tags.album,
        genre: tags.genre,
        cover: image,
        coverMimeType: 'image/jpeg',
      );
      expect(r.embeddedInFile, isTrue);
      expect(r.backupPath, isNotNull);
      expect(File(r.backupPath!).existsSync(), isTrue);
      final bytes = await file.readAsBytes();
      expect(TagWriter.extractMetadata(bytes, 'mp3'), tags);
      expect(TagWriter.extractCover(bytes, 'mp3'), image);
      expect(endsWithBytes(bytes, audio), isTrue);
      // Clearing genre removes TCON, other tags stay.
      await TagWriter.writeMetadata(
          file: file, format: 'mp3', genre: '', keepBackup: false);
      final cleared =
          TagWriter.extractMetadata(await file.readAsBytes(), 'mp3');
      expect(cleared.genre, isNull);
      expect(cleared.title, tags.title);
    });

    test('m4a: ©nam/©ART/©alb/©gen + covr, chunk offset shifted', () async {
      final ftyp = atom(
          'ftyp',
          joinBytes([
            ascii.encode('M4A '),
            u32be(0),
            ascii.encode('M4A '),
            ascii.encode('mp42'),
          ]));
      final moovSize = atom('moov', trakAtom(0)).length;
      final chunkOffset = ftyp.length + moovSize + 8;
      final file = await writeFile(
          'meta.m4a',
          joinBytes([
            ftyp,
            atom('moov', trakAtom(chunkOffset)),
            atom('mdat', audio),
          ]));
      final r = await TagWriter.saveMetadata(
          file: file,
          format: 'm4a',
          tags: tags,
          image: image,
          mimeType: 'image/jpeg');
      expect(r.embeddedInFile, isTrue);
      final bytes = await file.readAsBytes();
      expect(TagWriter.extractMetadata(bytes, 'm4a'), tags);
      expect(TagWriter.extractCover(bytes, 'm4a'), image);
      final newOffset = readStcoEntry(bytes);
      expect(bytes.sublist(newOffset, newOffset + audio.length), audio);
    });

    test('flac: Vorbis TITLE/ARTIST/ALBUM/GENRE + PICTURE', () async {
      final streamInfo = Uint8List.fromList(List.generate(34, (i) => i + 1));
      // Vorbis comment block: vendor + entries, little-endian lengths.
      final comment = BytesBuilder(copy: false);
      final vendor = ascii.encode('test');
      comment
        ..add(u32le(vendor.length))
        ..add(vendor)
        ..add(u32le(2));
      for (final e in ['TITLE=Old', 'COMMENT=keep-me']) {
        final b = utf8.encode(e);
        comment
          ..add(u32le(b.length))
          ..add(b);
      }
      final file = await writeFile(
          'meta.flac',
          joinBytes([
            ascii.encode('fLaC'),
            flacBlock(0, streamInfo),
            flacBlock(4, comment.toBytes(), last: true),
            audio,
          ]));
      await TagWriter.saveMetadata(
          file: file,
          format: 'flac',
          tags: tags,
          image: image2,
          mimeType: 'image/png');
      final bytes = await file.readAsBytes();
      expect(TagWriter.extractMetadata(bytes, 'flac'), tags);
      expect(TagWriter.extractCover(bytes, 'flac'), image2);
      expect(containsBytes(bytes, utf8.encode('COMMENT=keep-me')), isTrue);
      expect(endsWithBytes(bytes, audio), isTrue);
    });

    test('ogg vorbis + opus: comment tags + picture', () async {
      final identification = joinBytes([
        [0x01],
        ascii.encode('vorbis'),
        Uint8List(23),
      ]);
      final setup = joinBytes([
        [0x05],
        ascii.encode('vorbis'),
        List.generate(40, (i) => (i % 16) + 1),
      ]);
      final oggFile = await writeFile(
          'meta.ogg',
          joinBytes([
            oggPage(
                packets: [identification],
                granule: 0,
                sequence: 0,
                headerType: 0x02),
            oggPage(packets: [
              vorbisCommentPacket(['TITLE=Old', 'COMMENT=keep']),
              setup
            ], granule: 0, sequence: 1),
            oggPage(
                packets: [audio], granule: 1024, sequence: 2, headerType: 0x04),
          ]));
      await TagWriter.saveMetadata(
          file: oggFile,
          format: 'ogg',
          tags: tags,
          image: image,
          mimeType: 'image/jpeg');
      var bytes = await oggFile.readAsBytes();
      expect(TagWriter.extractMetadata(bytes, 'ogg'), tags);
      expect(TagWriter.extractCover(bytes, 'ogg'), image);
      expect(parseOgg(bytes).crcsValid, isTrue);
      expect(containsBytes(bytes, utf8.encode('COMMENT=keep')), isTrue);

      final head = joinBytes([ascii.encode('OpusHead'), Uint8List(11)]);
      final opusFile = await writeFile(
          'meta.opus',
          joinBytes([
            oggPage(packets: [head], granule: 0, sequence: 0, headerType: 0x02),
            oggPage(packets: [
              opusTagsPacket(['TITLE=Old'])
            ], granule: 0, sequence: 1),
            oggPage(
                packets: [audio], granule: 960, sequence: 2, headerType: 0x04),
          ]));
      // Tags only, no cover: existing picture entry would be kept.
      await TagWriter.writeMetadata(
          file: opusFile,
          format: 'opus',
          title: tags.title,
          artist: tags.artist,
          album: tags.album,
          genre: tags.genre);
      bytes = await opusFile.readAsBytes();
      expect(TagWriter.extractMetadata(bytes, 'opus'), tags);
      expect(parseOgg(bytes).crcsValid, isTrue);
    });

    test('wav: DB-only result, file unchanged', () async {
      final original = joinBytes([ascii.encode('RIFF'), audio]);
      final file = await writeFile('meta.wav', original);
      final r = await TagWriter.writeMetadata(
          file: file,
          format: 'wav',
          title: tags.title,
          artist: tags.artist,
          album: tags.album,
          genre: tags.genre,
          cover: image,
          coverMimeType: 'image/jpeg');
      expect(r.dbOnly, isTrue);
      expect(r.embeddedInFile, isFalse);
      expect(await file.readAsBytes(), original);
      expect(TagWriter.extractMetadata(original, 'wav'), const SongTags());
    });
  });
}
