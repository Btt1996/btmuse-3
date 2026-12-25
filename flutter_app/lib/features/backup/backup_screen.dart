import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/app/widgets/bt_sea_widgets.dart';
import 'package:btmu/features/backup/backup_service.dart';
import 'package:btmu/features/backup/btmu_archive_service.dart';
import 'package:btmu/features/backup/btmu_encryption.dart';

/// Backup & Restore — Btmus 4.0 Phase 2 (architecture §8).
///
/// Ahmed's fixed command: ONE single `.btmu` file with ALL the songs
/// inside it. Export streams the archive to a temp file in documents
/// (core lane: [BtmuArchiveService]), then hands that file to the
/// system save picker — the user picks iCloud Drive in Files on
/// iPhone, Google Drive in the picker on Android. Restore picks the
/// file back, previews it, and brings every song back. Older
/// metadata-only `.btmu`/`.json` backups still restore through the
/// legacy [BackupService] path. Nothing here claims automatic sync:
/// it is a file the user saves and opens by hand.
///
/// SAVE ROUTE — verified from file_picker 10.3.10 plugin source
/// (~/.pub-cache/hosted/pub.dev/file_picker-10.3.10):
/// * `lib/src/file_picker_io.dart` `saveFile`: on iOS/Android it
///   THROWS `ArgumentError('Bytes are required on Android & iOS when
///   saving a file.')` when `bytes == null`. There is no path-based
///   save in the plugin API.
/// * Android (`FileUtils.kt`/`FilePickerDelegate.kt`): the bytes are
///   held in memory, `ACTION_CREATE_DOCUMENT` runs, then
///   `writeBytesData` writes the in-memory bytes to the chosen URI
///   and returns `uri.path` — a SAF path, not a writable [File].
///   Passing null bytes natively would create an EMPTY document.
/// * iOS (`FilePickerPlugin.m` `saveFileWithName`): the bytes are
///   written to `Documents/<fileName>` (any existing file of that
///   name is deleted first), then that file is exported with
///   `UIDocumentPickerModeExportToService`. Null bytes would export
///   a file that was just deleted.
/// * `getDirectoryPath` is not a way out either: Android returns a
///   SAF tree path (`/tree/…`, not writable as a [File]) and iOS a
///   security-scoped URL the plugin never starts accessing.
///
/// So the archive can never be handed to the picker as a path, and
/// loading a multi-GB library into memory as bytes would kill the
/// app. The route implemented here, in order:
/// 1. Native streaming export over the existing `btmu/native_bridge`
///    channel, method `exportBackupFile {path, fileName}` — the
///    native side only ever receives a path and streams the file
///    itself (iOS: `UIDocumentPickerViewController` export of the
///    existing file; Android: `ACTION_CREATE_DOCUMENT` + stream
///    copy to the chosen URI). Contract: returns `true`/a path
///    string when saved, `false`/`null` when the user cancels.
///    Until a native lane implements it, the call throws
///    [MissingPluginException] and we fall through — no behaviour
///    is faked.
/// 2. Bytes fallback through `FilePicker.saveFile`, ONLY when the
///    archive is at most [_bytesSaveCapBytes] (the bytes exist
///    several times over across the channel, so the cap is a
///    memory-safety line, not a product limit).
/// 3. Over the cap with no native route: the finished archive is
///    KEPT in the app documents folder and the screen says so
///    plainly with its size and path. It is never silently deleted
///    and never loaded into memory. This is the honest limit of
///    this build until the native streaming export lands.
///
/// The temp archive is deleted after a successful save and after a
/// user cancel at the picker. Charbon is untouched by this screen.
class BackupScreen extends ConsumerStatefulWidget {
  /// Test seam: a fake archive service (estimate/preview states).
  final BtmuArchiveService? archiveService;

  /// Test seam: pin the platform wording (goldens).
  final PlatformCopy? copy;

  /// Test seam: render the restore-preview state without a picker.
  final BtmuArchivePreview? initialArchivePreview;

  const BackupScreen({
    super.key,
    this.archiveService,
    this.copy,
    this.initialArchivePreview,
  });

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

/// Largest archive handed to `FilePicker.saveFile` as in-memory
/// bytes. See the save-route note on [BackupScreen]: the bytes are
/// copied across the platform channel and again natively, so peak
/// memory is a multiple of the archive size.
const int _bytesSaveCapBytes = 128 * 1024 * 1024;

/// Old JSON backups are metadata-only; anything bigger than this
/// that is not an archive is not a backup we can read as text.
const int _legacyJsonCapBytes = 64 * 1024 * 1024;

/// What a picked restore file actually is, judged by its first
/// bytes — never by name/extension (item 2: .btmu and JSON both
/// accepted, no renaming, iOS must not grey the file out).
enum BackupFileKind { encrypted, archive, json, unknown }

/// Sniff [head] (first ~512 bytes): encrypted .btmu magic, ZIP
/// archive (.btmu song backup), or JSON text (older library backup,
/// optional UTF-8 BOM / leading whitespace, then `{` or `[`).
BackupFileKind sniffBackupKind(List<int> head) {
  if (head.isEmpty) return BackupFileKind.unknown;
  if (BtmuEncryption.isEncrypted(head)) return BackupFileKind.encrypted;
  if (head.length >= 4 &&
      head[0] == 0x50 && // P
      head[1] == 0x4B && // K
      (head[2] == 0x03 || head[2] == 0x05 || head[2] == 0x07)) {
    return BackupFileKind.archive;
  }
  var i = 0;
  // UTF-8 BOM.
  if (head.length >= 3 &&
      head[0] == 0xEF &&
      head[1] == 0xBB &&
      head[2] == 0xBF) {
    i = 3;
  }
  while (i < head.length &&
      (head[i] == 0x20 ||
          head[i] == 0x09 ||
          head[i] == 0x0A ||
          head[i] == 0x0D)) {
    i++;
  }
  if (i < head.length && (head[i] == 0x7B || head[i] == 0x5B)) {
    return BackupFileKind.json;
  }
  return BackupFileKind.unknown;
}

const _lastBackupAtKey = 'btmu_last_backup_at_ms';
const _lastBackupBytesKey = 'btmu_last_backup_bytes';
const _lastBackupSongsKey = 'btmu_last_backup_song_count';

/// Real size, human units: B / KB / MB / GB (1024-based).
String formatBackupBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 2 : 1)} GB';
}

