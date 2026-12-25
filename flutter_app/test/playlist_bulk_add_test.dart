// Bulk add-to-playlist (Ahmed, 2026-12-25): select many songs, add
// them together. The dedup planning step is pure, so it is tested
// here without a database; addTracksToPlaylist wraps it in one
// transaction.
import 'package:flutter_test/flutter_test.dart';

import 'package:btmu/data/repositories/playlist_repository.dart';

void main() {
  group('PlaylistRepository.planBulkAdd', () {
    test('adds every requested song to an empty playlist, in order', () {
      final plan = PlaylistRepository.planBulkAdd(
        existingTrackIds: const [],
        requestedTrackIds: const ['c', 'a', 'b'],
      );
      expect(plan.toAdd, ['c', 'a', 'b']);
      expect(plan.alreadyPresent, 0);
    });

    test('songs already in the playlist are counted, not duplicated', () {
      final plan = PlaylistRepository.planBulkAdd(
        existingTrackIds: const ['a', 'x'],
        requestedTrackIds: const ['a', 'b', 'c'],
      );
      expect(plan.toAdd, ['b', 'c']);
      expect(plan.alreadyPresent, 1);
    });

    test('duplicates inside the request itself collapse and count', () {
      final plan = PlaylistRepository.planBulkAdd(
        existingTrackIds: const [],
        requestedTrackIds: const ['a', 'b', 'a', 'a'],
      );
      expect(plan.toAdd, ['a', 'b']);
      expect(plan.alreadyPresent, 2);
    });

    test('every requested song is accounted for exactly once', () {
      final requested = ['a', 'b', 'a', 'c', 'x'];
      final plan = PlaylistRepository.planBulkAdd(
        existingTrackIds: const ['x', 'y'],
        requestedTrackIds: requested,
      );
      expect(plan.toAdd.length + plan.alreadyPresent, requested.length);
      expect(plan.toAdd, ['a', 'b', 'c']);
    });

    test('empty request adds nothing', () {
      final plan = PlaylistRepository.planBulkAdd(
        existingTrackIds: const ['a'],
        requestedTrackIds: const [],
      );
      expect(plan.toAdd, isEmpty);
      expect(plan.alreadyPresent, 0);
    });
  });

  group('PlaylistAddResult.summary', () {
    test('bulk add with some already there is honest', () {
      const result = PlaylistAddResult(
        playlistId: 'p1',
        playlistName: 'Road',
        added: 3,
        alreadyPresent: 2,
      );
      expect(result.summary, 'Added 3 songs to "Road" · 2 already there.');
      expect(result.requested, 5);
    });

    test('single song already there says so', () {
      const result = PlaylistAddResult(
        playlistId: 'p1',
        playlistName: 'Road',
        added: 0,
        alreadyPresent: 1,
      );
      expect(result.summary, 'Already in "Road".');
    });

    test('created playlist reports its song count', () {
      const result = PlaylistAddResult(
        playlistId: 'p2',
        playlistName: 'New',
        added: 4,
        alreadyPresent: 0,
        createdPlaylist: true,
      );
      expect(result.summary, 'Created "New" with 4 songs.');
    });
  });
}
