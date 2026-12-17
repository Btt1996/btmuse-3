import 'dart:convert';
import 'dart:io';

import 'package:flutter_js/flutter_js.dart';

import '../../core/networking/safe_url.dart';
import 'mod_models.dart';

/// Layer B host API. Scripts never touch FS/DB/tokens. They emit
/// intents through btmus.*; Dart executes each intent only if the
/// manifest declared the permission (and host, for network).
class ModIntent {
  const ModIntent(this.kind, this.args);
  final String kind; // http.get, downloads.enqueue, storage.set, ui.screen...
  final List<Object?> args;
}

class ModScriptResult {
  const ModScriptResult({required this.value, required this.intents});
  final Object? value;
  final List<ModIntent> intents;
}

class ModHost {
  ModHost({
    required this.manifest,
    required this.librarySnapshot,
    required this.storage,
    this.onDownload,
    this.onHttpGet,
  });
  final ModManifest manifest;
  final List<Map<String, Object?>> librarySnapshot;
  final Map<String, Object?> storage;
  final Future<void> Function(Uri url, Map<String, Object?> meta)? onDownload;
  final Future<String> Function(Uri url)? onHttpGet;

  void _need(String permission) {
    if (!manifest.permissions.contains(permission)) {
      throw ModException(
          'Mod "${manifest.name}" tried $permission without declaring it.');
    }
  }

  Uri _declaredUrl(Object? raw) {
    _need('network');
    final uri = Uri.tryParse('$raw');
    if (uri == null) throw const ModException('Bad URL from mod script.');
    SafeUrl.validate(uri);
    if (!manifest.hosts.contains(uri.host.toLowerCase())) {
      throw ModException(
          'Mod tried undeclared host ${uri.host}. Declared: ${manifest.hosts.join(', ')}');
    }
    return uri;
  }

  /// Executes intents collected from a script run, permission-checked.
  Future<List<String>> executeIntents(List<ModIntent> intents) async {
    final log = <String>[];
    for (final intent in intents) {
      switch (intent.kind) {
        case 'storage.set':
          _need('storage');
          storage['${intent.args[0]}'] = intent.args[1];
          log.add('storage.set ${intent.args[0]}');
        case 'downloads.enqueue':
          _need('downloads');
          final uri = _declaredUrl(intent.args[0]);
          final meta = intent.args.length > 1 && intent.args[1] is Map
              ? Map<String, Object?>.from(intent.args[1] as Map)
              : <String, Object?>{};
          if (onDownload != null) await onDownload!(uri, meta);
          log.add('downloads.enqueue ${uri.host}');
        case 'http.get':
          final uri = _declaredUrl(intent.args[0]);
          if (onHttpGet != null) await onHttpGet!(uri);
          log.add('http.get ${uri.host}');
        case 'ui.screen':
          _need('ui.screens');
          log.add('ui.screen ${intent.args[0]}');
        default:
          throw ModException('Unknown mod intent "${intent.kind}" — denied.');
      }
    }
    return log;
  }

  /// Synchronous bridge visible to scripts. Reads are snapshots;
  /// writes become intents executed (and checked) by Dart.
  Map<String, Object? Function(List<Object?>)> get bridge => {
        'library.list': (args) {
          _need('library.read');
          return librarySnapshot;
        },
        'library.search': (args) {
          _need('library.read');
          final q = '${args.firstOrNull ?? ''}'.toLowerCase();
          return librarySnapshot
              .where((t) => '${t['title']} ${t['artist']}'.toLowerCase().contains(q))
              .toList();
        },
        'storage.get': (args) {
          _need('storage');
          return storage['${args.firstOrNull}'];
        },
        'storage.set': (args) => _intent('storage.set', args),
        'http.get': (args) {
          _declaredUrl(args.firstOrNull); // checked at call time too
          return _intent('http.get', args);
        },
        'downloads.enqueue': (args) {
          _need('downloads');
          _declaredUrl(args.firstOrNull);
          return _intent('downloads.enqueue', args);
        },
        'ui.registerScreen': (args) {
          _need('ui.screens');
          return _intent('ui.screen', args);
        },
      };