String _formatDate(DateTime at) {
  final local = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

enum _Phase { idle, exporting, saving, inspecting, restoring }

class _LastBackup {
  final DateTime at;
  final int bytes;
  final int songCount;
  const _LastBackup(
      {required this.at, required this.bytes, required this.songCount});
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  BtmuBackupEstimate? _estimate;
  String? _estimateError;
  bool _loadingEstimate = true;
  _LastBackup? _lastBackup;

  _Phase _phase = _Phase.idle;
  double? _progress;
  String? _progressLabel;
  BtmuCancelToken? _cancelToken;

  String? _status;
  String? _error;

  BtmuArchivePreview? _archivePreview;
  File? _pendingArchive;

  /// Decrypted temp copy of an encrypted backup being restored.
  /// Deleted on discard, on restore completion, and on a new pick —
  /// plaintext never lingers.
  File? _decryptedTemp;
  BtmuArchiveRestoreReport? _archiveReport;

  BackupPreview? _legacyPreview;
  String? _pendingJson;
  RestoreReport? _legacyReport;

  PlatformCopy get _copy => widget.copy ?? PlatformCopy.current;
  bool get _busy => _phase != _Phase.idle;
  bool get _cancellable =>
      _phase == _Phase.exporting || _phase == _Phase.restoring;

  @override
  void initState() {
    super.initState();
    if (widget.initialArchivePreview != null) {
      _archivePreview = widget.initialArchivePreview;
      _pendingArchive = File('preview.btmu');
    }
    _loadEstimate();
    _loadLastBackup();
  }

  Future<BtmuArchiveService> _archiveService() async {
    final injected = widget.archiveService;
    if (injected != null) return injected;
    final db = ref.read(localDatabaseProvider);
    return BtmuArchiveService(
      library: ref.read(libraryRepositoryProvider),
      playlists: ref.read(playlistRepositoryProvider),
      audioDirectory: await db.audioDirectory,
      artworkDirectory: await db.artworkDirectory,
      // Non-secret settings snapshot only (core strips secret-looking
      // keys again). No tokens ever enter the backup.
      settingsProvider: () => {
        'sharbon_enabled': ref.read(sharbonEnabledProvider),
        'btmu_theme_variant': ref.read(themeVariantProvider).id,
      },
      appVersion: PlatformCopy.appVersion,
    );
  }

  Future<BackupService> _legacyService() async {
    final audioDir = await ref.read(localDatabaseProvider).audioDirectory;
    final library = ref.read(libraryRepositoryProvider);
    return BackupService(
      library: library,
      playlists: ref.read(playlistRepositoryProvider),
      audioDirectory: audioDir,
      insertTrack: (track) => library.insertTrack(track),
    );
  }

  Future<void> _loadEstimate() async {
    try {
      final estimate = await (await _archiveService()).estimate();
      if (!mounted) return;
      setState(() {
        _estimate = estimate;
        _estimateError = null;
        _loadingEstimate = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _estimateError = 'Could not size up your library: $e';
        _loadingEstimate = false;
      });
    }
  }

  Future<void> _loadLastBackup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final atMs = prefs.getInt(_lastBackupAtKey);
      if (atMs == null || !mounted) return;
      setState(() {
        _lastBackup = _LastBackup(
          at: DateTime.fromMillisecondsSinceEpoch(atMs),
          bytes: prefs.getInt(_lastBackupBytesKey) ?? 0,
          songCount: prefs.getInt(_lastBackupSongsKey) ?? 0,
        );
      });
    } catch (_) {
      // Last-backup info is a nicety; never block the screen on it.
    }
  }

  Future<void> _recordLastBackup(int bytes, int songCount) async {
    final now = DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastBackupAtKey, now.millisecondsSinceEpoch);
      await prefs.setInt(_lastBackupBytesKey, bytes);
      await prefs.setInt(_lastBackupSongsKey, songCount);
    } catch (_) {
      // The backup itself saved; a prefs failure must not undo that.
    }
    if (mounted) {
      setState(() => _lastBackup =
          _LastBackup(at: now, bytes: bytes, songCount: songCount));
    }
  }

  void _onProgress(double fraction, String label) {
    if (!mounted) return;
    setState(() {
      _progress = fraction.clamp(0.0, 1.0);
      _progressLabel = label;
    });
  }

  void _cancel() => _cancelToken?.cancel();

  // ─── Export ────────────────────────────────────────────────────

  /// Export choice (item 20): plain .btmu, or encrypted with a
  /// 4-digit (or longer) code and an optional recovery code.
  /// Platform passkey unlock is not available in this build and is
  /// labelled as such — never faked.
  Future<void> _chooseExport() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: BttColors.bgCard,
        title: const Text('Save backup'),
        content: const Text(
          'One .btmu file with all your songs. Encrypt it with a '
          'code so only you can open it, or save it plain.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('plain'),
            child: const Text('Plain'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('encrypted'),
            child: const Text('Encrypted with code'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'plain') {
      await _export();
      return;
    }
    final setup = await _askEncryptionSetup();
    if (setup == null || !mounted) return;
    await _export(code: setup.code, recoverySecret: setup.recoverySecret);
  }

  Future<({String code, String? recoverySecret})?> _askEncryptionSetup() {
    final codeController = TextEditingController();
    final confirmController = TextEditingController();
    var wantRecovery = false;
    String? problem;
    return showDialog<({String code, String? recoverySecret})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: BttColors.bgCard,
          title: const Text('Encrypt backup'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Choose a code of at least 4 digits. You will need '
                  'it to restore. A 4-digit code stops casual access; '
                  'a longer code is stronger.',
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('backup-encrypt-code'),
                  controller: codeController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Code (4+ digits)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('backup-encrypt-code-confirm'),
                  controller: confirmController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Repeat code',
                    border: OutlineInputBorder(),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: wantRecovery,
                  onChanged: (v) =>
                      setDialogState(() => wantRecovery = v ?? false),
                  title: const Text('Also create a recovery code'),
                  subtitle: const Text(
                    'Save it in your password manager / passkey notes. '
                    'Platform passkey unlock is not available in this '
                    'build, so the recovery code is the second unlock.',
                  ),
                ),
                if (problem != null)
                  Text(problem!, style: TextStyle(color: BttColors.danger)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final code = codeController.text.trim();
                if (!RegExp(r'^\d{4,}$').hasMatch(code)) {
                  setDialogState(
                      () => problem = 'Code must be at least 4 digits.');
                  return;
                }
                if (code != confirmController.text.trim()) {
                  setDialogState(() => problem = 'Codes do not match.');
                  return;
                }
                String? recoverySecret;
                if (wantRecovery) {
                  recoverySecret = BtmuEncryption.generateRecoverySecret();
                  final saved = await showDialog<bool>(
                    context: dialogContext,
                    barrierDismissible: false,
                    builder: (recoveryContext) => AlertDialog(
                      backgroundColor: BttColors.bgCard,
                      title: const Text('Save your recovery code'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Shown once. Save it in your password '
                            'manager / passkey notes — Btmus does not '
                            'store it, and it cannot be shown again.',
                          ),
                          const SizedBox(height: 14),
                          SelectableText(
                            recoverySecret!,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Clipboard.setData(
                              ClipboardData(text: recoverySecret!)),
                          child: const Text('Copy'),
                        ),
                        FilledButton(
                          onPressed: () =>
                              Navigator.of(recoveryContext).pop(true),
                          child: const Text('I saved it'),
                        ),
                      ],
                    ),
                  );
                  if (saved != true) return;
                }
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext)
                      .pop((code: code, recoverySecret: recoverySecret));
                }
              },
              child: const Text('Encrypt & save'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      // Delayed: the dialog's exit animation may still rebuild the
      // fields after the future completes.
      Future<void>.delayed(const Duration(milliseconds: 500), () {
        codeController.dispose();
        confirmController.dispose();
      });
    });
  }

  Future<void> _export({String? code, String? recoverySecret}) async {
    final token = BtmuCancelToken();
    setState(() {
      _phase = _Phase.exporting;
      _cancelToken = token;
      _progress = 0;
      _progressLabel = 'Preparing your backup…';
      _error = null;
      _status = null;
      _archiveReport = null;
      _legacyReport = null;
    });
    File? temp;
    var keepTemp = false;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final fileName = BackupService.exportFileName();
      temp = File(p.join(docs.path, '.btmu-export-$fileName'));
      if (await temp.exists()) await temp.delete();

      final service = await _archiveService();
      final archive = await service.exportToFile(
        temp,
        onProgress: _onProgress,
        cancelToken: token,
      );
      temp = archive;
      if (token.isCancelled) {
        if (mounted) {
          setState(() => _status = 'Backup cancelled — nothing was saved.');
        }
        return;
      }
      var sizeBytes = await archive.length();
      final songCount = _estimate?.trackCount ?? 0;

      // Item 20: encrypt the finished archive with the chosen code.
      // BtmuEncryption works on bytes, so — like the save picker —
      // this path is memory-capped; a larger library gets an honest
      // refusal here and can still save plain (streaming encryption
      // is the missing piece, never faked).
      if (code != null) {
        if (sizeBytes > _bytesSaveCapBytes) {
          if (mounted) {
            setState(() =>
                _error = 'This backup is ${formatBackupBytes(sizeBytes)} — too '
                    'large to encrypt in memory in this build '
                    '(limit ${formatBackupBytes(_bytesSaveCapBytes)}). '
                    'Nothing was saved. Save it plain, or wait for '
                    'streaming encryption.');
          }
          return;
        }
        if (!mounted) return;
        setState(() {
          _phase = _Phase.saving;
          _progress = null;
          _progressLabel = 'Encrypting your backup…';
        });
        final encrypted = await BtmuEncryption.encrypt(
          await archive.readAsBytes(),
          code: code,
          recoverySecret: recoverySecret,
        );
        final docs = await getApplicationDocumentsDirectory();
        final encFile = File(p.join(docs.path, '.btmu-export-enc-$fileName'));
        await encFile.writeAsBytes(encrypted, flush: true);
        // Plaintext archive never survives encryption.
        try {
          await archive.delete();
        } catch (_) {}
        temp = encFile;
        sizeBytes = encrypted.length;
      }

      if (!mounted) return;
      setState(() {
        _phase = _Phase.saving;
        _progress = null;
        _progressLabel = null;
      });

      final outcome = await _saveArchive(archive, fileName, sizeBytes);
      if (!mounted) return;
      switch (outcome) {
        case _SaveOutcome.saved:
          await _recordLastBackup(sizeBytes, songCount);
          if (mounted) {
            setState(() => _status = code == null
                ? 'Backup saved — one .btmu file, '
                    '${formatBackupBytes(sizeBytes)}, with all your '
                    'songs inside.'
                : 'Encrypted backup saved — one .btmu file, '
                    '${formatBackupBytes(sizeBytes)}, locked with '
                    'your code.');
          }
        case _SaveOutcome.cancelled:
          setState(() => _status = 'Save cancelled — nothing was saved.');
        case _SaveOutcome.tooLargeForPicker:
          // Honest limit (see class doc): keep the finished archive
          // in documents, say exactly where and how big it is.
          keepTemp = true;
          setState(() => _error =
              'Your backup is built (${formatBackupBytes(sizeBytes)}), but it is '
                  'too large for this build\'s save picker, which would have to load '
                  'the whole file into memory. The finished .btmu file is kept inside '
                  'the app at:\n${archive.path}\n'
                  'It was not deleted. Saving a backup this large needs the '
                  'streaming export this build does not have yet.');
      }
      unawaited(_loadEstimate());
    } catch (e) {
      if (!mounted) return;
      if (token.isCancelled) {
        setState(() => _status = 'Backup cancelled — nothing was saved.');
      } else {
        setState(() => _error = 'Backup failed: $e');
      }
    } finally {
      if (!keepTemp && temp != null) {
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {
          // A leftover temp file must never mask the real result.
        }
      }
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _cancelToken = null;
          _progress = null;
          _progressLabel = null;
        });
      }
    }
  }

  /// Hands the finished archive to the user-chosen destination.
  /// Native streaming first, capped bytes fallback second — see the
  /// save-route evidence on [BackupScreen].
  Future<_SaveOutcome> _saveArchive(
    File archive,
    String fileName,
    int sizeBytes,
  ) async {
    // 1) Native streaming export (path only, never bytes). Not yet
    //    implemented natively: MissingPluginException = fall through.
    try {
      const channel = MethodChannel('btmu/native_bridge');
      final result = await channel.invokeMethod<Object?>(
        'exportBackupFile',
        {'path': archive.path, 'fileName': fileName},
      );
      if (result == true || (result is String && result.isNotEmpty)) {
        return _SaveOutcome.saved;
      }
      return _SaveOutcome.cancelled;
    } on MissingPluginException {
      // No native streaming export in this build — bytes route below.
    } on PlatformException catch (e) {
      if (e.code != 'unavailable') rethrow;
    }

    // 2) file_picker bytes route, memory-capped.
    if (sizeBytes > _bytesSaveCapBytes) {
      return _SaveOutcome.tooLargeForPicker;
    }
    final bytes = await archive.readAsBytes();
    final savedPath = await FilePicker.platform.saveFile(
      dialogTitle: _copy.backupSaveButtonTitle,
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: const ['btmu'],
      bytes: bytes,
    );
    return savedPath == null ? _SaveOutcome.cancelled : _SaveOutcome.saved;
  }

  // ─── Restore ───────────────────────────────────────────────────

  Future<void> _deleteDecryptedTemp() async {
    final temp = _decryptedTemp;
    _decryptedTemp = null;
    if (temp == null) return;
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {}
  }

  /// Unlock prompt for an encrypted .btmu (item 20): the code, or
  /// the recovery code saved at export time. Platform passkey
  /// unlock is not available in this build — labelled, not faked.
  Future<({String? code, String? recoverySecret})?> _askUnlock() {
    final controller = TextEditingController();
    var useRecovery = false;
    return showDialog<({String? code, String? recoverySecret})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: BttColors.bgCard,
          title: const Text('Encrypted backup'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(useRecovery
                  ? 'Enter the recovery code you saved when this '
                      'backup was made.'
                  : 'Enter the code this backup was locked with.'),
              const SizedBox(height: 14),
              TextField(
                key: const Key('backup-unlock-code'),
                controller: controller,
                obscureText: !useRecovery,
                keyboardType:
                    useRecovery ? TextInputType.text : TextInputType.number,
                decoration: InputDecoration(
                  labelText: useRecovery ? 'Recovery code' : 'Code',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () =>
                    setDialogState(() => useRecovery = !useRecovery),
                child: Text(useRecovery
                    ? 'Use my code instead'
                    : 'Forgot the code? Use recovery code'),
              ),
              const Text(
                'Platform passkey unlock is not available in this '
                'build.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = controller.text.trim();
                if (value.isEmpty) return;
                Navigator.of(dialogContext).pop((
                  code: useRecovery ? null : value,
                  recoverySecret: useRecovery ? value : null,
                ));
              },
              child: const Text('Unlock'),
            ),
          ],
        ),
      ),
    ).whenComplete(() => Future<void>.delayed(
          const Duration(milliseconds: 500),
          controller.dispose,
        ));
  }

  Future<void> _pickBackupFile() async {
    await _deleteDecryptedTemp();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.inspecting;
      _error = null;
      _status = null;
      _archivePreview = null;
      _pendingArchive = null;
      _archiveReport = null;
      _legacyPreview = null;
      _pendingJson = null;
      _legacyReport = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        // Item 2 (Ahmed): accept .btmu AND JSON, inspect the file
        // itself, no renaming. FileType.custom with an unknown
        // extension greys .btmu out on iOS (no registered UTI), so
        // pick ANY file and sniff the content in Dart below:
        // encrypted magic / ZIP archive / JSON text. A wrong file
        // gets a clear error, never a crash.
        type: FileType.any,
        allowMultiple: false,
        // Never load the archive into memory — path only.
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.single.path;
      if (path == null) {
        throw const BackupError(
          'Could not open the selected file from that location. '
          'Copy it to your files first, then pick it again.',
        );
      }
      var file = File(path);
      if (!await file.exists() || await file.length() == 0) {
        throw const BackupError(
          'That file is empty or could not be opened. Pick your '
          '.btmu backup (or an older .json library backup) again.',
        );
      }
      // Item 2: sniff the content itself — the name/extension is
      // never trusted and never needs renaming. Encrypted magic,
      // ZIP (PK) archive, or JSON text are the only accepted kinds.
      final head = await file
          .openRead(0, 512)
          .fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      final kind = sniffBackupKind(head);
      if (kind == BackupFileKind.unknown) {
        throw const BackupError(
          'That is not a Btmus backup. Pick a .btmu backup file or '
          'an older .json library backup — the file itself is '
          'checked, so it does not need renaming.',
        );
      }
      // Item 20: encrypted .btmu — unlock first, decrypt to a temp
      // copy, then the normal archive preview/restore path runs.
      if (BtmuEncryption.isEncrypted(head)) {
        if (await file.length() > _bytesSaveCapBytes) {
          throw BackupError(
            'This encrypted backup is '
            '${formatBackupBytes(await file.length())} — too large '
            'to decrypt in memory in this build '
            '(limit ${formatBackupBytes(_bytesSaveCapBytes)}).',
          );
        }
        if (!mounted) return;
        setState(() => _phase = _Phase.idle);
        final unlock = await _askUnlock();
        if (unlock == null || !mounted) return;
        setState(() {
          _phase = _Phase.inspecting;
          _progressLabel = 'Unlocking your backup…';
        });
        final Uint8List plain;
        try {
          plain = await BtmuEncryption.decrypt(
            await file.readAsBytes(),
            code: unlock.code,
            recoverySecret: unlock.recoverySecret,
          );
        } catch (_) {
          throw const BackupError(
            'That code did not unlock this backup. Check the code '
            '(or recovery code) and pick the file again.',
          );
        }
        final docs = await getApplicationDocumentsDirectory();
        final decrypted =
            File(p.join(docs.path, '.btmu-restore-decrypted.btmu'));
        await decrypted.writeAsBytes(plain, flush: true);
        _decryptedTemp = decrypted;
        file = decrypted;
      }
      if (await BtmuArchiveService.isArchiveBackup(file)) {
        final preview = await (await _archiveService()).inspect(file);
        if (!mounted) return;
        setState(() {
          _archivePreview = preview;
          _pendingArchive = file;
        });
      } else {
        // Legacy metadata-only JSON backup: read as text, size-capped.
        if (await file.length() > _legacyJsonCapBytes) {
          throw const BackupError(
            'That JSON file is too large to be an older Btmus '
            'library backup.',
          );
        }
        final String json;
        try {
          json = utf8.decode(await file.readAsBytes());
        } on FormatException {
          throw const BackupError(
            'That file is not readable as a Btmus JSON backup.',
          );
        }
        final preview = await (await _legacyService()).importPreview(json);
        if (!mounted) return;
        setState(() {
          _legacyPreview = preview;
          _pendingJson = json;
        });
      }
    } on BackupFormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on BackupError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not read that backup: $e');
    } finally {
      if (mounted) setState(() => _phase = _Phase.idle);
    }
  }

  Future<void> _confirmArchiveRestore() async {
    final file = _pendingArchive;
    if (file == null) return;
    final token = BtmuCancelToken();
    setState(() {
      _phase = _Phase.restoring;
      _cancelToken = token;
      _progress = 0;
      _progressLabel = 'Restoring your songs…';
      _error = null;
    });
    try {
      final report = await (await _archiveService()).restore(
        file,
        confirm: true,
        onProgress: _onProgress,
        cancelToken: token,
      );
      ref.invalidate(libraryTracksProvider);
      ref.invalidate(playlistsProvider);
      ref.invalidate(storageStatsProvider);
      await _applyRestoredSettings(report.restoredSettings);
      await _deleteDecryptedTemp();
      if (!mounted) return;
      setState(() {
        _archiveReport = report;
        _archivePreview = null;
        _pendingArchive = null;
        _status = 'Restore complete — your songs are back.';
      });
      unawaited(_loadEstimate());
    } catch (e) {
      if (!mounted) return;
      if (token.isCancelled) {
        setState(
            () => _status = 'Restore cancelled — your library is unchanged.');
      } else {
        setState(() => _error = 'Restore failed: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _cancelToken = null;
          _progress = null;
          _progressLabel = null;
        });
      }
    }
  }

  /// Applies restored settings through an allowlist — only the two
  /// non-secret preferences this screen itself puts into a backup.
  /// Anything else in the file is ignored, never trusted blindly.
  Future<void> _applyRestoredSettings(Map<String, Object?> settings) async {
    try {
      final sharbon = settings['sharbon_enabled'];
      if (sharbon is bool) {
        ref.read(sharbonEnabledProvider.notifier).state = sharbon;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('sharbon_enabled', sharbon);
      }
      final variantId = settings['btmu_theme_variant'];
      if (variantId is String) {
        for (final variant in BttThemeVariant.values) {
          if (variant.id == variantId) {
            ref.read(themeVariantProvider.notifier).state = variant;
          }
        }
      }
    } catch (_) {
      // Songs restored; a settings hiccup must not undo that.
    }
  }

  Future<void> _confirmLegacyRestore() async {
    final json = _pendingJson;
    if (json == null) return;
    setState(() {
      _phase = _Phase.restoring;
      _progress = null;
      _progressLabel = 'Restoring library file…';
      _error = null;
    });
    try {
      final report =
          await (await _legacyService()).restore(json, confirm: true);
      ref.invalidate(libraryTracksProvider);
      ref.invalidate(playlistsProvider);
      ref.invalidate(storageStatsProvider);
      if (!mounted) return;
      setState(() {
        _legacyReport = report;
        _legacyPreview = null;
        _pendingJson = null;
        _status = 'Restore complete.';
      });
      unawaited(_loadEstimate());
    } on BackupError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Restore failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _progressLabel = null;
        });
      }
    }
  }

  void _discardPreview() {
    unawaited(_deleteDecryptedTemp());
    setState(() {
      _archivePreview = null;
      _pendingArchive = null;
      _legacyPreview = null;
      _pendingJson = null;
      _error = null;
    });
  }

  // ─── Build ─────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final copy = _copy;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Backup & Restore'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
        children: [
          const _Eyebrow('ONE FILE · ALL YOUR SONGS'),
          const SizedBox(height: 8),
          Text(
            copy.backupHeadline,
            style: const TextStyle(
              color: Color(0xFFFAF9F5),
              fontSize: 38,
              height: 1.0,
              letterSpacing: -0.4,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            copy.exportLibraryFileBody,
            style: const TextStyle(
              color: Color(0xA8FAF9F5),
              fontSize: 14,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          _EstimateCard(
            estimate: _estimate,
            loading: _loadingEstimate,
            error: _estimateError,
            lastBackup: _lastBackup,
          ),
          const SizedBox(height: 14),
          _ActionCard(
            icon: Icons.cloud_upload_rounded,
            terra: false,
            title: copy.backupSaveButtonTitle,
            subtitle: copy.backupSaveHint,
            pill: 'ONE FILE',
            enabled: !_busy,
            onTap: _chooseExport,
          ),
          const SizedBox(height: 13),
          _ActionCard(
            icon: Icons.cloud_download_rounded,
            terra: true,
            title: copy.backupRestoreButtonTitle,
            subtitle: copy.backupRestoreHint,
            enabled: !_busy,
            onTap: _pickBackupFile,
            indent: 24,
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            _ProgressCard(
              label: _progressLabel ??
                  switch (_phase) {
                    _Phase.saving => 'Waiting for you to pick where to save…',
                    _Phase.inspecting => 'Reading your backup…',
                    _ => 'Working…',
                  },
              fraction: _progress,
              onCancel: _cancellable ? _cancel : null,
            ),
          ],
          if (_archivePreview != null) ...[
            const SizedBox(height: 16),
            _ArchivePreviewCard(
              preview: _archivePreview!,
              busy: _busy,
              onConfirm: _busy ? null : _confirmArchiveRestore,
              onCancel: _busy ? null : _discardPreview,
            ),
          ],
          if (_legacyPreview != null) ...[
            const SizedBox(height: 16),
            _LegacyPreviewCard(
              preview: _legacyPreview!,
              busy: _busy,
              onConfirm: _busy ? null : _confirmLegacyRestore,
              onCancel: _busy ? null : _discardPreview,
            ),
          ],
          if (_archiveReport != null) ...[
            const SizedBox(height: 16),
            _ReportCard(
              title: 'Your songs are back',
              body: _archiveReport!.summary,
            ),
          ],
          if (_legacyReport != null) ...[
            const SizedBox(height: 16),
            _ReportCard(title: 'Restore report', body: _legacyReport!.summary),
          ],
          if (_status != null) ...[
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.check_circle_rounded,
                    size: 18, color: BttColors.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _status!,
                    style: const TextStyle(
                      color: Color(0xFFFAF9F5),
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: _glass(radius: 22).copyWith(
                border:
                    Border.all(color: BttColors.danger.withValues(alpha: 0.55)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded,
                      size: 18, color: BttColors.danger),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: Color(0xFFFAF9F5),
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          const Text(
            'Restore never overwrites anything: songs already in your '
            'library are left untouched, and playlists with an existing '
            'name are skipped.',
            style: TextStyle(
              color: Color(0x8CFAF9F5),
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

enum _SaveOutcome { saved, cancelled, tooLargeForPicker }

// ─── Design v2 pieces (lane-local copies of settings_screen's
// V2Card/v2Glass values; that file imports this one, so importing
// back would be circular). Glass: white .11→.035 gradient, 1px
// white .16 border, radius 28. ──────────────────────────────────

BoxDecoration _glass({double radius = 28}) => BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x1CFAF9F5), Color(0x09FAF9F5)],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x29FAF9F5)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x73000000),
          blurRadius: 44,
          offset: Offset(0, 20),
        ),
      ],
    );

class _Eyebrow extends StatelessWidget {
  final String text;
  const _Eyebrow(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Color(0x9EFAF9F5),
        fontSize: 10.5,
        letterSpacing: 2.7,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// Liquid island disc — same btbg55 pour as settings' V2IslandDisc:
/// 52% dominant, 25% fixed ivory/neutral, 18% other palette, red rim.
class _IslandDisc extends StatelessWidget {
  final IconData icon;
  final bool terra;
  const _IslandDisc({required this.icon, required this.terra});
  static const double size = 56;

  @override
  Widget build(BuildContext context) {
    final dominant = terra ? const Color(0xFFC04D36) : const Color(0xFF6D2797);
    final accent = terra ? const Color(0xFF6D2797) : const Color(0xFFC04D36);
    const r = BorderRadius.only(
      topLeft: Radius.elliptical(size * 0.34, size * 0.44),
      topRight: Radius.elliptical(size * 0.66, size * 0.38),
      bottomRight: Radius.elliptical(size * 0.58, size * 0.62),
      bottomLeft: Radius.elliptical(size * 0.42, size * 0.56),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 1.3,
          colors: [
            Color.lerp(dominant, Colors.white, 0.18)!,
            dominant,
            const Color(0xFFCFC8B8),
            const Color(0xFF8A8172),
            accent,
            const Color(0xFF8B192E),
          ],
          stops: const [0, 0.52, 0.68, 0.77, 0.95, 1.0],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 24,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Icon(icon, size: size * 0.42, color: Colors.white),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  const _Pill(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF9B2D86).withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(999),
        border:
            Border.all(color: const Color(0xFFFF9BB0).withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: const TextStyle(
          color: Color(0xFFBFE9F7),
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  final IconData icon;
  final bool terra;
  final String title;
  final String subtitle;
  final String? pill;
  final bool enabled;
  final VoidCallback onTap;
  final double indent;

  const _ActionCard({
    required this.icon,
    required this.terra,
    required this.title,
    required this.subtitle,
    this.pill,
    required this.enabled,
    required this.onTap,
    this.indent = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(28),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: _glass(),
              child: Row(
                children: [
                  _IslandDisc(icon: icon, terra: terra),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Color(0xFFFAF9F5),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: Color(0x9EFAF9F5),
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (pill != null)
                    _Pill(pill!)
                  else
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: Color(0x8CFAF9F5),
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EstimateCard extends StatelessWidget {
  final BtmuBackupEstimate? estimate;
  final bool loading;
  final String? error;
  final _LastBackup? lastBackup;

  const _EstimateCard({
    required this.estimate,
    required this.loading,
    required this.error,
    required this.lastBackup,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Eyebrow('YOUR BACKUP FILE'),
          const SizedBox(height: 12),
          if (loading)
            const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Text(
                  'Sizing up your library…',
                  style: TextStyle(color: Color(0xA8FAF9F5), fontSize: 14),
                ),
              ],
            )
          else if (error != null)
            Text(
              error!,
              style: TextStyle(
                  color: BttColors.warning, fontSize: 13.5, height: 1.4),
            )
          else if (estimate != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  seaCount(estimate!.trackCount),
                  style: const TextStyle(
                    color: Color(0xFFFAF9F5),
                    fontSize: 34,
                    height: 1.0,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    estimate!.trackCount == 1 ? 'song' : 'songs',
                    style: const TextStyle(
                      color: Color(0xA8FAF9F5),
                      fontSize: 15,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  formatBackupBytes(estimate!.totalBytes),
                  style: const TextStyle(
                    color: Color(0xFFBFE9F7),
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'That is the real size of the one .btmu file — every song '
              'inside it, ready to restore on another phone.',
              style: TextStyle(
                color: Color(0x9EFAF9F5),
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
            if (estimate!.missingFileCount > 0) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded,
                      size: 17, color: BttColors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${seaCount(estimate!.missingFileCount)} '
                      '${estimate!.missingFileCount == 1 ? 'song has' : 'songs have'} '
                      'no audio file on this phone. The backup will not '
                      'start until ${estimate!.missingFileCount == 1 ? 'that song is' : 'those songs are'} '
                      'back on this phone or removed from the library — '
                      'a backup is never silently incomplete.',
                      style: TextStyle(
                        color: BttColors.warning,
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
          if (lastBackup != null) ...[
            const SizedBox(height: 14),
            const Divider(color: Color(0x29FAF9F5), height: 1),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.history_rounded,
                    size: 16, color: Color(0x8CFAF9F5)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Last backup ${_formatDate(lastBackup!.at)} · '
                    '${seaCount(lastBackup!.songCount)} songs · '
                    '${formatBackupBytes(lastBackup!.bytes)}',
                    style: const TextStyle(
                      color: Color(0x9EFAF9F5),
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final String label;
  final double? fraction;
  final VoidCallback? onCancel;

  const _ProgressCard({
    required this.label,
    required this.fraction,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFFFAF9F5),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (fraction != null)
                Text(
                  '${(fraction! * 100).round()}%',
                  style: const TextStyle(
                    color: Color(0xFFBFE9F7),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 8,
              backgroundColor: const Color(0x29FAF9F5),
              valueColor: const AlwaysStoppedAnimation(Color(0xFFFF9BB0)),
            ),
          ),
          if (onCancel != null) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: onCancel,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFAF9F5),
                  side: const BorderSide(color: Color(0x59FAF9F5)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String title;
  final String detail;
  final bool warning;
  const _StatRow(this.title, this.detail, {this.warning = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                color: Color(0xFFFAF9F5),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            detail,
            style: TextStyle(
              color: warning ? BttColors.warning : const Color(0x9EFAF9F5),
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfirmRow extends StatelessWidget {
  final String confirmLabel;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;
  const _ConfirmRow({
    required this.confirmLabel,
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: onConfirm,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF9B2D86),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: Text(confirmLabel),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton(
            onPressed: onCancel,
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFFAF9F5),
              side: const BorderSide(color: Color(0x59FAF9F5)),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: const Text('Cancel'),
          ),
        ),
      ],
    );
  }
}

class _ArchivePreviewCard extends StatelessWidget {
  final BtmuArchivePreview preview;
  final bool busy;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

  const _ArchivePreviewCard({
    required this.preview,
    required this.busy,
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _glass().copyWith(
        border:
            Border.all(color: const Color(0xFFFF9BB0).withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Eyebrow('BACKUP PREVIEW'),
          const SizedBox(height: 8),
          const Text(
            'Every song in this file comes back',
            style: TextStyle(
              color: Color(0xFFFAF9F5),
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (preview.createdAt != null)
                'Saved ${_formatDate(preview.createdAt!)}',
              if (preview.appVersion != null) 'Btmus ${preview.appVersion}',
              formatBackupBytes(preview.totalBytes),
            ].join(' · '),
            style: const TextStyle(color: Color(0x9EFAF9F5), fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          _StatRow(
            '${seaCount(preview.trackCount)} songs in backup',
            '${seaCount(preview.newTrackCount)} new · '
                '${seaCount(preview.alreadyInLibraryCount)} already here',
          ),
          _StatRow(
            '${seaCount(preview.playlistCount)} playlists in backup',
            'existing names are skipped',
          ),
          const SizedBox(height: 16),
          _ConfirmRow(
            confirmLabel: busy ? 'Restoring…' : 'Restore all songs',
            onConfirm: onConfirm,
            onCancel: onCancel,
          ),
        ],
      ),
    );
  }
}

/// Preview for an older metadata-only library file. Kept working
/// exactly as before, in the new glass.
class _LegacyPreviewCard extends StatelessWidget {
  final BackupPreview preview;
  final bool busy;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

  const _LegacyPreviewCard({
    required this.preview,
    required this.busy,
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final shownMissing = preview.missingAudioTrackLabels.take(5).toList();
    final extraMissing =
        preview.missingAudioTrackLabels.length - shownMissing.length;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _glass().copyWith(
        border:
            Border.all(color: const Color(0xFFFFD9CC).withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Eyebrow('OLDER LIBRARY FILE'),
          const SizedBox(height: 8),
          const Text(
            'Backup preview',
            style: TextStyle(
              color: Color(0xFFFAF9F5),
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (preview.exportedAt != null) ...[
            const SizedBox(height: 4),
            Text(
              'Exported ${_formatDate(preview.exportedAt!)}',
              style: const TextStyle(color: Color(0x9EFAF9F5), fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 4),
          const Text(
            'This older file holds library details only, no audio. '
            'New backups carry every song inside the file.',
            style: TextStyle(
                color: Color(0x9EFAF9F5), fontSize: 12.5, height: 1.4),
          ),
          const SizedBox(height: 8),
          _StatRow(
            '${seaCount(preview.trackCount)} tracks in backup',
            '${seaCount(preview.newTrackCount)} new · '
                '${seaCount(preview.alreadyInLibraryCount)} already here',
          ),
          _StatRow(
            '${seaCount(preview.playlists.length)} playlists in backup',
            '${preview.newPlaylistCount} new · '
                '${preview.existingPlaylistCount} already exist',
          ),
          if (preview.skippedEntryCount > 0)
            _StatRow(
              '${preview.skippedEntryCount} malformed entries',
              'will be skipped',
              warning: true,
            ),
          if (preview.playlists.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              'Playlists',
              style: TextStyle(
                color: Color(0xFFFAF9F5),
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            ...preview.playlists.map(
              (pl) => Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    Icon(
                      pl.alreadyExists
                          ? Icons.check_circle_rounded
                          : Icons.add_circle_outline_rounded,
                      size: 16,
                      color: pl.alreadyExists
                          ? const Color(0x8CFAF9F5)
                          : const Color(0xFFFFD9CC),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${pl.name} (${pl.trackCount} tracks)'
                        '${pl.alreadyExists ? ' — already exists, will be skipped' : ''}',
                        style: const TextStyle(
                          color: Color(0xD9FAF9F5),
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (preview.missingAudioFileCount > 0) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 16, color: BttColors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${preview.missingAudioFileCount} track'
                    '${preview.missingAudioFileCount == 1 ? '' : 's'} '
                    'have no audio file on this device and will be restored '
                    'as metadata-only:',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: BttColors.warning,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ...shownMissing.map(
              (label) => Padding(
                padding: const EdgeInsets.only(left: 24, top: 2),
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xD9FAF9F5),
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            if (extraMissing > 0)
              Padding(
                padding: const EdgeInsets.only(left: 24, top: 2),
                child: Text(
                  'and $extraMissing more…',
                  style: const TextStyle(
                    color: Color(0x9EFAF9F5),
                    fontSize: 12.5,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 16),
          _ConfirmRow(
            confirmLabel: busy ? 'Restoring…' : 'Restore backup',
            onConfirm: onConfirm,
            onCancel: onCancel,
          ),
        ],
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  final String title;
  final String body;
  const _ReportCard({required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _glass().copyWith(
        border: Border.all(color: BttColors.success.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded,
                  color: BttColors.success, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: Color(0xFFFAF9F5),
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(
              color: Color(0xD9FAF9F5),
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
