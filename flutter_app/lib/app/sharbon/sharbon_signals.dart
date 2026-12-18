import 'package:flutter/foundation.dart';

/// Real work signals for Charbon (BT Dive mapping): busy = thinking
/// (scan/search/download), connecting = sniffing. Counters so nested
/// operations cannot clear each other early.
final ValueNotifier<int> sharbonBusyCount = ValueNotifier<int>(0);
final ValueNotifier<int> sharbonConnectingCount = ValueNotifier<int>(0);

void sharbonBusyDelta(int d) =>
    sharbonBusyCount.value = (sharbonBusyCount.value + d).clamp(0, 999);
void sharbonConnectingDelta(int d) => sharbonConnectingCount.value =
    (sharbonConnectingCount.value + d).clamp(0, 999);
