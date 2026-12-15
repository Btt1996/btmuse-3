package com.ahmed.btmu

import com.ryanheise.audioservice.AudioServiceActivity

// audio_service requires AudioServiceActivity: with a plain FlutterActivity
// AudioService.init() throws a PlatformException (wrong Activity / engine),
// which used to kill main() before runApp() and leave a white screen.
class MainActivity : AudioServiceActivity()
