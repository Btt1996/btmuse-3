import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// Method channel to Dart (`btmu/native_bridge`, see `lib/core/deep_link.dart`):
  ///   - Dart → native `getInitialLink`: the link that cold-launched the app.
  ///   - Dart → native `openExternalUrl {url}`: opens an http(s) URL
  ///     (bot-link import hands a prefilled Telegram message to the bot).
  ///   - Dart → native `exportBackupFile {path, fileName}`: streams a
  ///     finished `.btmu` backup archive (can be GBs, so never bytes —
  ///     file_picker's saveFile needs the whole file in memory) to a
  ///     user-chosen destination via the document picker export flow.
  ///     Result `true` = saved, `false` = user cancelled, FlutterError
  ///     = failure. See `exportBackupFile(arguments:result:)`.
  ///   - Native → Dart `onLink <raw>`: a link that arrived while running
  ///     (Siri intent URL). Forwarded to Dart via the bridge channel.
  private var bridgeChannel: FlutterMethodChannel?
  private var launchLink: String?

  /// In-flight `exportBackupFile` state. Non-nil result = one export
  /// is already running (picker up); a second call is rejected so the
  /// first result can never be answered twice or lost. The link
  /// directory holds a hard link to the archive under its real
  /// `fileName` (see below) and is removed when the export finishes.
  /// AppDelegate itself is the picker delegate, so it stays alive for
  /// the whole export by construction.
  private var pendingExportResult: FlutterResult?
  private var pendingExportLinkDirectory: URL?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = registrar(forPlugin: "AudioEnginePlugin") {
      AudioEnginePlugin.register(with: registrar)
    }
    if let url = launchOptions?[.url] as? URL {
      launchLink = url.absoluteString
    }
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "btmu/native_bridge",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self else { result(nil); return }
        switch call.method {
        case "getInitialLink":
          result(self.launchLink)
        case "openExternalUrl":
          guard
            let args = call.arguments as? [String: Any],
            let raw = args["url"] as? String,
            let url = URL(string: raw),
            url.scheme == "http" || url.scheme == "https"
          else {
            result(FlutterError(code: "bad_url", message: "Not an http(s) URL", details: nil))
            return
          }
          UIApplication.shared.open(url, options: [:], completionHandler: nil)
          result(nil)
        case "exportBackupFile":
          self.exportBackupFile(arguments: call.arguments, result: result)
        case "sharedInboxPaths":
          // 4.2: files dropped into the App Group container by the Share
          // Extension (group.com.ahmed.btmu / share_inbox). Returned as
          // absolute paths so Dart can import them through the normal
          // library import path; already-imported entries are deleted.
          result(self.sharedInboxPaths())
        case "clearSharedInbox":
          result(self.clearSharedInbox())
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      bridgeChannel = channel

      // Change icon (`btmu/app_icon`, see
      // lib/features/settings/app_icon_service.dart): registry id
      // <-> AppIcon<PascalId> alternate icon set in Assets.xcassets,
      // declared in Info.plist CFBundleAlternateIcons. nil name =
      // default icon (which carries iOS 18 dark/tinted variants).
      // The system shows its own confirmation dialog; errors are
      // returned to Dart, never swallowed.
      let iconChannel = FlutterMethodChannel(
        name: "btmu/app_icon",
        binaryMessenger: controller.binaryMessenger
      )
      iconChannel.setMethodCallHandler { call, result in
        let assetNames: [String: String] = [
          "obsidian": "AppIconObsidian",
          "deep_harbour": "AppIconDeepHarbour",
          "bt_blue": "AppIconBtBlue",
          "ember": "AppIconEmber",
          "crimson": "AppIconCrimson",
          "umber": "AppIconUmber",
          "ivory": "AppIconIvory",
          "warm_neutral": "AppIconWarmNeutral",
          "pale_harbour": "AppIconPaleHarbour",
          "pale_terracotta": "AppIconPaleTerracotta",
          "pale_rose": "AppIconPaleRose",
          "stone_mist": "AppIconStoneMist",
        ]
        switch call.method {
        case "getCurrent":
          let current = UIApplication.shared.alternateIconName
          result(assetNames.first(where: { $0.value == current })?.key)
        case "setIcon":
          guard UIApplication.shared.supportsAlternateIcons else {
            result(FlutterError(
              code: "unsupported",
              message: "Alternate icons are not supported on this device",
              details: nil
            ))
            return
          }
          let args = call.arguments as? [String: Any]
          let name = args?["name"] as? String
          let assetName: String?
          if let name {
            guard let mapped = assetNames[name] else {
              result(FlutterError(
                code: "unknown_icon",
                message: "Unknown icon \(name)",
                details: nil
              ))
              return
            }
            assetName = mapped
          } else {
            assetName = nil
          }
          UIApplication.shared.setAlternateIconName(assetName) { error in
            if let error {
              result(FlutterError(
                code: "icon_failed",
                message: error.localizedDescription,
                details: nil
              ))
            } else {
              result(nil)
            }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// A link that arrives while the app runs (Siri intent URL). Forwarded
  /// to Dart via the bridge channel; super is NOT called, so the URL is
  /// handled exactly once, by `DeepLinkBootstrap`.
  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    bridgeChannel?.invokeMethod("onLink", arguments: url.absoluteString)
    return true
  }

  // MARK: - Share Extension inbox (4.2)

  /// Files the Share Extension wrote into the App Group container, sorted
  /// oldest-first so they import in the order they were shared.
  private func sharedInboxPaths() -> [String] {
    guard let container = FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: "group.com.ahmed.btmu")
    else { return [] }
    let inbox = container.appendingPathComponent("share_inbox", isDirectory: true)
    guard let urls = try? FileManager.default.contentsOfDirectory(
      at: inbox, includingPropertiesForKeys: [.contentModificationDateKey])
    else { return [] }
    let sorted = urls.sorted { a, b in
      let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      return da < db
    }
    return sorted.map { $0.path }
  }

  private func clearSharedInbox() -> Int {
    guard let container = FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: "group.com.ahmed.btmu")
    else { return 0 }
    let inbox = container.appendingPathComponent("share_inbox", isDirectory: true)
    guard let urls = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
    else { return 0 }
    var removed = 0
    for url in urls {
      if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
    }
    return removed
  }

  // MARK: - exportBackupFile (streaming backup save)

  /// Presents the system export picker for the finished archive at
  /// `path`. Deployment target is iOS 18 (Podfile + project), so
  /// `UIDocumentPickerViewController(forExporting:asCopy:)` (iOS 14+)
  /// is used directly, no legacy fallback. `asCopy: true` means the
  /// system streams a copy to the destination the user picks (Files,
  /// iCloud Drive, …) and our temp archive stays ours for Dart to
  /// delete — the file is never loaded into memory here.
  private func exportBackupFile(arguments: Any?, result: @escaping FlutterResult) {
    guard pendingExportResult == nil else {
      result(FlutterError(
        code: "export_busy",
        message: "A backup export is already in progress",
        details: nil
      ))
      return
    }
    guard
      let args = arguments as? [String: Any],
      let path = args["path"] as? String,
      !path.isEmpty
    else {
      result(FlutterError(
        code: "bad_path",
        message: "exportBackupFile needs a file path",
        details: nil
      ))
      return
    }
    let sourceURL = URL(fileURLWithPath: path)
    var isDirectory: ObjCBool = false
    guard
      FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory),
      !isDirectory.boolValue
    else {
      result(FlutterError(
        code: "export_missing_file",
        message: "Backup file not found: \(path)",
        details: nil
      ))
      return
    }

    // The picker proposes the exported file's own name, but Dart's
    // temp archive is called `.btmu-export-<fileName>`. Hard-link it
    // under the real `fileName` in a throwaway sibling directory
    // (same volume, so the link is instant and copies no data, however
    // large the archive) and export the link instead. If linking
    // fails for any reason, export the archive under its temp name —
    // a wrong proposed name beats a failed backup.
    let requestedName = (args["fileName"] as? String).map {
      ($0 as NSString).lastPathComponent
    }
    let fileName = (requestedName?.isEmpty == false) ? requestedName! : sourceURL.lastPathComponent
    var exportURL = sourceURL
    var linkDirectory: URL?
    if fileName != sourceURL.lastPathComponent {
      let directory = sourceURL.deletingLastPathComponent()
        .appendingPathComponent(".btmu-export-\(UUID().uuidString)", isDirectory: true)
      let linkURL = directory.appendingPathComponent(fileName)
      do {
        try FileManager.default.createDirectory(
          at: directory,
          withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: sourceURL, to: linkURL)
        exportURL = linkURL
        linkDirectory = directory
      } catch {
        try? FileManager.default.removeItem(at: directory)
      }
    }

    // Present from the topmost view controller: if something else is
    // already presented (a sheet, another picker), presenting from
    // the root would fail silently and the Dart future would hang.
    guard var presenter = window?.rootViewController else {
      if let linkDirectory {
        try? FileManager.default.removeItem(at: linkDirectory)
      }
      result(FlutterError(
        code: "export_no_presenter",
        message: "No view controller to present the export picker from",
        details: nil
      ))
      return
    }
    while let presented = presenter.presentedViewController,
          !presented.isBeingDismissed {
      presenter = presented
    }

    pendingExportResult = result
    pendingExportLinkDirectory = linkDirectory
    let picker = UIDocumentPickerViewController(forExporting: [exportURL], asCopy: true)
    picker.delegate = self
    picker.shouldShowFileExtensions = true
    presenter.present(picker, animated: true)
  }

  /// Answers the pending export exactly once and removes the hard
  /// link (the archive itself is Dart's to delete). Safe to call
  /// twice: the second call finds nothing pending and does nothing.
  private func finishExport(_ value: Any?) {
    guard let result = pendingExportResult else { return }
    pendingExportResult = nil
    if let linkDirectory = pendingExportLinkDirectory {
      pendingExportLinkDirectory = nil
      try? FileManager.default.removeItem(at: linkDirectory)
    }
    result(value)
  }
}

extension AppDelegate: UIDocumentPickerDelegate {
  /// Export finished: the system has copied the archive to the
  /// destination, so the temp file/link can go. `true` = saved.
  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    finishExport(true)
  }

  /// User backed out of the picker. `false` = cancelled, which Dart
  /// treats as a normal outcome, not an error.
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishExport(false)
  }
}