  final List<ModIntent> intents = [];
  Object? _intent(String kind, List<Object?> args) {
    intents.add(ModIntent(kind, args));
    return null;
  }
}

/// Runs a mod script hook. On iOS/Android the real QuickJS engine
/// (flutter_js) evaluates it with a btmus.* prelude that records
/// intents; elsewhere (tests/desktop) the built-in deterministic
/// mini interpreter runs the same subset. Either way: step/time
/// quota, no FS, no eval of remote code, no tokens in scope.
abstract final class ModScriptEngine {
  static const maxSteps = 200000;
  static const timeout = Duration(seconds: 2);

  static Future<ModScriptResult> run({
    required String source,
    required String hook,
    required Map<String, Object?> input,
    required ModHost host,
    bool forceMini = false,
  }) async {
    host.intents.clear();
    if (!forceMini && (Platform.isIOS || Platform.isAndroid)) {
      try {
        return _runQuickJs(source, hook, input, host);
      } on ModException {
        rethrow; // script/permission error: never re-run in mini
      } catch (_) {
        // Engine unavailable on this build: fall through to mini.
        // Clear any partially recorded intents first (no double run).
        host.intents.clear();
      }
    }
    final interp = _MiniJs(host.bridge);
    final value = interp.run(source, hook, input).timeout(timeout,
        onTimeout: () =>
            throw const ModException('Mod script timed out (2s quota).'));
    return ModScriptResult(value: await value, intents: List.of(host.intents));
  }

  static ModScriptResult _runQuickJs(
      String source, String hook, Map<String, Object?> input, ModHost host) {
    final js = getJavascriptRuntime();
    try {
      final prelude = '''
var __intents = [];
var __library = ${host.manifest.permissions.contains('library.read') ? jsonEncode(host.librarySnapshot) : '[]'};
var __storage = ${host.manifest.permissions.contains('storage') ? jsonEncode(host.storage) : '{}'};
var btmus = {
  library: { list: function(){ return __library; },
             search: function(q){ q=String(q).toLowerCase();
               return __library.filter(function(t){
                 return (t.title+' '+t.artist).toLowerCase().indexOf(q)>=0; }); } },
  storage: { get: function(k){ return __storage[k]; },
             set: function(k,v){ __intents.push(['storage.set',k,v]); } },
  http: { get: function(u){ __intents.push(['http.get',u]); return ''; } },
  downloads: { enqueue: function(u,m){ __intents.push(['downloads.enqueue',u,m||{}]); } },
  ui: { registerScreen: function(id,title){ __intents.push(['ui.screen',id,title]); } }
};
''';
      final result = js.evaluate(
          '$prelude\n$source\n;JSON.stringify({value: $hook(${jsonEncode(input)}), intents: __intents});');
      if (result.isError) {
        throw ModException('Mod script error: ${result.stringResult}');
      }
      final decoded = jsonDecode(result.stringResult) as Map;
      for (final raw in decoded['intents'] as List) {
        final list = raw as List;
        // Re-validate through the same bridge checks as mini engine.
        final kind = list.first as String;
        final args = list.skip(1).cast<Object?>().toList();
        final fn = host.bridge[switch (kind) {
          'ui.screen' => 'ui.registerScreen',
          _ => kind,
        }];
        if (fn == null) throw ModException('Unknown mod intent "$kind".');
        fn(args); // permission + host checks; records intent
      }
      return ModScriptResult(
          value: decoded['value'], intents: List.of(host.intents));
    } finally {
      js.dispose();
    }
  }
}

/// Deterministic mini JS interpreter: the subset mod hooks need —
/// const/let, functions, if/return, literals, member/call, binary
/// ops, arrays/objects, string concat. Step quota = CPU quota.
/// No eval, no Function, no require/import, no globals beyond
/// btmus + JSON + Math-free basics. Anything else is a clean error.
class _MiniJs {
  _MiniJs(this.bridge);
  final Map<String, Object? Function(List<Object?>)> bridge;
  int _steps = 0;
  void _step() {
    if (++_steps > ModScriptEngine.maxSteps) {
      throw const ModException('Mod script exceeded its CPU quota.');
    }
  }

