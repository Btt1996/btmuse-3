import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../../core/networking/safe_url.dart';
import 'mod_models.dart';

/// Package intake: zip file or GitHub repo, same validator.
/// Archive attacks rejected before extraction: traversal, absolute,
/// symlinks, duplicates, executables, zip bombs, oversized.
abstract final class ModPackage {
  static const maxUncompressed = 100 * 1024 * 1024;
  static const maxFiles = 2000;
  static const maxRatio = 100;
  static const _execExt = {'.so', '.dylib', '.dll', '.exe', '.dex', '.jar', '.apk', '.ipa'};

  static ModPreview validateZip(List<int> bytes,
      {required String source, String? commit, String? stripPrefix}) {
    // Cap compressed input before any decompression (zip-bomb OOM).
    if (bytes.length > 50 * 1024 * 1024) {
      throw const ModException('Package file is over 50MB.');
    }
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(Uint8List.fromList(bytes));
    } catch (_) {
      throw const ModException('That is not a readable zip file.');
    }
    final files = <String, List<int>>{};
    var total = 0;
    for (final entry in archive) {
      var name = entry.name.replaceAll('\\', '/');
      if (stripPrefix != null && name.startsWith(stripPrefix)) {
        name = name.substring(stripPrefix.length);
      }
      if (name.isEmpty || name.endsWith('/')) continue;
      if (name.startsWith('/') || name.split('/').contains('..') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(name)) {
        throw ModException('Unsafe path in package: $name');
      }
      if (entry.isSymbolicLink || (entry.mode & 0xF000) == 0xA000) {
        throw ModException('Symlinks are not allowed in mods: $name');
      }
      if (files.keys.any((k) => k.toLowerCase() == name.toLowerCase())) {
        throw ModException('Duplicate file in package: $name');
      }
      // Header size check BEFORE materializing decompressed content.
      if (entry.size > maxUncompressed ||
          total + entry.size > maxUncompressed) {
        throw const ModException('Package is over 100MB uncompressed.');
      }
      final lower = name.toLowerCase();
      if (_execExt.any(lower.endsWith)) {
        throw ModException('Native/executable files are not allowed in mods: $name');
      }
      if (files.length >= maxFiles) {
        throw const ModException('Package has too many files (over 2000).');
      }
      final content = entry.content as List<int>;
      total += content.length;
      if (total > maxUncompressed) {
        throw const ModException('Package is over 100MB uncompressed.');
      }
      if (bytes.isNotEmpty && total > bytes.length * maxRatio && total > 1024 * 1024) {
        throw const ModException('Package looks like a zip bomb (ratio over 100:1).');
      }
      files[name] = content;
    }
    // Full Btmus fork detection: plain message, never pretend to apply.
    final pubspec = files['pubspec.yaml'];
    if (pubspec != null &&
        utf8.decode(pubspec, allowMalformed: true).contains('name: btmu') &&
        files.containsKey('lib/main.dart')) {
      throw const ModException(
          'This is a full Btmus fork, not a mod. A fork is a new app: '
          'build its IPA/APK and install that. Btmus cannot apply it inside.');
    }
    final manifestBytes = files['manifest.json'];
    if (manifestBytes == null) {
      throw const ModException('No manifest.json at the package root.');
    }
    final manifest = ModManifest.decode(manifestBytes);
    for (final m in manifest.modules) {
      if (!files.containsKey(m.file)) {
        throw ModException('Module file missing from package: ${m.file}');
      }
    }
    for (final s in manifest.scripts) {
      if (!files.containsKey(s.entry)) {
        throw ModException('Script missing from package: ${s.entry}');
      }
    }
    return ModPreview(
      manifest: manifest, source: source, commit: commit,
      fileCount: files.length, totalBytes: total, files: files,
    );
  }

  static Map<String, String> hashes(Map<String, List<int>> files) =>
      files.map((k, v) => MapEntry(k, sha256.convert(v).toString()));

  /// Parses github.com/owner/repo[/tree/ref] — nothing else.
  static ({String owner, String repo, String? ref})? parseGitHubUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.host != 'github.com') return null;
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.length < 2) return null;
    String? ref;
    if (parts.length >= 4 && parts[2] == 'tree') ref = parts[3];
    return (
      owner: parts[0],
      repo: parts[1].replaceAll(RegExp(r'\.git$'), ''),
      ref: ref,
    );
  }

  /// Resolves repo to a pinned commit via api.github.com (no token),
  /// downloads the codeload zipball at that commit, validates it.
  /// [fetch] injectable for tests.
  static Future<ModPreview> fromGitHub(
    String input, {
    Future<List<int>> Function(Uri url)? fetch,
  }) async {
    final parsed = parseGitHubUrl(input);
    if (parsed == null) {
      throw const ModException('Paste a github.com/owner/repo link.');
    }
    final get = fetch ?? _safeGet;
    final ref = parsed.ref ?? 'HEAD';
    final api = Uri.parse(
        'https://api.github.com/repos/${parsed.owner}/${parsed.repo}/commits/$ref');
    List<int> apiBytes;
    try {
      apiBytes = await get(api);
    } on SafeUrlException catch (e) {
      throw ModException('GitHub lookup failed: ${e.message}');
    }
    Object? raw;
    try {
      raw = jsonDecode(utf8.decode(apiBytes));
    } catch (_) {
      throw const ModException('GitHub gave an unreadable answer (rate limit?).');
    }
    final sha = raw is Map ? raw['sha'] as String? : null;
    if (sha == null || sha.length < 7) {
      throw const ModException('Could not pin that repo to a commit (rate limit?).');
    }
    final zipUrl = Uri.parse(
        'https://codeload.github.com/${parsed.owner}/${parsed.repo}/zip/$sha');
    final zipBytes = await get(zipUrl);
    // GitHub zipballs wrap everything in repo-sha/ — find the prefix
    // from the manifest location instead of guessing.
    final prefix = _manifestPrefix(zipBytes);
    return validateZip(zipBytes,
        source: 'github.com/${parsed.owner}/${parsed.repo}',
        commit: sha,
        stripPrefix: prefix);
  }

  static String? _manifestPrefix(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(Uint8List.fromList(bytes));
      for (final e in archive) {
        final name = e.name.replaceAll('\\', '/');
        if (name.endsWith('/manifest.json')) {
          return name.substring(0, name.length - 'manifest.json'.length);
        }
        if (name == 'manifest.json') return null;
      }
    } catch (_) {}
    return null;
  }

  static Future<List<int>> _safeGet(Uri url) async {
    final result = await SafeFetcher().fetch(
      url,
      maxBytes: 110 * 1024 * 1024,
      headers: const {'Accept': 'application/vnd.github+json'},
    );
    return result.bytes;
  }
}
