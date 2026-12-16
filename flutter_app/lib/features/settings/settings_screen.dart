import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/app/widgets/btt_logo_mark.dart';
import 'package:btmu/core/services/update_service.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/backup/backup_screen.dart';
import 'package:btmu/features/connect/connect_screen.dart';
import 'package:btmu/features/settings/custom_font_service.dart';
import 'package:btmu/features/storage/storage_dashboard.dart';
import 'package:btmu/features/telegram/telegram_screen.dart';
import 'package:btmu/features/videos/videos_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  // 3.2: no backend URL, no Piped/Invidious instances, no auth token,
  // no Jamendo key, no connectivity tester. There is no server to
  // configure; the five import rows need nothing from Settings.

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(storageStatsProvider).valueOrNull;
    final mb = stats == null
        ? '0.0'
        : (stats.totalBytes / (1024 * 1024)).toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: BttColors.bgCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: BttColors.borderSubtle),
            ),
            child: Row(
              children: [
                const BttLogoMark(size: 54),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Btmus by Taboubi Ahmed',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        'Version ${UpdateService.currentVersion} · com.ahmed.btmu',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      Text(
                        'Developer: Ahmed Taboubi',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Phase 6, item 27 — update-check card. Flutter had no update
          // checking; this card checks GitHub releases via UpdateService.
          // Honest copy throughout: there is no in-app install, so an
          // available update points at the release page (per-platform
          // wording in PlatformCopy), never a fake install button.
          const _UpdateCheckCard(),
          const SizedBox(height: 16),
          // v3.0.5, item 12 — themes: palette + layout, applied instantly.
          const _ThemeSection(),
          const SizedBox(height: 16),
          // v3.0.5, item 9 — custom font import.
          const _FontCard(),
          const SizedBox(height: 16),
          ListTile(
            tileColor: BttColors.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: Icon(
              Icons.graphic_eq_rounded,
              color: BttColors.accentViolet,
            ),
            title: const Text('Audio Engine & Extreme Boost (300%)'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const AudioSettingsScreen()),
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            tileColor: BttColors.bgCard,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            leading: Icon(Icons.send_rounded, color: BttColors.accentMagenta),
            title: const Text('Telegram Bot Sync'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const TelegramScreen()),
            ),
          ),
          const SizedBox(height: 8),
          // 3.1: Btmus Connect and Videos, one quiet row each. Their
          // screens own everything else.
          ListTile(
            tileColor: BttColors.bgCard,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            leading: Icon(Icons.link_rounded, color: BttColors.textPrimary),
            title: const Text('Btmus Connect'),
            subtitle: const Text('Control your other phone'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const ConnectScreen()),
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            tileColor: BttColors.bgCard,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            leading: Icon(Icons.smart_display_outlined,
                color: BttColors.textPrimary),
            title: const Text('Videos'),
            subtitle: const Text('MP4, MOV and M4V, kept apart from music'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const VideosScreen()),
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            tileColor: BttColors.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: Icon(Icons.backup_rounded, color: BttColors.accentViolet),
            title: const Text('Backup & Restore'),
            subtitle: const Text(
              'Export your library as JSON or restore from a backup',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context)
                .push(BttPageRoute<void>(builder: (_) => const BackupScreen())),
          ),
          const SizedBox(height: 8),
          // Single library file: the same Backup screen, opened from a
          // tile named for the job. Manual file, no automatic sync.
          ListTile(
            tileColor: BttColors.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: Icon(
              Icons.cloud_upload_rounded,
              color: BttColors.accentPink,
            ),
            title: Text(PlatformCopy.current.libraryFileTileTitle),
            subtitle: const Text(
              'Save one .btmu file with your library & playlists — audio not included, songs re-download on the other device',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context)
                .push(BttPageRoute<void>(builder: (_) => const BackupScreen())),
          ),
          const SizedBox(height: 20),
          // 3.2: earphone-button behaviour, documented where a person
          // would look for it. Android counts presses in the app;
          // iOS reads them itself — PlatformCopy says which.
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: BttColors.bgCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: BttColors.borderSubtle),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.headphones_rounded, color: BttColors.gold),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Earphone button',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        PlatformCopy.current.earphoneControlsNote,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // Storage dashboard entry point: the previously static
          // "Offline Storage Footprint" tile is now tappable and opens
          // StorageDashboardScreen (per-source usage + duplicate scan
          // with confirmed-only cleanup). No other tile changed.
          ListTile(
            tileColor: BttColors.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: Icon(
              Icons.sd_storage_rounded,
              color: BttColors.textSecondary,
            ),
            title: const Text('Offline Storage Footprint'),
            subtitle: Text(
              '${stats?.trackCount ?? 0} tracks · $mb MB stored in App Documents'
              '${(stats?.duplicateGroupsCount ?? 0) > 0 ? ' · ${stats!.duplicateGroupsCount} duplicate group(s) — tap to review' : ' · tap for breakdown & duplicates'}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(
                builder: (_) => const StorageDashboardScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Update-check card (Phase 6, item 27). Checks GitHub releases for
/// Btt Music 2.00 via [UpdateService] and renders every state honestly:
///
/// * up-to-date — current version is the latest release.
/// * update available — latest tag + release notes + the plain truth:
///   no in-app install, so the card shows the release link (copy
///   button) and says how the new build is installed by hand on this
///   platform. There is no install button.
/// * offline / error — the reason, with a retry.
/// * no releases yet — GitHub has no releases for the repo; the card
///   says so instead of claiming "up to date".
///
/// The service instance is local: no new provider was added (the
/// providers file is outside this item's scope); a coordinator can move
/// it to a provider later without changing this card's behaviour.
class _UpdateCheckCard extends StatefulWidget {
  const _UpdateCheckCard();

  @override
  State<_UpdateCheckCard> createState() => _UpdateCheckCardState();
}

class _UpdateCheckCardState extends State<_UpdateCheckCard> {
  final UpdateService _service = UpdateService();
  UpdateCheckResult? _result;
  bool _checking = false;

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      final result = await _service.checkForUpdates();
      if (mounted) setState(() => _result = result);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _copyReleaseLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Release link copied.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: BttColors.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BttColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.system_update_rounded, color: BttColors.accentViolet),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'App Updates',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: BttColors.bgCardHighlight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Current ${UpdateService.currentVersion}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_checking) ...[
            const Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text('Checking GitHub releases…'),
              ],
            ),
          ] else if (result == null) ...[
            Text(
              'Check whether a newer Btt Music release is published on GitHub.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ] else
            _statusBody(context, result),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _checking ? null : _check,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(
                    result == null ? 'Check for Updates' : 'Check Again',
                  ),
                ),
              ),
              if (result?.status == UpdateCheckStatus.updateAvailable &&
                  result?.releaseUrl != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _copyReleaseLink(result!.releaseUrl!),
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: const Text('Copy Release Link'),
                  ),
                ),
              ],
            ],
          ),
          if (result != null) ...[
            const SizedBox(height: 8),
            Text(
              'Last checked ${_formatCheckedAt(result.checkedAt)}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusBody(BuildContext context, UpdateCheckResult result) {
    switch (result.status) {
      case UpdateCheckStatus.upToDate:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.check_circle_rounded,
              size: 18,
              color: BttColors.success,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'You’re up to date — ${result.latestTag ?? result.currentVersion} '
                'is the latest release on GitHub.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        );
      case UpdateCheckStatus.updateAvailable:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.new_releases_rounded,
                  size: 18,
                  color: BttColors.accentPink,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Update available: ${result.latestTag}'
                    '${result.releaseName != null ? ' — ${result.releaseName}' : ''}',
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              PlatformCopy.current.updateInstallNote,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (result.releaseNotes != null) ...[
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: BttColors.bgCardHighlight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    result.releaseNotes!,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 12.5),
                  ),
                ),
              ),
            ],
            if (result.releaseUrl != null) ...[
              const SizedBox(height: 8),
              SelectableText(
                result.releaseUrl!,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ],
        );
      case UpdateCheckStatus.offline:
      case UpdateCheckStatus.error:
      case UpdateCheckStatus.noReleases:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: BttColors.warning,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                result.errorMessage ?? 'Could not check for updates.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        );
    }
  }

  String _formatCheckedAt(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final local = at.toLocal();
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}