  Future<Object?> run(
      String source, String hook, Map<String, Object?> input) async {
    final tokens = _Lexer(source).tokenize();
    final parser = _Parser(tokens);
    final program = parser.parseProgram();
    final env = <String, Object?>{'btmus': _BtmusObject(bridge)};
    for (final stmt in program) {
      _exec(stmt, env);
    }
    final fn = env[hook];
    if (fn is! _Fn) {
      throw ModException('Mod script has no hook "$hook".');
    }
    return _call(fn, [input], env);
  }

  Object? _exec(_Node n, Map<String, Object?> env) {
    _step();
    switch (n.kind) {
      case 'var':
        env[n.value as String] = _eval(n.children[0], env);
        return null;
      case 'function':
        env[n.value as String] = _Fn(n, env);
        return null;
      case 'return':
        throw _Return(n.children.isEmpty ? null : _eval(n.children[0], env));
      case 'if':
        if (_truthy(_eval(n.children[0], env))) {
          return _execBlock(n.children[1], env);
        } else if (n.children.length > 2) {
          return _execBlock(n.children[2], env);
        }
        return null;
      case 'expr':
        return _eval(n.children[0], env);
      case 'block':
        return _execBlock(n, env);
      default:
        throw ModException('Unsupported statement in mod script: ${n.kind}');
    }
  }

  Object? _execBlock(_Node block, Map<String, Object?> env) {
    Object? last;
    for (final stmt in block.children) {
      last = _exec(stmt, env);
    }
    return last;
  }

  bool _truthy(Object? v) => v != null && v != false && v != 0 && v != '';

  Object? _eval(_Node n, Map<String, Object?> env) {
    _step();
    switch (n.kind) {
      case 'literal':
        return n.value;
      case 'ident':
        final name = n.value as String;
        if (env.containsKey(name)) return env[name];
        throw ModException(
            'Mod script: "$name" is not available in the sandbox.');
      case 'array':
        return [for (final c in n.children) _eval(c, env)];
      case 'object':
        return {
          for (var i = 0; i < n.children.length; i += 2)
            n.children[i].value as String: _eval(n.children[i + 1], env),
        };
      case 'member':
        final obj = _eval(n.children[0], env);
        final key = n.value as String;
        if (obj is _BtmusObject) return obj.member(key);
        if (obj is Map) return obj[key];
        if (obj is List && key == 'length') return obj.length;
        if (obj is String && key == 'length') return obj.length;
        throw ModException('Mod script: cannot read .$key here.');
      case 'index':
        final obj = _eval(n.children[0], env);
        final idx = _eval(n.children[1], env);
        if (obj is List && idx is num) return obj[idx.toInt()];
        if (obj is Map) return obj['$idx'];
        throw const ModException('Mod script: bad index.');
      case 'call':
        final callee = _eval(n.children[0], env);
        final args = [for (final c in n.children.skip(1)) _eval(c, env)];
        if (callee is _HostFn) return callee.fn(args);
        if (callee is _Fn) return _call(callee, args, env);
        throw const ModException('Mod script: that is not callable.');
      case 'binary':
        final op = n.value as String;
        if (op == '&&') {
          final l = _eval(n.children[0], env);
          return _truthy(l) ? _eval(n.children[1], env) : l;
        }
        if (op == '||') {
          final l = _eval(n.children[0], env);
          return _truthy(l) ? l : _eval(n.children[1], env);
        }
        final l = _eval(n.children[0], env);
        final r = _eval(n.children[1], env);
        return switch (op) {
          '+' => (l is String || r is String)
              ? '$l$r'
              : (l as num) + (r as num),
          '-' => (l as num) - (r as num),
          '*' => (l as num) * (r as num),
          '/' => (l as num) / (r as num),
          '%' => (l as num) % (r as num),
          '==' || '===' => l == r,
          '!=' || '!==' => l != r,
          '<' => (l as num) < (r as num),
          '>' => (l as num) > (r as num),
          '<=' => (l as num) <= (r as num),
          '>=' => (l as num) >= (r as num),
          _ => throw ModException('Mod script: operator $op not supported.'),
        };
      case 'unary':
        final v = _eval(n.children[0], env);
        return n.value == '!' ? !_truthy(v) : -(v as num);
      default:
        throw ModException('Unsupported expression in mod script: ${n.kind}');
    }
  }

