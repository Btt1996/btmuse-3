import 'dart:io';
import 'package:btmu/app/widgets/scroll_linked_item.dart';

import 'package:file_picker/file_picker.dart';
import 'package:btmu/app/theme/font_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/user_name.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/bt_flow_controls.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/core/services/update_service.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/backup/backup_screen.dart';
import 'package:btmu/features/connect/connect_screen.dart';
import 'package:btmu/features/settings/change_icon_section.dart';
import 'package:btmu/features/scan_data/custom_cover_source_screen.dart';
import 'package:btmu/features/settings/custom_font_service.dart';
import 'package:btmu/features/mods/mods_screen.dart';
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
  //
  // Design v2 (09-settings-patreon): black glass Patreon top card,
  // Backup / Import settings / Sharbon glass cards, everything else
  // below in the same glass. "Import settings" scrolls to the real
  // theme + custom-font import — no GitHub/zip settings format
  // exists in the app, so the card does not promise one.
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _appearanceKey = GlobalKey();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(storageStatsProvider).valueOrNull;
    final mb = stats == null
        ? '0.0'
        : (stats.totalBytes / (1024 * 1024)).toStringAsFixed(1);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        toolbarHeight: 0,
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 140),
        children: [
          // Design v2 (09-settings-patreon): black glass top card, BT
          // logo, terracotta Patreon pill, URL under it.
          Container(
            padding: const EdgeInsets.fromLTRB(24, 26, 24, 22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xE0141413), Color(0x8C141413)],
              ),
              borderRadius: BorderRadius.circular(36),
              border: Border.all(color: const Color(0x2EFAF9F5)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x80000000),
                  blurRadius: 56,
                  offset: Offset(0, 26),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Image.asset('assets/images/bt_logo_white.png', height: 44),
                const SizedBox(height: 16),
                const Text(
                  'Btmus, by Taboubi Ahmed',
                  style: TextStyle(
                    color: Color(0xFFFAF9F5),
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'If you like it, support its maker.',
                  style: TextStyle(color: Color(0xA8FAF9F5), fontSize: 14),
                ),
                const SizedBox(height: 18),
                BtFlowPrimaryButton(
                  label: 'Support on Patreon',
                  icon: Icons.favorite_rounded,
                  expand: true,
                  onPressed: () => launchUrl(
                    Uri.parse('https://www.patreon.com/c/AhmedTaboubi'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                const SizedBox(height: 10),
                const Center(
                  child: Text(
                    'patreon.com/c/AhmedTaboubi',
                    style: TextStyle(color: Color(0x99FAF9F5), fontSize: 12),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: Text(
                    'Version ${UpdateService.currentVersion} · com.ahmed.btmu',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const ScrollLinkedItem(child: YourNameCard()),
          const SizedBox(height: 22),
          // v2 cards. Backup = the real one-file library export;
          // Import settings = the real theme/font import below (no
          // GitHub/zip settings format exists, so none is promised);
          // Sharbon = persisted on/off for the overlay.
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.blue,
            icon: Icons.cloud_rounded,
            title: PlatformCopy.current.backupSettingsTitle,
            subtitle: PlatformCopy.current.backupSettingsSubtitle,
            trailing: const V2Pill('ONE FILE'),
            onTap: () => Navigator.of(context)
                .push(BttPageRoute<void>(builder: (_) => const BackupScreen())),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.terra,
            icon: Icons.auto_awesome_rounded,
            title: 'Import settings',
            subtitle: 'Major modifications from GitHub repo or zip',
            chevron: true,
            indent: 24,
            onTap: () => Navigator.of(context)
                .push(BttPageRoute<void>(builder: (_) => const ModsScreen())),
          )),
          const SizedBox(height: 13),
          const _SharbonCard(),
          const SizedBox(height: 22),
          // Phase 6, item 27 — update-check card (GitHub releases via
          // UpdateService; honest copy, no in-app install).
          const _UpdateCheckCard(),
          const SizedBox(height: 16),
          // v3.0.5, item 12 — themes; item 9 — custom font import.
          // The v2 "Import settings" card scrolls here.
          KeyedSubtree(
            key: _appearanceKey,
            child: const _ThemeSection(),
          ),
          const SizedBox(height: 16),
          // Item 16: light-on-resources mode.
          const ScrollLinkedItem(child: _LightOnResourcesCard()),
          const SizedBox(height: 22),
          const _FontCard(),
          const SizedBox(height: 16),
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.blue,
            icon: Icons.graphic_eq_rounded,
            title: 'Audio Engine & Extreme Boost (300%)',
            subtitle: 'Equalizer, boost and output',
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const AudioSettingsScreen()),
            ),
          )),
          const SizedBox(height: 13),
          // Ahmed 2026-12-25: crossing 100% on the player volume line
          // (boost to 300%) requires enabling it here in Settings.
          const ScrollLinkedItem(child: _BoostOver100Card()),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.terra,
            icon: Icons.send_rounded,
            title: 'Telegram Bot Sync',
            subtitle: 'Your bot, your channels',
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const TelegramScreen()),
            ),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.night,
            icon: Icons.link_rounded,
            title: 'Btmus Connect',
            subtitle:
                'Pair any two devices — two iPhones, two Androids, or mixed',
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const ConnectScreen()),
            ),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.ivory,
            icon: Icons.smart_display_outlined,
            title: 'Videos',
            subtitle: 'MP4, MOV and M4V, kept apart from music',
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const VideosScreen()),
            ),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.blue,
            icon: Icons.backup_rounded,
            title: 'Backup & Restore',
            subtitle: 'One .btmu file with all your songs — or restore one',
            onTap: () => Navigator.of(context)
                .push(BttPageRoute<void>(builder: (_) => const BackupScreen())),
          )),
          const SizedBox(height: 20),
          // 3.2: earphone-button behaviour, documented where a person
          // would look for it (PlatformCopy says which platform reads
          // the presses).
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: v2Glass(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const V2IslandDisc(
                    kind: V2Island.terra,
                    icon: Icons.headphones_rounded,
                    size: 44),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Earphone button',
                        style: TextStyle(
                          color: BttColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        PlatformCopy.current.earphoneControlsNote,
                        style: TextStyle(
                          color: BttColors.textSecondary,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          // 4.2 (item 7): cover check can use a custom source set here.
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.terra,
            icon: Icons.image_search_rounded,
            title: 'Cover check custom source',
            subtitle: 'Use your own cover URL template when scanning a song',
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(
                  builder: (_) => const CustomCoverSourceScreen()),
            ),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: _SettingsRow(
            island: V2Island.night,
            icon: Icons.sd_storage_rounded,
            title: 'Offline Storage Footprint',
            subtitle:
                '${stats?.trackCount ?? 0} tracks · $mb MB stored in App Documents'
                '${(stats?.duplicateGroupsCount ?? 0) > 0 ? ' · ${stats!.duplicateGroupsCount} duplicate group(s) — tap to review' : ' · tap for breakdown & duplicates'}',
            onTap: () => Navigator.of(context).push(
              BttPageRoute<void>(
                builder: (_) => const StorageDashboardScreen(),
              ),
            ),
          )),
          const SizedBox(height: 22),
          // Ahmed 2026-12-25: Change icon is the last Settings option.
          const ChangeIconSection(),
        ],
      ),
    );
  }
}