/// v3.0.5, item 12 — theme picker. Each theme changes the palette AND
/// the layout (card radius, list density, chip shape) — see
/// `BttThemeVariant` / `BttThemeTokens`. The choice applies instantly
/// (the provider rebuilds the app) and is persisted in preferences.
class _ThemeSection extends ConsumerWidget {
  const _ThemeSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(themeVariantProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Appearance — Themes',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Each theme changes the colors and the layout of the app — cards, spacing and density — not just the accent color.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 10),
        for (final variant in BttThemeVariant.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              tileColor: BttColors.bgCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              leading: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: tokensFor(variant).accentGradient.colors,
                  ),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: BttColors.borderSubtle),
                ),
              ),
              title: Text(variant.displayName),
              subtitle: Text(variant.description),
              trailing: active == variant
                  ? Icon(
                      Icons.check_circle_rounded,
                      color: BttColors.accentPink,
                    )
                  : const Icon(Icons.circle_outlined),
              onTap: () async {
                ref.read(themeVariantProvider.notifier).state = variant;
                await ref
                    .read(credentialsStoreProvider)
                    .setThemeVariant(variant);
              },
            ),
          ),
      ],
    );
  }
}

/// v3.0.5, item 9 — custom font import. The user picks a `.ttf` / `.otf`
/// file; it is validated (real font magic bytes, not just the extension),
/// stored in the app container, and used app-wide for body + display
/// text. Small labels stay JetBrains Mono by design. Removing the font
/// restores the built-in Plus Jakarta Sans / Manrope pairing.
class _FontCard extends ConsumerStatefulWidget {
  const _FontCard();

