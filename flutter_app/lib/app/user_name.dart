import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The listener's own name (Ahmed, 2026-12-25): asked once on first
/// use — "Hello, what's your name?" — saved on the device, then used
/// in the Home greeting ("Good evening, NAME."). Editable any time
/// in Settings. Never sent anywhere; SharedPreferences only.
class UserNameState {
  const UserNameState({required this.loaded, this.name});
  final bool loaded;
  final String? name;
  bool get needsOnboarding => loaded && (name == null || name!.trim().isEmpty);
}

class UserNameNotifier extends StateNotifier<UserNameState> {
  UserNameNotifier() : super(const UserNameState(loaded: false));
  static const key = 'btmus_user_name';
  bool _loading = false;

  Future<void> load() async {
    if (state.loaded || _loading) return;
    _loading = true;
    try {
      final saved = (await SharedPreferences.getInstance()).getString(key);
      state = UserNameState(loaded: true, name: _clean(saved));
    } catch (_) {
      state = const UserNameState(loaded: true);
    } finally {
      _loading = false;
    }
  }

  Future<void> save(String raw) async {
    final name = _clean(raw);
    if (name == null) return;
    state = UserNameState(loaded: true, name: name);
    try {
      await (await SharedPreferences.getInstance()).setString(key, name);
    } catch (_) {
      // The name still applies for this session; a prefs failure
      // must never trap the user on the onboarding card.
    }
  }

  static String? _clean(String? raw) {
    final name = raw?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name == null || name.isEmpty) return null;
    return name.length > 40 ? name.substring(0, 40).trim() : name;
  }
}

final userNameProvider = StateNotifierProvider<UserNameNotifier, UserNameState>(
    (_) => UserNameNotifier());

/// First-use overlay: one question, one field, saved for later.
/// Sits above the app (below nothing interactive) until a name is
/// saved; the opening lockup/logo stays visible above it.
class FirstUseNameOverlay extends ConsumerStatefulWidget {
  const FirstUseNameOverlay({super.key});
  @override
  ConsumerState<FirstUseNameOverlay> createState() =>
      _FirstUseNameOverlayState();
}

class _FirstUseNameOverlayState extends ConsumerState<FirstUseNameOverlay> {
  final _controller = TextEditingController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(userNameProvider.notifier).load();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Item 4 (Ahmed: button broken, only keyboard Enter worked).
    // The button is now ALWAYS enabled and validates here, so a
    // missed onChanged rebuild (dictation, autofill, paste) can
    // never leave a dead-looking button over a filled field.
    if (_controller.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    await ref.read(userNameProvider.notifier).save(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(userNameProvider);
    if (!state.needsOnboarding) return const SizedBox.shrink();
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          color: const Color(0xB30A0A09),
          // Item 4: the card is scrollable and bottom-anchored above
          // the keyboard inset, so the save button can never sit
          // hidden under the keyboard (only Enter worked then).
          padding: EdgeInsets.fromLTRB(22, 24, 22, 28 + bottom),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SingleChildScrollView(
              reverse: true,
              child: Container(
                key: const ValueKey('first-use-name-card'),
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(24, 26, 24, 22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xF2141413), Color(0xD9141413)],
                  ),
                  borderRadius: BorderRadius.circular(36),
                  border: Border.all(color: const Color(0x2EFAF9F5)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Hello,',
                        style: TextStyle(
                            fontFamily: 'InstrumentSerif',
                            color: Color(0xFFFAF9F5),
                            fontSize: 40,
                            height: 1.05)),
                    const Text("what's your name?",
                        style: TextStyle(
                            fontFamily: 'InstrumentSerif',
                            color: Color(0xFFFAF9F5),
                            fontSize: 40,
                            height: 1.05)),
                    const SizedBox(height: 10),
                    const Text(
                        'Btmus will greet you by it. Saved on this device only — change it any time in Settings.',
                        style: TextStyle(
                            fontFamily: 'Inter',
                            color: Color(0xA8FAF9F5),
                            fontSize: 14,
                            height: 1.4)),
                    const SizedBox(height: 18),
                    TextField(
                      key: const ValueKey('first-use-name-field'),
                      controller: _controller,
                      autofocus: true,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.done,
                      maxLength: 40,
                      onSubmitted: (_) => _save(),
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(
                          fontFamily: 'Inter',
                          color: Color(0xFFFAF9F5),
                          fontSize: 18),
                      decoration: InputDecoration(
                        hintText: 'Your name',
                        hintStyle: const TextStyle(
                            fontFamily: 'Inter', color: Color(0x66FAF9F5)),
                        counterText: '',
                        filled: true,
                        fillColor: const Color(0x1AFAF9F5),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 16),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton(
                        key: const ValueKey('first-use-name-save'),
                        // Always enabled (item 4); _save validates.
                        // Dimmed only as a hint while the field is empty.
                        onPressed: _save,
                        style: FilledButton.styleFrom(
                          backgroundColor: _controller.text.trim().isEmpty
                              ? const Color(0xFFD51240).withValues(alpha: 0.45)
                              : const Color(0xFFD51240),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999)),
                          textStyle: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700),
                        ),
                        child: const Text('Save my name'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings row: shows the saved name, tap to edit it.
class YourNameCard extends ConsumerWidget {
  const YourNameCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(userNameProvider).name;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: const ValueKey('settings-your-name'),
        borderRadius: BorderRadius.circular(28),
        onTap: () => _edit(context, ref, name),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: const Color(0x8C141413),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: const Color(0x2EFAF9F5)),
          ),
          child: Row(children: [
            const Icon(Icons.person_rounded,
                color: Color(0xFFFAF9F5), size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Your name',
                      style: TextStyle(
                          fontFamily: 'Inter',
                          color: Color(0xFFFAF9F5),
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                  Text(
                    name == null
                        ? 'Not set yet — Btmus will ask on first use'
                        : 'Good evening, $name.',
                    style: const TextStyle(
                        fontFamily: 'Inter',
                        color: Color(0x9EFAF9F5),
                        fontSize: 12.5),
                  ),
                ],
              ),
            ),
            const Icon(Icons.edit_rounded, color: Color(0x9EFAF9F5), size: 18),
          ]),
        ),
      ),
    );
  }

  Future<void> _edit(
      BuildContext context, WidgetRef ref, String? current) async {
    final controller = TextEditingController(text: current ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("What's your name?"),
        content: TextField(
          key: const ValueKey('settings-name-field'),
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          maxLength: 40,
          decoration:
              const InputDecoration(hintText: 'Your name', counterText: ''),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: const Text('Save')),
        ],
      ),
    );
    if (saved != null && saved.trim().isNotEmpty) {
      await ref.read(userNameProvider.notifier).save(saved);
    }
  }
}
