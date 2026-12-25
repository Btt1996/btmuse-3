import 'dart:io';
import 'dart:typed_data';

import 'package:btmu/core/utilities/tag_writer/tag_writer.dart';
import 'package:flutter_test/flutter_test.dart';

// Ahmed 2026-12-25: scan-data save writes title/artist/album/cover
// INTO the song file itself, atomic with a hidden backup.
void main() {
  final image = Uint8List.fromList(
      [0xff, 0xd8, 0xff, 0xe0, ...List.generate(200, (i) => i % 60), 0xff, 0xd9]);
  final audio = Uint8List.fromList(List.generate(512, (i) => (i % 16) + 1));

  test('MP3: saveMetadata writes ID3 tags + APIC, backup kept', () async {
    final dir = await Directory.systemTemp.createTemp('btmu-tags');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/song.mp3');
    await file.writeAsBytes(audio);

    final saved = await TagWriter.saveMetadata(
      file: file,
      format: 'mp3',
      tags: const SongTags(
          title: 'يا مسافر وحدك', artist: 'Umm Kulthum', album: 'Live'),
      image: image,
      mimeType: 'image/jpeg',
    );
    expect(saved.result, TagEmbedResult.embedded);
    expect(saved.backupPath, isNotNull);
    expect(await File(saved.backupPath!).readAsBytes(), audio);

    final bytes = await file.readAsBytes();
    final tags = TagWriter.extractTags(bytes, 'mp3');
    expect(tags.title, 'يا مسافر وحدك');
    expect(tags.artist, 'Umm Kulthum');
    expect(tags.album, 'Live');
    expect(TagWriter.extractCover(bytes, 'mp3'), image);
    // Audio payload preserved at the end.
    expect(bytes.sublist(bytes.length - audio.length), audio);
  });

  test('FLAC: saveMetadata writes Vorbis tags + PICTURE', () async {
    final dir = await Directory.systemTemp.createTemp('btmu-tags');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/song.flac');
    // fLaC + STREAMINFO (34 bytes, last-block flag) + audio.
    final streamInfo = Uint8List(34);
    await file.writeAsBytes([
      ...'fLaC'.codeUnits,
      0x80, 0, 0, 34,
      ...streamInfo,
      ...audio,
    ]);

    final saved = await TagWriter.saveMetadata(
      file: file,
      format: 'flac',
      tags: const SongTags(title: 'Terracotta Sky', artist: 'Ahmed'),
      image: image,
      mimeType: 'image/jpeg',
    );
    expect(saved.result, TagEmbedResult.embedded);
    final bytes = await file.readAsBytes();
    final tags = TagWriter.extractTags(bytes, 'flac');
    expect(tags.title, 'Terracotta Sky');
    expect(tags.artist, 'Ahmed');
    expect(TagWriter.extractCover(bytes, 'flac'), image);
    expect(bytes.sublist(bytes.length - audio.length), audio);
  });

  test('unsupported format untouched, sidecarOnly', () async {
    final dir = await Directory.systemTemp.createTemp('btmu-tags');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/song.wav');
    await file.writeAsBytes(audio);
    final saved = await TagWriter.saveMetadata(
      file: file,
      format: 'wav',
      tags: const SongTags(title: 'X'),
      image: image,
      mimeType: 'image/jpeg',
    );
    expect(saved.result, TagEmbedResult.sidecarOnly);
    expect(await file.readAsBytes(), audio);
  });
}
