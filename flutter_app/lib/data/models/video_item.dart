/// One imported video (Btmus 3.1, schema v6 `videos` table).
///
/// Deliberately NOT a track and not convertible into one: videos
/// never enter the audio queue, X1 fingerprints, backup or Telegram,
/// all of which assume a track is audio. The file lives in
/// `btmu_video/`, named by [id] plus its original extension.
class VideoItem {
  final String id;

  /// Display title, taken from the imported file's name without its
  /// extension. No container metadata is read in 3.1.
  final String title;
  final String localFilePath;

  /// Uppercase container extension as imported (`MP4`, `MOV`, `M4V`,
  /// and on Android possibly `MKV` / `WEBM`). A container name, never
  /// a codec promise: an MP4 can still hold a codec the phone cannot
  /// decode, which the player reports honestly when it happens.
  final String format;
  final int fileSizeBytes;

  /// SHA-256 of the file bytes; the duplicate key, mirroring tracks.
  final String sha256;

  /// Duration in milliseconds, or null while unknown. It is only
  /// learned when the native player first opens the file, so a fresh
  /// import has none — null means "not opened yet", never a fake 0.
  final int? durationMs;
  final int addedAtMs;

  const VideoItem({
    required this.id,
    required this.title,
    required this.localFilePath,
    required this.format,
    required this.fileSizeBytes,
    required this.sha256,
    this.durationMs,
    required this.addedAtMs,
  });

  VideoItem copyWith({
    String? title,
    String? localFilePath,
    String? format,
    int? fileSizeBytes,
    String? sha256,
    int? durationMs,
    int? addedAtMs,
  }) {
    return VideoItem(
      id: id,
      title: title ?? this.title,
      localFilePath: localFilePath ?? this.localFilePath,
      format: format ?? this.format,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      sha256: sha256 ?? this.sha256,
      durationMs: durationMs ?? this.durationMs,
      addedAtMs: addedAtMs ?? this.addedAtMs,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'local_file_path': localFilePath,
        'format': format,
        'file_size_bytes': fileSizeBytes,
        'sha256': sha256,
        'duration_ms': durationMs,
        'added_at_ms': addedAtMs,
      };

  factory VideoItem.fromMap(Map<String, dynamic> map) => VideoItem(
        id: map['id'] as String,
        title: (map['title'] as String?) ?? 'Untitled video',
        localFilePath: map['local_file_path'] as String,
        format: (map['format'] as String?) ?? 'MP4',
        fileSizeBytes: (map['file_size_bytes'] as int?) ?? 0,
        sha256: (map['sha256'] as String?) ?? '',
        durationMs: map['duration_ms'] as int?,
        addedAtMs: (map['added_at_ms'] as int?) ?? 0,
      );
}