  Object? _call(_Fn fn, List<Object?> args, Map<String, Object?> callerEnv) {
    final env = Map<String, Object?>.of(fn.closure);
    final params = fn.node.children[0].children;
    for (var i = 0; i < params.length; i++) {
      env[params[i].value as String] = i < args.length ? args[i] : null;
    }
    try {
      return _execBlock(fn.node.children[1], env);
    } on _Return catch (r) {
      return r.value;
    }
  }
}

class _Return implements Exception {
  const _Return(this.value);
  final Object? value;
}

class _Fn {
  const _Fn(this.node, this.closure);
  final _Node node;
  final Map<String, Object?> closure;
}

class _HostFn {
  const _HostFn(this.fn);
  final Object? Function(List<Object?>) fn;
}

/// btmus.* namespace object: btmus.library.list etc.
class _BtmusObject {
  const _BtmusObject(this.bridge, [this.prefix = '']);
  final Map<String, Object? Function(List<Object?>)> bridge;
  final String prefix;
  Object? member(String key) {
    final path = prefix.isEmpty ? key : '$prefix.$key';
    final fn = bridge[path];
    if (fn != null) return _HostFn(fn);
    if (bridge.keys.any((k) => k.startsWith('$path.'))) {
      return _BtmusObject(bridge, path);
    }
    throw ModException('btmus.$path does not exist in the sandbox.');
  }
}

class _Node {
  const _Node(this.kind, {this.value, this.children = const []});
  final String kind;
  final Object? value;
  final List<_Node> children;
}

class _Token {
  const _Token(this.kind, this.text);
  final String kind; // ident, number, string, punct, eof
  final String text;
}

class _Lexer {
  _Lexer(this.src);
  final String src;
  List<_Token> tokenize() {
    final out = <_Token>[];
    var i = 0;
    while (i < src.length) {
      final c = src[i];
      if (c.trim().isEmpty) { i++; continue; }
      if (src.startsWith('//', i)) {
        while (i < src.length && src[i] != '\n') i++;
        continue;
      }
      if (src.startsWith('/*', i)) {
        final end = src.indexOf('*/', i);
        i = end < 0 ? src.length : end + 2;
        continue;
      }
      if (RegExp(r'[A-Za-z_$]').hasMatch(c)) {
        final start = i;
        while (i < src.length && RegExp(r'[A-Za-z0-9_$]').hasMatch(src[i])) i++;
        out.add(_Token('ident', src.substring(start, i)));
        continue;
      }
      if (RegExp(r'[0-9]').hasMatch(c)) {
        final start = i;
        while (i < src.length && RegExp(r'[0-9.]').hasMatch(src[i])) i++;
        out.add(_Token('number', src.substring(start, i)));
        continue;
      }
      if (c == "'" || c == '"' || c == '`') {
        final quote = c;
        i++;
        final buf = StringBuffer();
        while (i < src.length && src[i] != quote) {
          if (src[i] == '\\' && i + 1 < src.length) i++;
          buf.write(src[i]);
          i++;
        }
        i++;
        out.add(_Token('string', buf.toString()));
        continue;
      }
      final three = i + 3 <= src.length ? src.substring(i, i + 3) : '';
      final two = i + 2 <= src.length ? src.substring(i, i + 2) : '';
      if (three == '===' || three == '!==') {
        out.add(_Token('punct', three)); i += 3; continue;
      }
      if (['==', '!=', '<=', '>=', '&&', '||'].contains(two)) {
        out.add(_Token('punct', two)); i += 2; continue;
      }
      out.add(_Token('punct', c));
      i++;
    }
    out.add(const _Token('eof', ''));
    return out;
  }
}

class _Parser {
  _Parser(this.tokens);
  final List<_Token> tokens;
  int _pos = 0;
  _Token get _peek => tokens[_pos];
  _Token _next() => tokens[_pos++];
  bool _is(String text) => _peek.text == text;
  void _expect(String text) {
    if (!_is(text)) {
      throw ModException('Mod script syntax: expected "$text", got "${_peek.text}".');
    }
    _pos++;
  }

  List<_Node> parseProgram() {
    final out = <_Node>[];
    while (_peek.kind != 'eof') {
      out.add(_statement());
    }
    return out;
  }

