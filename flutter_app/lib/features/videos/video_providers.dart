import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/data/repositories/video_repository.dart';

/// Video-room providers, kept with the feature instead of growing
/// `app_providers.dart`: nothing outside the video room reads them.
final videoRepositoryProvider = Provider<VideoRepository>(
  (ref) => VideoRepository(ref.watch(localDatabaseProvider)),
);

/// Every imported video, newest first. Invalidated after an import,
/// a delete, or a first open that learned a duration.
final videosProvider = FutureProvider<List<VideoItem>>((ref) async {
  return ref.watch(videoRepositoryProvider).getAllVideos();
});
