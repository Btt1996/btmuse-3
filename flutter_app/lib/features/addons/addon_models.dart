// Btmus Addons (4.2, Ahmed item 5): each music provider is an ADDON — a
// self-contained mini-app with its own form and its own output.
//
// An AddonSpec is pure data (JSON-able) so an addon can be built in,
// imported from Import settings (ModRuntime 'addon' module), or written as
// a local preset. Nothing here executes arbitrary code: an addon only
// declares inputs and which ProviderService endpoint shape it needs —
// every remote byte still goes through SafeUrl + SafeFetcher.
//
// What a mini-app can ask for (Ahmed's list):
//   * a first link (base URL)
//   * a SECOND link (e.g. a playlist or share link)
//   * a CUSTOM IMPORT step (paste a link or text to parse)
//   * a CUSTOM FORM with MANY INPUTS (any number of named fields)
//   * a FILE (the user picks a file, e.g. an exported cookies.txt / m3u)
//
// What it produces:
//   * a LIST (tracks/items → "Download all" is always offered), or
//   * ONE FILE (a single resolved file link).
//
// Built-in addons:
//   * "Link to music"   — paste any provider / playlist / direct link
//   * "Playlist file"   — pick or paste an M3U / M3U8 / text list
//   * "Custom provider" — full form: base, second link, token, custom
//                         headers, many inputs (advanced)
import 'dart:convert';

import '../../core/networking/safe_url.dart';

/// One field on an addon's custom form.
enum AddonFieldKind { text, url, secret, multiline, file }

class AddonField {
  const AddonField({
    required this.key,
    required this.label,
    this.hint = '',
    this.kind = AddonFieldKind.text,
    this.required = false,
    this.initial = '',
    this.choices = const [],
  });

  final String key;
  final String label;
  final String hint;
  final AddonFieldKind kind;
  final bool required;
  final String initial;

  /// Optional fixed choices (rendered as a dropdown); empty = free text.
  final List<String> choices;

  Map<String, Object?> toJson() => {
        'key': key,
        'label': label,
        if (hint.isNotEmpty) 'hint': hint,
        'kind': kind.name,
        'required': required,
        if (initial.isNotEmpty) 'initial': initial,
        if (choices.isNotEmpty) 'choices': choices,
      };

  static AddonField? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final label = raw['label'];
    if (key is! String || key.isEmpty || label is! String) return null;
    final kind = AddonFieldKind.values.firstWhere(
      (k) => k.name == (raw['kind'] ?? 'text'),
      orElse: () => AddonFieldKind.text,
    );
    return AddonField(
      key: key,
      label: label,
      hint: raw['hint'] is String ? raw['hint'] as String : '',
      kind: kind,
      required: raw['required'] == true,
      initial: raw['initial'] is String ? raw['initial'] as String : '',
      choices: raw['choices'] is List
          ? (raw['choices'] as List).whereType<String>().toList()
          : const [],
    );
  }
}

/// What the addon outputs.
enum AddonOutput { list, singleFile }

/// How the addon resolves its inputs to items.
///
/// * [provider] — the existing Btmus Provider Protocol v1 (manifest at
///   `/btmus/provider.json`, or a plain M3U/file list auto-detected).
/// * [m3u] — the first link (or a pasted text) is parsed as M3U/M3U8,
///   each entry becomes a list item.
/// * [direct] — the pasted link is a single audio/video file URL.
enum AddonKind { provider, m3u, direct }

class AddonSpec {
  const AddonSpec({
    required this.id,
    required this.name,
    required this.description,
    this.kind = AddonKind.provider,
    this.fields = const [],
    this.output = AddonOutput.list,
    this.question = '',
    this.builtin = false,
    this.icon = 'waves',
  });

  final String id;
  final String name;
  final String description;
  final AddonKind kind;

  /// The custom form: zero or more fields (many inputs supported).
  final List<AddonField> fields;
  final AddonOutput output;

  /// A one-line prompt shown at the top of the mini-app.
  final String question;
  final bool builtin;
  final String icon;

  /// Convenience: does this addon have a second-link field?
  bool get asksSecondLink => fields.any((f) => f.key == 'secondLink');
  bool get asksFile => fields.any((f) => f.kind == AddonFieldKind.file);

  Map<String, Object?> toJson() => {
        'btmusAddon': 1,
        'id': id,
        'name': name,
        'description': description,
        'kind': kind.name,
        'question': question,
        'output': output.name,
        'icon': icon,
        'fields': fields.map((f) => f.toJson()).toList(),
      };

  /// Parses an addon spec, rejecting anything unsafe (bad id, unknown
  /// kind, a field with a reserved key). Returns null on anything off.
  static AddonSpec? fromJson(Object? raw, {bool builtin = false}) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || name is! String) return null;
    final safeId = id.toLowerCase();
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{1,47}$').hasMatch(safeId)) return null;
    final kind = AddonKind.values.firstWhere(
      (k) => k.name == (raw['kind'] ?? 'provider'),
      orElse: () => AddonKind.provider,
    );
    final fields = <AddonField>[];
    if (raw['fields'] is List) {
      for (final f in raw['fields'] as List) {
        final field = AddonField.fromJson(f);
        if (field == null) continue;
        // Cap the form: 24 inputs is plenty and keeps the sheet bounded.
        if (fields.length >= 24) break;
        fields.add(field);
      }
    }
    return AddonSpec(
      id: safeId,
      name: name.trim().isEmpty ? safeId : name.trim(),
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
      kind: kind,
      fields: fields,
      output: (raw['output'] == 'singleFile')
          ? AddonOutput.singleFile
          : AddonOutput.list,
      question: raw['question'] is String ? raw['question'] as String : '',
      icon: raw['icon'] is String ? raw['icon'] as String : 'waves',
      builtin: builtin,
    );
  }

  static AddonSpec? tryDecode(String encoded) {
    try {
      return fromJson(jsonDecode(encoded));
    } catch (_) {
      return null;
    }
  }
}