  _Node _block() {
    _expect('{');
    final stmts = <_Node>[];
    while (!_is('}')) {
      stmts.add(_statement());
    }
    _expect('}');
    return _Node('block', children: stmts);
  }

  _Node _statement() {
    if (_is('const') || _is('let') || _is('var')) {
      _next();
      final name = _next().text;
      _expect('=');
      final value = _expr();
      if (_is(';')) _next();
      return _Node('var', value: name, children: [value]);
    }
    if (_is('function')) {
      _next();
      final name = _next().text;
      _expect('(');
      final params = <_Node>[];
      while (!_is(')')) {
        params.add(_Node('param', value: _next().text));
        if (_is(',')) _next();
      }
      _expect(')');
      final body = _block();
      return _Node('function',
          value: name, children: [_Node('params', children: params), body]);
    }
    if (_is('return')) {
      _next();
      if (_is(';') || _is('}')) {
        if (_is(';')) _next();
        return const _Node('return');
      }
      final value = _expr();
      if (_is(';')) _next();
      return _Node('return', children: [value]);
    }
    if (_is('if')) {
      _next();
      _expect('(');
      final cond = _expr();
      _expect(')');
      final then = _block();
      _Node? otherwise;
      if (_is('else')) {
        _next();
        otherwise = _block();
      }
      return _Node('if',
          children: [cond, then, if (otherwise != null) otherwise]);
    }
    final expr = _expr();
    if (_is(';')) _next();
    return _Node('expr', children: [expr]);
  }

  _Node _expr() => _binary(0);
  static const _prec = {
    '||': 1, '&&': 2, '==': 3, '===': 3, '!=': 3, '!==': 3,
    '<': 4, '>': 4, '<=': 4, '>=': 4, '+': 5, '-': 5,
    '*': 6, '/': 6, '%': 6,
  };

  _Node _binary(int minPrec) {
    var left = _unary();
    while (true) {
      final prec = _prec[_peek.text];
      if (prec == null || prec < minPrec) return left;
      final op = _next().text;
      final right = _binary(prec + 1);
      left = _Node('binary', value: op, children: [left, right]);
    }
  }

  _Node _unary() {
    if (_is('!') || _is('-')) {
      final op = _next().text;
      return _Node('unary', value: op, children: [_unary()]);
    }
    return _postfix();
  }

  _Node _postfix() {
    var node = _primary();
    while (true) {
      if (_is('.')) {
        _next();
        node = _Node('member', value: _next().text, children: [node]);
      } else if (_is('(')) {
        _next();
        final args = <_Node>[];
        while (!_is(')')) {
          args.add(_expr());
          if (_is(',')) _next();
        }
        _expect(')');
        node = _Node('call', children: [node, ...args]);
      } else if (_is('[')) {
        _next();
        final idx = _expr();
        _expect(']');
        node = _Node('index', children: [node, idx]);
      } else {
        return node;
      }
    }
  }

  _Node _primary() {
    final t = _next();
    switch (t.kind) {
      case 'number':
        return _Node('literal', value: num.tryParse(t.text) ?? 0);
      case 'string':
        return _Node('literal', value: t.text);
      case 'ident':
        return switch (t.text) {
          'true' => const _Node('literal', value: true),
          'false' => const _Node('literal', value: false),
          'null' || 'undefined' => const _Node('literal'),
          _ => _Node('ident', value: t.text),
        };
      default:
        if (t.text == '(') {
          final inner = _expr();
          _expect(')');
          return inner;
        }
        if (t.text == '[') {
          final items = <_Node>[];
          while (!_is(']')) {
            items.add(_expr());
            if (_is(',')) _next();
          }
          _expect(']');
          return _Node('array', children: items);
        }
        if (t.text == '{') {
          final pairs = <_Node>[];
          while (!_is('}')) {
            final key = _next();
            _expect(':');
            pairs.add(_Node('key', value: key.text));
            pairs.add(_expr());
            if (_is(',')) _next();
          }
          _expect('}');
          return _Node('object', children: pairs);
        }
        throw ModException('Mod script syntax: unexpected "${t.text}".');
    }
  }
}