  @override
  ConsumerState<_FontCard> createState() => _FontCardState();
}

class _FontCardState extends ConsumerState<_FontCard> {
  String? _currentFile;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final name =
        await ref.read(credentialsStoreProvider).getCustomFontFileName();
    if (mounted) setState(() => _currentFile = name);
  }

  Future<void> _importFont() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null) {
        setState(
          () => _message = 'Could not read that file — try picking it again.',
        );
        return;
      }
      final problem = CustomFontService.validateFontBytes(
        bytes,
        fileName: picked.name,
      );
      if (problem != null) {
        setState(() => _message = problem);
        return;
      }
      final stored = await CustomFontService.installFont(bytes, picked.name);
      final family = await CustomFontService.loadInstalledFont(stored);
      if (family == null) {
        setState(
          () => _message =
              'That font could not be loaded — try a different file.',
        );
        return;
      }
      await ref.read(credentialsStoreProvider).setCustomFontFileName(stored);
      ref.read(customFontFamilyProvider.notifier).state = family;
      setState(() {
        _currentFile = stored;
        _message = 'Font "$stored" is now used app-wide.';
      });
    } catch (e) {
      setState(() => _message = 'Font import failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeFont() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final name = _currentFile;
      if (name != null) await CustomFontService.removeInstalledFont(name);
      await ref.read(credentialsStoreProvider).setCustomFontFileName(null);
      ref.read(customFontFamilyProvider.notifier).state = null;
      setState(() {
        _currentFile = null;
        _message = 'Custom font removed — the built-in fonts are back.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: BttColors.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BttColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.font_download_rounded, color: BttColors.accentMagenta),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Custom Font',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _currentFile == null
                ? 'Built-in fonts (Plus Jakarta Sans / Manrope). Import a .ttf or .otf file to use it app-wide for body and display text.'
                : 'Using custom font "$_currentFile" app-wide. Small labels stay in the built-in mono font by design.',
            style:
                Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : _importFont,
                  icon: const Icon(Icons.file_upload_rounded, size: 18),
                  label: Text(
                    _currentFile == null
                        ? 'Import Font (.ttf / .otf)'
                        : 'Change Font',
                  ),
                ),
              ),
              if (_currentFile != null) ...[
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: _busy ? null : _removeFont,
                  child: const Text('Remove'),
                ),
              ],
            ],
          ),
          if (_message != null) ...[
            const SizedBox(height: 10),
            Text(
              _message!,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
