// 3.1 transport: direct TCP phone-to-phone (dart:io). This is the only
// ConnectChannel implementation in this build; an internet data channel,
// if the spike ever passes, plugs into the same seam. No server, no relay.
import 'dart:io';

import 'connect_protocol.dart';

class SocketConnectChannel implements ConnectChannel {
  SocketConnectChannel(this._socket) {
    _socket.setOption(SocketOption.tcpNoDelay, true);
  }

  final Socket _socket;

  @override
  Stream<List<int>> get incoming => _socket;

  @override
  void add(List<int> bytes) => _socket.add(bytes);

  @override
  Future<void> close() async {
    _socket.destroy();
  }
}
