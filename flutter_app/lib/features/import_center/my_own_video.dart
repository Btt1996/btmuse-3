import 'package:btmu/core/utilities/audio_validator.dart';
import 'package:btmu/features/videos/video_formats.dart';

/// "My own video" routing (3.2), pure so it is unit-testable.
///
/// The feature imports a file the user already downloaded officially
/// from their own channel (YouTube Studio, Takeout, or the original
/// export) after an explicit ownership confirmation. There is no URL
/// field and no downloader: an arbitrary link cannot prove ownership,
/// so Btmus does not pretend it can.
enum OwnVideoDestination { videos, library, unsupported }

/// Where a picked own-content file belongs on [platform]: a video
/// container this phone offers goes to Videos, a supported audio
/// file goes to the Library, anything else is refused by name.
OwnVideoDestination ownVideoDestination(
  String fileName,
  VideoPlatform platform,
) {
  if (isSupportedVideoFileName(fileName, platform)) {
    return OwnVideoDestination.videos;
  }
  final ext = videoExtensionOf(fileName);
  if (ext != null && AudioValidator.supportedExtensions.contains(ext)) {
    return OwnVideoDestination.library;
  }
  return OwnVideoDestination.unsupported;
}

/// Extensions the picker offers: this platform's video containers
/// plus the library's audio formats.
List<String> ownVideoPickerExtensions(VideoPlatform platform) => [
  ...videoExtensionsFor(platform),
  ...AudioValidator.supportedExtensions,
];
