// Connect wiring. The design lane calls
// `ref.read(connectServiceProvider).startIfConfigured()` after the first
// frame: a guarded no-op without a saved ID, safe to call repeatedly.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/app_providers.dart';
import 'connect_service.dart';

final connectServiceProvider = Provider<ConnectService>((ref) {
  final service = ConnectService(ref.watch(audioHandlerProvider));
  ref.onDispose(service.dispose);
  return service;
});
