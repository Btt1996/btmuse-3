import 'package:flutter/material.dart';

import 'package:btmu/features/settings/app_icon_service.dart';

/// Settings "Change icon" section: Default (system) plus the 12
/// alternate icons (6 dark, 6 bright) as a tappable preview grid.
///
/// The current icon is read from the platform on open and marked;
/// tapping applies through [AppIconService] and only moves the mark
/// when the platform confirms. A refusal (or a platform without the
/// channel) surfaces as a snackbar + inline note — never a fake
/// success. On iOS the system shows its own confirmation dialog.
class ChangeIconSection extends StatefulWidget {
  const ChangeIconSection({super.key, this.service});

  /// Injectable for tests; defaults to the real platform channel.
  final AppIconService? service;

  @override
  State<ChangeIconSection> createState() => _ChangeIconSectionState();
}

class _ChangeIconSectionState extends State<ChangeIconSection> {
  late final AppIconService _service = widget.service ?? AppIconService();

  /// Registry id in effect; null = default. Meaningful only once
  /// [_loaded] — before that no tile is marked.
  String? _currentId;
  bool _loaded = false;
  bool _applying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final result = await _service.getCurrent();
    if (!mounted) return;
    setState(() {
      _loaded = result.isSuccess;
      _currentId = result.currentId;
      _error = result.errorMessage;
    });
  }

  Future<void> _apply(String? id, String label) async {
    if (_applying || (_loaded && _currentId == id)) return;
    setState(() => _applying = true);
    final result = await _service.setIcon(id);
    if (!mounted) return;
    setState(() {
      _applying = false;
      if (result.isSuccess) {
        _loaded = true;
        _currentId = result.currentId;
        _error = null;
      } else {
        _error = result.errorMessage;
      }
    });
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.isSuccess
            ? 'App icon changed to $label.'
            : 'Could not change the icon: ${result.errorMessage}'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Change icon', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Pick the Btmus icon for your home screen — six dark, six '
          'bright, same mark. Default follows your system appearance.',
          style: theme.textTheme.bodyMedium?.copyWith(fontSize: 12),
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            style: TextStyle(
              color: theme.colorScheme.error,
              fontSize: 12,
            ),
          ),
        ],
        const SizedBox(height: 12),
        _DefaultTile(
          selected: _loaded && _currentId == null,
          enabled: !_applying,
          onTap: () => _apply(null, 'Default · Crimson'),
        ),
        const SizedBox(height: 16),
        _groupLabel(context, 'Dark'),
        _grid(darkAppIcons),
        const SizedBox(height: 16),
        _groupLabel(context, 'Bright'),
        _grid(brightAppIcons),
      ],
    );
  }

  Widget _groupLabel(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        label,
        style: Theme.of(context)
            .textTheme
            .labelLarge
            ?.copyWith(letterSpacing: 0.6),
      ),
    );
  }

  Widget _grid(List<AppIconOption> options) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: options.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.82,
      ),
      itemBuilder: (context, i) {
        final option = options[i];
        return _IconTile(
          option: option,
          selected: _loaded && _currentId == option.id,
          enabled: !_applying,
          onTap: () => _apply(option.id, option.name),
        );
      },
    );
  }
}

class _DefaultTile extends StatelessWidget {
  const _DefaultTile({
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x14FAF9F5),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color:
                  selected ? const Color(0xFFC04D36) : const Color(0x29FAF9F5),
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.asset(
                  // 4.2 (item 11): the default icon IS the crimson icon.
                  'assets/icons/icon_crimson.png',
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Default · Crimson',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Crimson is the Btmus default',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (selected)
                const Icon(Icons.check_circle_rounded,
                    color: Color(0xFFC04D36)),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({
    required this.option,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final AppIconOption option;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${option.name} icon',
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: enabled ? onTap : null,
        child: Column(
          children: [
            Stack(
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: selected
                          ? const Color(0xFFC04D36)
                          : const Color(0x29FAF9F5),
                      width: selected ? 3 : 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      option.previewAsset,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                if (selected)
                  const Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFFC04D36),
                      size: 22,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              option.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
