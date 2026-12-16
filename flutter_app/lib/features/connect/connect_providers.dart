// Connect wiring. The design lane calls
// `ref.read(connectServiceProvider).startIfConfigured()` after the first
// frame: a guarded no-op without a saved ID, safe to call repeatedly.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/app_providers.dart';
import 'connect_service.dart';

final connectServiceProvider = Provider<ConnectService>((ref) {
  final service = ConnectService(
    ref.watch(audioHandlerProvider),
    library: ref.watch(libraryRepositoryProvider),
    playlists: ref.watch(playlistRepositoryProvider),
  );
  // No library change stream exists: a received transfer bumps the
  // service revision, and the library/storage providers refresh here.
  var seenRevision = 0;
  void onServiceChange() {
    if (service.libraryRevision != seenRevision) {
      seenRevision = service.libraryRevision;
      ref.invalidate(libraryTracksProvider);
    }
  }

  service.addListener(onServiceChange);
  ref.onDispose(() {
    service.removeListener(onServiceChange);
    service.dispose();
  });
  return service;
});