/// Ahmed item 16 (2026-12-25): "Light on resources" — freezes the
/// oil/sea animation and other motion, pauses the RAM readout and
/// shrinks cover decoding, saving battery and memory. Only the
/// play/pause button keeps its animation. Enforcement lives in each
/// animated surface reading [BtResourceMode.low]; this card is the
/// one switch.
class _LightOnResourcesCard extends StatelessWidget {
  const _LightOnResourcesCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: v2Glass(),
      child: ValueListenableBuilder<bool>(
        valueListenable: BtResourceMode.low,
        builder: (context, low, _) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const V2IslandDisc(
                kind: V2Island.ivory, icon: Icons.eco_rounded, size: 44),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Light on resources',
                    style: TextStyle(
                      color: BttColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Freezes the oil and sea animation and calms other '
                    'motion to save battery and memory. Only play/pause '
                    'keeps moving. Music and everything else work as usual.',
                    style: TextStyle(
                      color: BttColors.textSecondary,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            BtFlowToggle(
              value: low,
              semanticLabel: 'Light on resources',
              onChanged: (value) => BtResourceMode.setLow(value),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings gate for player volume over 100% (Ahmed 2026-12-25).
/// Off: the player volume line stops at 100%. On: it may cross
/// 100% into boost, up to 300%. Turning it off also returns any
/// current boost to 100% so the gate is never bypassed.
class _BoostOver100Card extends ConsumerWidget {
  const _BoostOver100Card();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(audioSettingsProvider);
    final on = settings.boostOver100Enabled;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: v2Glass(),
      child: Row(
        children: [
          const V2IslandDisc(
              kind: V2Island.blue, icon: Icons.volume_up_rounded, size: 44),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Allow volume over 100%',
                  style: TextStyle(
                    color: BttColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  on
                      ? 'Player volume can cross 100%, boost to 300%'
                      : 'Player volume stops at 100% until you enable boost',
                  style: TextStyle(
                    color: BttColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          BtFlowToggle(
            switchKey: const ValueKey('settings-boost-over-100-toggle'),
            semanticLabel: 'Allow volume over 100%',
            value: on,
            onChanged: (value) async {
              final next = settings.copyWith(
                boostOver100Enabled: value,
                volumeMultiplier: value ? settings.volumeMultiplier : 1.0,
              );
              ref.read(audioSettingsProvider.notifier).state = next;
              await ref.read(audioHandlerProvider).applyAudioSettings(next);
            },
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
      decoration: v2Glass(),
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
              'Check whether a newer Btmus release is published on GitHub.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ] else
            _statusBody(context, result),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: BtFlowSecondaryButton(
                  label: result == null ? 'Check for Updates' : 'Check Again',
                  icon: Icons.refresh_rounded,
                  expand: true,
                  onPressed: _checking ? null : _check,
                ),
              ),
              if (result?.status == UpdateCheckStatus.updateAvailable &&
                  result?.releaseUrl != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: BtFlowPrimaryButton(
                    label: 'Copy Release Link',
                    icon: Icons.link_rounded,
                    expand: true,
                    onPressed: () => _copyReleaseLink(result!.releaseUrl!),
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
              tileColor: BttColors.glassSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: BorderSide(color: BttColors.borderSubtle),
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
                  ? const Icon(
                      Icons.check_circle_rounded,
                      color: BtFlowColors.crimsonBright,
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
      decoration: v2Glass(),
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
          const SizedBox(height: 14),
          const Text('Use my font for'),
          const SizedBox(height: 8),
          BtFlowSegmented<FontScope>(
            semanticLabel: 'Use my font for',
            segments: const [
              BtFlowSegment(value: FontScope.whole, label: 'Whole app'),
              BtFlowSegment(value: FontScope.small, label: 'Small titles'),
              BtFlowSegment(value: FontScope.big, label: 'Big titles'),
            ],
            selected: FontScope.current,
            onChanged: (choice) {
              FontScope.select(choice, ProviderScope.containerOf(context));
              setState(() {});
            },
          ),
          const SizedBox(height: 6),
          const Text('Big titles are song names and large headings.',
              style: TextStyle(fontSize: 12)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: BtFlowPrimaryButton(
                  label: _currentFile == null
                      ? 'Import Font (.ttf / .otf)'
                      : 'Change Font',
                  icon: Icons.file_upload_rounded,
                  expand: true,
                  onPressed: _busy ? null : _importFont,
                ),
              ),
              if (_currentFile != null) ...[
                const SizedBox(width: 10),
                BtFlowDestructiveButton(
                  label: 'Remove',
                  onPressed: _busy ? null : _removeFont,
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

/// Sharbon on/off (design v2 card). Persisted in SharedPreferences
/// under [sharbonEnabledKey], default ON ("He lives here now"). The
/// shell overlay reads the same key to show or hide Sharbon.
const String sharbonEnabledKey = 'sharbon_enabled';

class _SharbonCard extends StatefulWidget {
  const _SharbonCard();

  @override
  State<_SharbonCard> createState() => _SharbonCardState();
}

class _SharbonCardState extends State<_SharbonCard> {
  bool _on = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _on = prefs.getBool(sharbonEnabledKey) ?? true);
      }
    }).catchError((_) {});
  }

  Future<void> _toggle() async {
    final next = !_on;
    setState(() => _on = next);
    // Shell overlay follows live.
    try {
      ProviderScope.containerOf(context, listen: false)
          .read(sharbonEnabledProvider.notifier)
          .state = next;
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(sharbonEnabledKey, next);
    } catch (_) {
      // Preference store unavailable: the pill still reflects the tap
      // for this session; nothing else is claimed.
    }
  }

  @override
  Widget build(BuildContext context) {
    return ScrollLinkedItem(
        child: V2Card(
      island: V2Island.night,
      icon: Icons.pets_rounded,
      title: 'Sharbon',
      subtitle: _on ? 'He lives here now' : 'He is sleeping elsewhere',
      trailing: BtFlowToggle(
        value: _on,
        semanticLabel: 'Sharbon',
        onChanged: (_) => _toggle(),
      ),
      onTap: _toggle,
    ));
  }
}

/// One settings row below the v2 cards: glass, island disc, chevron.
class _SettingsRow extends StatelessWidget {
  final V2Island island;
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  const _SettingsRow({
    required this.island,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return V2Card(
      island: island,
      icon: icon,
      title: title,
      subtitle: subtitle ?? '',
      chevron: true,
      onTap: onTap,
    );
  }
}

// ─── Design v2 shared pieces (lane-local copies; bt_sea_widgets is
// another lane's file). Values from screens.html: glass gradient
// white .11→.035, 1 px white .16 border, radius 28 cards, island
// cover discs 56 px with the liquid blob radius, pills 10.5 px
// letterspaced. ──────────────────────────────────────────────────────

/// v2 `.glass` card decoration.
BoxDecoration v2Glass({double radius = 28}) => BoxDecoration(
      // Item 18: glass follows the chosen brightness — ivory glass on
      // the dark sea, deeper ivory/beige glass on the pale sea.
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: BttColors.isLight
            ? const [Color(0xB8FAF9F5), Color(0x8CEDE6D6)]
            : const [Color(0x1CFAF9F5), Color(0x09FAF9F5)],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: BttColors.isLight
            ? const Color(0x2E052138)
            : const Color(0x29FAF9F5),
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x73000000),
          blurRadius: 44,
          offset: Offset(0, 20),
        ),
      ],
    );

/// v2 eyebrow + headline + sub block (`.head`).
class V2Head extends StatelessWidget {
  final String eyebrow;
  final String headline;
  final String sub;
  const V2Head({
    super.key,
    required this.eyebrow,
    required this.headline,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow.toUpperCase(),
          style: TextStyle(
            color: BttColors.textMuted,
            fontSize: 10.5,
            letterSpacing: 2.7,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          headline,
          style: TextStyle(
            color: BttColors.textPrimary,
            fontSize: 40,
            height: 0.98,
            letterSpacing: -0.4,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          sub,
          style: TextStyle(
            color: BttColors.textSecondary,
            fontSize: 14,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

enum V2Island { blue, terra, ivory, night }

/// v2 liquid island disc (`.cover`): blob radius, white glyph, gloss.
///
/// Colour proportions (Ahmed, 2026-12-17): 52% dominant liquid /
/// 25% fixed ivory-neutral-grey-brown / 18% other palette colour /
/// 5% crimson as a liquid current in the pour. Dark base
/// stays dark — the ivory band is a muted neutral, never bright
/// paper. Radial stops carry the proportions across the disc.
class V2IslandDisc extends StatelessWidget {
  final V2Island kind;
  final IconData icon;
  final double size;
  const V2IslandDisc({
    super.key,
    required this.kind,
    required this.icon,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    // Flow families: two-layer blue, beige, crimson accent only.
    final (dominant, accent) = switch (kind) {
      V2Island.blue => (BtFlowColors.blueBase, BtFlowColors.beige),
      V2Island.terra => (BtFlowColors.crimson, BtFlowColors.beige),
      V2Island.ivory => (BtFlowColors.beige, BtFlowColors.blueBase),
      V2Island.night => (BtFlowColors.deepSea, BtFlowColors.crimsonBright),
    };
    // Fixed 25% neutral: ivory -> grey-brown, same on every disc.
    const neutralLight = Color(0xFFCFC8B8);
    const neutralDark = Color(0xFF8A8172);
    // Blob radius 34% 66% 58% 42% / 44% 38% 62% 56% of the disc.
    final r = BorderRadius.only(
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
          // 55 dominant / 25 neutral / 18 accent / 2 red rim.
          colors: [
            Color.lerp(dominant, BtFlowColors.ivory, 0.18)!,
            dominant,
            neutralLight,
            neutralDark,
            accent,
            BtFlowColors.crimsonBright,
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
      child: ClipRRect(
        borderRadius: r,
        child: Stack(
          children: [
            // Gloss.
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.45, -0.65),
                    radius: 0.9,
                    colors: [
                      BtFlowColors.ivory.withValues(alpha: 0.34),
                      BtFlowColors.ivory.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: Icon(
                icon,
                size: size * 0.42,
                color: kind == V2Island.ivory
                    ? BtFlowColors.blueDeep
                    : BtFlowColors.ivory,
              ),
            ),
            // The 2%: one tiny crimson rim, nothing more.
          ],
        ),
      ),
    );
  }
}

/// v2 `.pill` (blue) / `.pill.terra`.
class V2Pill extends StatelessWidget {
  final String label;
  final bool terra;
  const V2Pill(this.label, {super.key, this.terra = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: terra
            ? BtFlowColors.crimson.withValues(alpha: 0.38)
            : BtFlowColors.blueCurrent.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: terra
              ? BtFlowColors.crimsonBright.withValues(alpha: 0.65)
              : BtFlowColors.blueCurrentBright.withValues(alpha: 0.65),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: const TextStyle(
          color: BtFlowColors.beige,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
        ),
      ),
    );
  }
}

/// v2 list card: island disc, title, sub, then pill or chevron.
/// [indent] is the v2 stagger (alternate cards pushed 24 px right).
class V2Card extends StatelessWidget {
  final V2Island island;
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final bool chevron;
  final double indent;
  final VoidCallback? onTap;

  const V2Card({
    super.key,
    required this.island,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.chevron = false,
    this.indent = 0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(28),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: v2Glass(),
            child: Row(
              children: [
                V2IslandDisc(kind: island, icon: icon),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: BttColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: BttColors.textSecondary,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  trailing!,
                ] else if (chevron) ...[
                  const SizedBox(width: 6),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: BttColors.textMuted,
                    size: 20,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
