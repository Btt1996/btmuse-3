import 'dart:io' show Platform;

/// Pure video-format rules for the Btmus 3.1 video room.
///
/// Playback is the official `video_player` plugin — AVPlayer on
/// iPhone, ExoPlayer on Android — so what can honestly be offered
/// differs by platform:
///
/// * Both: MP4, MOV, M4V.
/// * Android only: MKV and WEBM as well, and even there the codecs
///   inside the container are device-dependent (ExoPlayer decodes
///   with the phone's own decoders).
/// * Never promised: MKV or AVI on iPhone (AVPlayer does not play
///   them), AVI anywhere in 3.1.
///
/// An extension is only a container name. An accepted MP4 can still
/// hold a codec the phone cannot decode; that is discovered when the
/// player opens it and reported there, never hidden here.
///
/// The platform is a parameter everywhere below so the rules are
/// unit-testable without a device; [currentVideoPlatform] is the one
/// place that asks the real OS.
enum VideoPlatform { ios, android, other }

/// The platform this build is actually running on. Anything that is
/// neither iOS nor Android (tests, desktop) gets the conservative
/// both-platforms list.
VideoPlatform get currentVideoPlatform {
  if (Platform.isIOS) return VideoPlatform.ios;
  if (Platform.isAndroid) return VideoPlatform.android;
  return VideoPlatform.other;
}

/// Containers offered on every platform.
const List<String> videoExtensionsEverywhere = ['mp4', 'mov', 'm4v'];

/// Extra containers offered on Android only, device-dependent.
const List<String> videoExtensionsAndroidOnly = ['mkv', 'webm'];

/// Lowercase extensions the picker and the repository accept on
/// [platform], in display order.
List<String> videoExtensionsFor(VideoPlatform platform) {
  return switch (platform) {
    VideoPlatform.android => const [
        ...videoExtensionsEverywhere,
        ...videoExtensionsAndroidOnly,
      ],
    VideoPlatform.ios || VideoPlatform.other => videoExtensionsEverywhere,
  };
}

/// Lowercase extension of [fileName] without the dot, or null when
/// the name has none. Only the last dot counts (`clip.final.MP4` is
/// `mp4`); a leading-dot name like `.mp4` has no title and no
/// extension here, so it is refused rather than imported nameless.
String? videoExtensionOf(String fileName) {
  final base = fileName.split('/').last.split(r'\').last.trim();
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return null;
  return base.substring(dot + 1).toLowerCase();
}

/// Whether [fileName] may be imported on [platform]. Case-insensitive;
/// everything not on the platform list — AVI, MP3, no extension — is
/// refused.
bool isSupportedVideoFileName(String fileName, VideoPlatform platform) {
  final extension = videoExtensionOf(fileName);
  return extension != null && videoExtensionsFor(platform).contains(extension);
}

/// Whether [extension] (any case, with or without a leading dot) is
/// one of the Android-only, device-dependent containers, so the UI
/// can label it as such instead of promising playback.
bool isDeviceDependentVideoExtension(String extension) {
  final clean = extension.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
  return videoExtensionsAndroidOnly.contains(clean);
}

/// Display title from an imported file's name: the name without its
/// extension, trimmed. A name that leaves nothing behind becomes
/// `Untitled video` rather than an empty row.
String videoTitleFromFileName(String fileName) {
  final base = fileName.split('/').last.split(r'\').last.trim();
  final dot = base.lastIndexOf('.');
  final title = (dot > 0 ? base.substring(0, dot) : base).trim();
  return title.isEmpty ? 'Untitled video' : title;
}

/// The one honest format sentence the Videos screen shows, per
/// platform. Kept next to the rules so the words can never drift
/// away from what the picker actually accepts.
String videoFormatNote(VideoPlatform platform) {
  return switch (platform) {
    VideoPlatform.android =>
      'MP4, MOV and M4V. MKV and WEBM are accepted too, but whether '
          'they play depends on the codecs inside and on this phone.',
    VideoPlatform.ios =>
      'MP4, MOV and M4V. MKV and AVI do not play on iPhone, so they '
          'are not offered here.',
    VideoPlatform.other => 'MP4, MOV and M4V.',
  };
}

/// `12:08` under an hour, `1:02:03` at an hour or more. Negative
/// durations clamp to `0:00`.
String formatVideoDuration(Duration duration) {
  final total = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$minutes:$ss';
}
