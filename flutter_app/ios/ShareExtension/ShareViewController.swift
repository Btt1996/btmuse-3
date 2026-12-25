import UIKit
import UniformTypeIdentifiers
import Social

/// Btmus Share Extension — receives audio files shared from Files, Mail,
/// Safari, Telegram etc. and copies them into the App Group container
/// (`group.com.ahmed.btmu`/share_inbox) for the main app to import.
/// The extension never touches the library database itself: the app owns
/// import (magic bytes, SHA-256 dedup, artwork) on next foreground.
class ShareViewController: SLComposeServiceViewController {
  static let appGroup = "group.com.ahmed.btmu"
  static let inboxFolder = "share_inbox"

  private let maxBytes: Int64 = 2 * 1024 * 1024 * 1024 // 2 GB safety cap

  override func isContentValid() -> Bool { true }

  override func didSelectPost() {
    let providers = (extensionContext?.inputItems as? [NSExtensionItem])?
      .flatMap { $0.attachments ?? [] } ?? []
    guard !providers.isEmpty else {
      finish(error: "Nothing to share.")
      return
    }
    guard let container = FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: ShareViewController.appGroup)
    else {
      finish(error: "App Group container unavailable.")
      return
    }
    let inbox = container.appendingPathComponent(ShareViewController.inboxFolder, isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    } catch {
      finish(error: "Could not prepare inbox: \(error.localizedDescription)")
      return
    }

    let group = DispatchGroup()
    var copied = 0
    var lastError: String?
    let lock = NSLock()

    for provider in providers {
      let type = Self.audioType(for: provider)
      guard let audioType = type else { continue }
      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: audioType.identifier) { url, error in
        defer { group.leave() }
        if let error {
          lock.lock(); lastError = error.localizedDescription; lock.unlock()
          return
        }
        guard let url else { return }
        let name = url.lastPathComponent.isEmpty ? "shared-audio" : url.lastPathComponent
        let ext = (name as NSString).pathExtension.isEmpty ? "dat" : (name as NSString).pathExtension
        let safeName = (name as NSString).deletingPathExtension
          .replacingOccurrences(of: "/", with: "_")
        let dest = inbox.appendingPathComponent(
          "\(UUID().uuidString)-\(safeName).\(ext)")
        do {
          if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
          }
          try FileManager.default.copyItem(at: url, to: dest)
          lock.lock(); copied += 1; lock.unlock()
        } catch {
          lock.lock(); lastError = error.localizedDescription; lock.unlock()
        }
      }
      group.wait()
    }

    if copied == 0 {
      finish(error: lastError ?? "No audio file was shared.")
    } else {
      finish(error: nil)
    }
  }

  /// First audio-typed attachment on this item, or nil when the item
  /// carries only text/URLs (then it is not an audio share).
  private static func audioType(for provider: NSItemProvider) -> UTType? {
    for type in provider.registeredTypeIdentifiers {
      guard let ut = UTType(type) else { continue }
      if ut.conforms(to: .audio) || ut.conforms(to: .mpeg4Audio) ||
          ut.conforms(to: .mp3) || ut.conforms(to: .wav) ||
          ut.conforms(to: .aiff) || ut.conforms(to: .audiovisualContent) {
        return ut
      }
    }
    return nil
  }

  private func finish(error: String?) {
    if let error {
      let alert = UIAlertController(
        title: "Btmus",
        message: error,
        preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
        self.extensionContext?.cancelRequest(
          withError: NSError(domain: "com.ahmed.btmu.share", code: 1))
      })
      present(alert, animated: true)
    } else {
      extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
  }

  override func configurationItems() -> [Any]! { [] }
}