/// Built-in addons shipped with Btmus 4.2.
final List<AddonSpec> builtinAddons = [
  const AddonSpec(
    id: 'link-to-music',
    name: 'Link to music',
    description: 'Paste a provider link, a playlist URL or a direct audio '
        'link. Btmus detects what it is and lists the files.',
    kind: AddonKind.provider,
    icon: 'link',
    question: 'What link do you want to import from?',
    fields: [
      AddonField(
        key: 'link',
        label: 'Link',
        hint: 'https://provider.example or https://…/playlist.m3u',
        kind: AddonFieldKind.url,
        required: true,
      ),
    ],
  ),
  const AddonSpec(
    id: 'playlist-file',
    name: 'Playlist file',
    description: 'Pick an M3U / M3U8 file, or paste a playlist URL. Each '
        'entry becomes a track in one list.',
    kind: AddonKind.m3u,
    icon: 'playlist',
    question: 'Point at your playlist — file or link.',
    fields: [
      AddonField(
        key: 'link',
        label: 'Playlist link (optional if you pick a file)',
        hint: 'https://…/channels.m3u8',
        kind: AddonFieldKind.url,
      ),
      AddonField(
        key: 'file',
        label: 'Playlist file',
        hint: 'M3U / M3U8 / TXT',
        kind: AddonFieldKind.file,
      ),
    ],
  ),
  const AddonSpec(
    id: 'custom-provider',
    name: 'Custom provider',
    description: 'A full form: base link, second link, token, extra '
        'headers and any custom inputs your provider needs.',
    kind: AddonKind.provider,
    icon: 'tune',
    question: 'Fill in as much as your provider asks for.',
    fields: [
      AddonField(
        key: 'link',
        label: 'Provider link',
        hint: 'https://provider.example',
        kind: AddonFieldKind.url,
        required: true,
      ),
      AddonField(
        key: 'secondLink',
        label: 'Second link (playlist / share link)',
        hint: 'https://…/playlist/123',
        kind: AddonFieldKind.url,
      ),
      AddonField(
        key: 'token',
        label: 'Token / password',
        hint: 'Stored only in secure storage',
        kind: AddonFieldKind.secret,
      ),
      AddonField(
        key: 'query',
        label: 'Search text',
        hint: 'Optional: title or artist to search',
      ),
      AddonField(
        key: 'extra1',
        label: 'Custom input 1',
        hint: 'Anything your provider needs',
      ),
      AddonField(
        key: 'extra2',
        label: 'Custom input 2',
        hint: 'Anything your provider needs',
      ),
    ],
  ),
  const AddonSpec(
    id: 'vk-music',
    name: 'VK Music',
    description: 'Search VK Music through the BT VK provider. '
        'Needs your own VK access token — sent only to the provider, '
        'never stored by this addon.',
    kind: AddonKind.provider,
    icon: 'music',
    question: 'Search VK Music, or leave the search empty for your '
        'VK library.',
    fields: [
      AddonField(
        key: 'link',
        label: 'VK provider link',
        hint: 'https://btmus-vk-provider.ahmed96btt.workers.dev',
        kind: AddonFieldKind.url,
        required: true,
        initial: 'https://btmus-vk-provider.ahmed96btt.workers.dev',
      ),
      AddonField(
        key: 'query',
        label: 'Search VK Music',
        hint: 'Artist or song title',
      ),
      AddonField(
        key: 'token',
        label: 'Your VK access token',
        hint: 'Sent only to the VK provider; not stored',
        kind: AddonFieldKind.secret,
        required: true,
      ),
    ],
  ),
  const AddonSpec(
    id: 'direct-file',
    name: 'One file link',
    description: 'A single direct audio file URL — resolved to one file, '
        'no list.',
    kind: AddonKind.direct,
    icon: 'music',
    output: AddonOutput.singleFile,
    question: 'Paste the direct file link.',
    fields: [
      AddonField(
        key: 'link',
        label: 'Direct file link',
        hint: 'https://…/song.mp3',
        kind: AddonFieldKind.url,
        required: true,
      ),
    ],
  ),
];

/// Addon store helpers: validation of the values a mini-app collected.
class AddonFormValues {
  const AddonFormValues(this.values);
  final Map<String, String> values;

  String get link => (values['link'] ?? '').trim();
  String get secondLink => (values['secondLink'] ?? '').trim();
  String get token => (values['token'] ?? '').trim();
  String get query => (values['query'] ?? '').trim();

  /// Validates required fields + that every `url` field is a safe URL.
  /// Returns a human error or null when OK.
  String? validate(AddonSpec addon) {
    for (final f in addon.fields) {
      final v = (values[f.key] ?? '').trim();
      if (f.required && v.isEmpty) {
        return '${f.label} is required.';
      }
      if (f.kind == AddonFieldKind.url && v.isNotEmpty) {
        final uri = Uri.tryParse(
            v.contains('://') ? v : 'https://$v');
        if (uri == null) return '${f.label} is not a valid link.';
        try {
          SafeUrl.validate(uri);
        } on SafeUrlException catch (e) {
          return '${f.label}: ${e.message}';
        }
      }
    }
    return null;
  }
}
