import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Thrown for every URL-safety and safe-fetch failure: bad scheme,
/// blocked host/IP, DNS resolving to a blocked address, too many
/// redirects, non-200 status, size cap exceeded, timeout, cancel.
/// Messages are user-presentable and never contain a full URL (signed
/// query strings must not leak into UI or logs) — host only.
class SafeUrlException implements Exception {
  const SafeUrlException(this.message);

  final String message;

  @override
  String toString() => 'SafeUrlException: $message';
}

/// SSRF guard for user-supplied playlist / media URLs.
///
/// Policy (LAN blocked by default — there is no opt-in):
/// * http/https only, host required, no userinfo;
/// * `localhost`, `*.localhost`, `*.local`, `*.internal`,
///   `*.home.arpa` and single-label names (e.g. `nas`, `router`)
///   are rejected — none of those can be a public host;
/// * IP literals in loopback / private / link-local / CGNAT
///   (100.64.0.0/10) / benchmarking (198.18.0.0/15) / documentation /
///   multicast / reserved / unspecified ranges are rejected, for
///   IPv4 and IPv6, including IPv4-mapped (`::ffff:127.0.0.1`),
///   IPv4-compatible, NAT64 and 6to4 forms embedding a blocked
///   IPv4 address, and inet_aton spellings (`127.1`, `2130706433`,
///   `0x7f000001`, `0177.0.0.1`);
/// * [resolveAndValidate] additionally resolves the hostname and
///   rejects if ANY answer is blocked (a name that answers both a
///   public and a private address is treated as hostile).
///
/// Residual risk — DNS rebinding: validation resolves the name, then
/// [HttpClient] resolves it again when connecting (check-then-connect).
/// A hostile authoritative server with a zero TTL could answer public
/// for the check and private for the connect. dart:io offers no
/// supported way to pin the validated address while keeping TLS SNI /
/// certificate verification against the hostname, so this window is
/// documented rather than closed. It still stops every static
/// private/loopback target and every redirect into the LAN.
abstract final class SafeUrl {
  /// Validates [url] structurally and against literal-IP / name rules.
  /// Does NOT resolve DNS — use [resolveAndValidate] (or [SafeFetcher],
  /// which does it per hop) before connecting. Returns the URL with
  /// any fragment removed and a trailing host dot stripped.
  static Uri validate(Uri url) {
    final scheme = url.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw SafeUrlException(
        'Only http and https links are allowed (got '
        '${scheme.isEmpty ? 'no scheme' : scheme}).',
      );
    }
    if (url.userInfo.isNotEmpty) {
      throw const SafeUrlException(
        'Links with embedded credentials are not allowed.',
      );
    }
    final host = url.host;
    if (host.isEmpty) {
      throw const SafeUrlException('That link has no host.');
    }
    if (host.contains('%')) {
      throw SafeUrlException('That link has an invalid host: $host');
    }
    if (url.hasPort && (url.port < 1 || url.port > 65535)) {
      throw SafeUrlException('That link has an invalid port: ${url.port}');
    }
    if (isBlockedHost(host)) {
      throw SafeUrlException(
        'That link points to a private or local address ($host), '
        'which Btmus will not open.',
      );
    }
    var result = url.removeFragment();
    if (host.endsWith('.') && !host.contains(':')) {
      result = result.replace(host: host.substring(0, host.length - 1));
    }
    return result;
  }

  /// Parses [raw] (trimmed) and [validate]s it. Schemeless input such
  /// as `example.com/list.m3u` is rejected, not silently upgraded.
  static Uri parseAndValidate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const SafeUrlException('Paste a playlist link first.');
    }
    if (RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(trimmed)) {
      throw const SafeUrlException('That link contains spaces or '
          'control characters.');
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) {
      throw const SafeUrlException('That is not a valid link.');
    }
    return validate(parsed);
  }

  /// True if [host] (a hostname or IP literal, brackets optional)
  /// names a local/private target under the policy above.
  static bool isBlockedHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) {
      h = h.substring(1, h.length - 1);
    }
    if (h.endsWith('.')) h = h.substring(0, h.length - 1);
    if (h.isEmpty) return true;
    if (h == 'localhost' ||
        h.endsWith('.localhost') ||
        h.endsWith('.local') ||
        h.endsWith('.internal') ||
        h.endsWith('.home.arpa')) {
      return true;
    }
    final ip = InternetAddress.tryParse(h);
    if (ip != null) return isBlockedIp(ip);
    // inet_aton spellings InternetAddress does not parse but the
    // system resolver might: 127.1, 2130706433, 0x7f000001, octal…
    if (_looksNumericHost(h)) {
      final decoded = _decodeInetAton(h);
      // Undecodable numeric host: malformed, treat as blocked.
      if (decoded == null) return true;
      return _isBlockedIpv4(decoded);
    }
    // Single-label names only exist on a LAN / search domain.
    if (!h.contains('.') && !h.contains(':')) return true;
    return false;
  }

  /// True if [address] is not a globally routable unicast address:
  /// loopback, private, link-local, CGNAT, benchmarking,
  /// documentation, multicast, reserved or unspecified — IPv4 or
  /// IPv6, including forms embedding an IPv4 address.
  static bool isBlockedIp(InternetAddress address) {
    final raw = address.rawAddress;
    if (raw.length == 4) return _isBlockedIpv4(raw);
    if (raw.length == 16) return _isBlockedIpv6(raw);
    return true;
  }

  /// [validate] + DNS: resolves the host and rejects if ANY answer
  /// is blocked. IP literals need no lookup (already checked).
  /// See the class doc for the DNS-rebinding residual risk.
  static Future<void> resolveAndValidate(Uri url) async {
    final safe = validate(url);
    if (InternetAddress.tryParse(safe.host) != null) return;
    final List<InternetAddress> answers;
    try {
      answers = await InternetAddress.lookup(safe.host)
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw SafeUrlException('Looking up ${safe.host} timed out.');
    } on SocketException {
      throw SafeUrlException('Could not look up ${safe.host}.');
    }
    if (answers.isEmpty) {
      throw SafeUrlException('Could not look up ${safe.host}.');
    }
    for (final answer in answers) {
      if (isBlockedIp(answer)) {
        throw SafeUrlException(
          '${safe.host} resolves to a private or local address, '
          'which Btmus will not open.',
        );
      }
    }
  }

  static bool _isBlockedIpv4(List<int> b) {
    final a = b[0], c = b[1], d = b[2];
    if (a == 0) return true; // 0.0.0.0/8 "this host" / unspecified
    if (a == 10) return true; // private
    if (a == 100 && c >= 64 && c <= 127) return true; // 100.64/10 CGNAT
    if (a == 127) return true; // loopback
    if (a == 169 && c == 254) return true; // link-local
    if (a == 172 && c >= 16 && c <= 31) return true; // private
    if (a == 192 && c == 0 && d == 0) return true; // 192.0.0.0/24
    if (a == 192 && c == 0 && d == 2) return true; // TEST-NET-1
    if (a == 192 && c == 88 && d == 99) return true; // 6to4 relay, deprecated
    if (a == 192 && c == 168) return true; // private
    if (a == 198 && (c == 18 || c == 19)) return true; // 198.18/15 benchmark
    if (a == 198 && c == 51 && d == 100) return true; // TEST-NET-2
    if (a == 203 && c == 0 && d == 113) return true; // TEST-NET-3
    if (a >= 224) return true; // multicast 224/4 + reserved 240/4 + broadcast
    return false;
  }

  static bool _isBlockedIpv6(List<int> b) {
    bool allZero(int from, int to) {
      for (var i = from; i < to; i++) {
        if (b[i] != 0) return false;
      }
      return true;
    }

    // IPv4-mapped ::ffff:a.b.c.d and IPv4-compatible ::a.b.c.d
    // (the latter also covers :: and ::1 via the embedded check).
    if (allZero(0, 10) && b[10] == 0xff && b[11] == 0xff) {
      return _isBlockedIpv4(b.sublist(12));
    }
    if (allZero(0, 12)) return _isBlockedIpv4(b.sublist(12));
    // NAT64 well-known 64:ff9b::/96 and local-use 64:ff9b:1::/48
    // embed the IPv4 target in the last 32 bits.
    if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b) {
      if (allZero(4, 12)) return _isBlockedIpv4(b.sublist(12));
      if (b[4] == 0 && b[5] == 1) return true; // local-use NAT64
    }
    // Only 2000::/3 is global unicast. Everything else is loopback,
    // ULA, link-local, site-local, multicast, discard-only, reserved…
    if (b[0] & 0xe0 != 0x20) return true;
    final second = (b[2] << 8) | b[3];
    if (b[0] == 0x20 && b[1] == 0x01) {
      if (second == 0x0000) return true; // Teredo 2001::/32
      if (second == 0x0002) return true; // benchmarking 2001:2::/48
      if (second == 0x0003) return true; // AMT 2001:3::/32
      if (second >= 0x0010 && second <= 0x002f) return true; // ORCHID(/v2)
      if (second == 0x0db8) return true; // documentation 2001:db8::/32
    }
    // Documentation 3fff::/20.
    if (b[0] == 0x3f && b[1] == 0xff && b[2] & 0xf0 == 0) return true;
    // 6to4 2002::/16 embeds an IPv4 address in bits 16–48.
    if (b[0] == 0x20 && b[1] == 0x02) {
      return _isBlockedIpv4(b.sublist(2, 6));
    }
    return false;
  }

  static bool _looksNumericHost(String h) {
    final part = RegExp(r'^(0[xX][0-9a-fA-F]+|[0-9]+)$');
    return h.split('.').every(part.hasMatch);
  }

  /// Decodes inet_aton forms (1–4 parts, hex/octal/decimal, last part
  /// filling the remaining bytes). Null when malformed/out of range.
  static List<int>? _decodeInetAton(String h) {
    final parts = h.split('.');
    if (parts.isEmpty || parts.length > 4) return null;
    final values = <int>[];
    for (final part in parts) {
      int? value;
      if (part.startsWith('0x') || part.startsWith('0X')) {
        value = int.tryParse(part.substring(2), radix: 16);
      } else if (part.length > 1 && part.startsWith('0')) {
        value = int.tryParse(part, radix: 8);
      } else {
        value = int.tryParse(part);
      }
      if (value == null || value < 0) return null;
      values.add(value);
    }
    for (var i = 0; i < values.length - 1; i++) {
      if (values[i] > 255) return null;
    }
    final tailBytes = 5 - values.length;
    final last = values.last;
    if (last >= (1 << (8 * tailBytes))) return null;
    final bytes = <int>[...values.take(values.length - 1)];
    for (var i = tailBytes - 1; i >= 0; i--) {
      bytes.add((last >> (8 * i)) & 0xff);
    }
    return bytes;
  }
}

/// Result of [SafeFetcher.fetch].
class SafeFetchResult {
  const SafeFetchResult({
    required this.bytes,
    required this.finalUrl,
    this.contentType,
  });

  final List<int> bytes;

  /// URL after redirects — resolve relative playlist entries vs this.
  final Uri finalUrl;

  /// Response MIME type without parameters, e.g.
  /// `application/vnd.apple.mpegurl`; null if the server sent none.
  final String? contentType;
}

/// Cooperative cancellation for [SafeFetcher.downloadToFile] / fetch.
class SafeCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List.of(_listeners)) {
      listener();
    }
    _listeners.clear();
  }

  void _addListener(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void _removeListener(void Function() listener) => _listeners.remove(listener);
}

/// HTTP fetcher that cannot be redirected into the LAN.
///
/// Every hop (initial URL and each redirect, max 5) is passed to the
/// DNS validator — by default [SafeUrl.resolveAndValidate], i.e. full
/// [SafeUrl.validate] plus a DNS check rejecting any blocked answer.
/// Redirects are followed manually so no hop skips validation.
/// The size cap is enforced while streaming (the transfer aborts the
/// moment it is exceeded, whatever Content-Length claimed).
///
/// Injecting [dnsValidator] replaces ALL host/IP/DNS validation
/// (scheme/userinfo/host/port structure is still enforced). That
/// exists so tests can use a local `HttpServer` on 127.0.0.1 —
/// production code must never inject a weaker validator.
///
/// DNS-rebinding residual: see [SafeUrl] class doc.
class SafeFetcher {
  SafeFetcher({
    HttpClient Function()? clientFactory,
    Future<void> Function(Uri)? dnsValidator,
  })  : _clientFactory = clientFactory ?? HttpClient.new,
        _dnsValidator = dnsValidator ?? SafeUrl.resolveAndValidate;

  final HttpClient Function() _clientFactory;
  final Future<void> Function(Uri) _dnsValidator;

  static const int maxRedirects = 5;

  /// GETs [url] into memory. [maxBytes] caps the body (default 2 MiB,
  /// playlist-sized); [timeout] bounds the whole operation including
  /// redirects (default 30 s).
  Future<SafeFetchResult> fetch(
    Uri url, {
    int maxBytes = 2 * 1024 * 1024,
    Duration timeout = const Duration(seconds: 30),
    SafeCancelToken? cancelToken,
    Map<String, String> headers = const {},
    Map<String, String> authHeaders = const {},
    Set<String> authHosts = const {},
    String method = 'GET',
    List<int>? body,
  }) async {
    final builder = BytesBuilder(copy: false);
    final outcome = await _run(
      url,
      maxBytes: maxBytes,
      timeout: timeout,
      overallTimeout: true,
      cancelToken: cancelToken,
      headers: headers,
      authHeaders: authHeaders,
      authHosts: authHosts,
      method: method,
      body: body,
      onChunk: (chunk) async => builder.add(chunk),
    );
    return SafeFetchResult(
      bytes: builder.takeBytes(),
      finalUrl: outcome.finalUrl,
      contentType: outcome.contentType,
    );
  }

  /// Streams [url] to [out], returning the byte count. Writes to a
  /// `.part` sibling first and renames on success, so on cancel/error
  /// the partial file is deleted by this method and a pre-existing
  /// [out] is left untouched. [timeout] is a stall timeout (no bytes
  /// for that long aborts), not a total-download deadline.
  /// [onProgress] receives (received, totalOrNull) per chunk.
  Future<int> downloadToFile(
    Uri url,
    File out, {
    int maxBytes = 512 * 1024 * 1024,
    Duration timeout = const Duration(seconds: 30),
    void Function(int received, int? total)? onProgress,
    SafeCancelToken? cancelToken,
    Map<String, String> headers = const {},
    Map<String, String> authHeaders = const {},
    Set<String> authHosts = const {},
  }) async {
    final parent = out.parent;
    if (!await parent.exists()) await parent.create(recursive: true);
    final part = File(
      '${out.path}.part-${DateTime.now().microsecondsSinceEpoch}',
    );
    final sink = part.openWrite();
    var sinceFlush = 0;
    try {
      final outcome = await _run(
        url,
        maxBytes: maxBytes,
        timeout: timeout,
        overallTimeout: false,
        cancelToken: cancelToken,
        headers: headers,
        authHeaders: authHeaders,
        authHosts: authHosts,
        onProgress: onProgress,
        onChunk: (chunk) async {
          sink.add(chunk);
          sinceFlush += chunk.length;
          if (sinceFlush >= 512 * 1024) {
            sinceFlush = 0;
            await sink.flush();
          }
        },
      );
      await sink.flush();
      await sink.close();
      if (Platform.isWindows && await out.exists()) await out.delete();
      await part.rename(out.path);
      return outcome.total;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {
        // Already closed / broken pipe on the partial file.
      }
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {
        // Best effort: a leftover .part is inert.
      }
      rethrow;
    }
  }

  Future<_Outcome> _run(
    Uri url, {
    required int maxBytes,
    required Duration timeout,
    required bool overallTimeout,
    required Future<void> Function(List<int> chunk) onChunk,
    void Function(int received, int? total)? onProgress,
    SafeCancelToken? cancelToken,
    Map<String, String> headers = const {},
    Map<String, String> authHeaders = const {},
    Set<String> authHosts = const {},
    String method = 'GET',
    List<int>? body,
  }) async {
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'must be positive');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'must be positive');
    }
    final deadline = DateTime.now().add(timeout);
    Duration stageBudget() {
      if (!overallTimeout) return timeout;
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw const SafeUrlException('The request timed out.');
      }
      return left;
    }

    final client = _clientFactory();
    HttpClientRequest? activeRequest;
    void Function()? interruptStream;
    final cancelSignal = Completer<void>();
    void onCancel() {
      if (!cancelSignal.isCompleted) cancelSignal.complete();
      activeRequest?.abort();
      interruptStream?.call();
    }

    cancelToken?._addListener(onCancel);
    try {
      if (cancelToken?.isCancelled ?? false) {
        throw const SafeUrlException('Cancelled.');
      }
      var current = _structuralCheck(url);
      for (var hop = 0;; hop++) {
        await _guard(
          _dnsValidator(current),
          stageBudget(),
          cancelSignal,
          onTimeout: () => activeRequest?.abort(),
        );
        if (cancelToken?.isCancelled ?? false) {
          throw const SafeUrlException('Cancelled.');
        }
        final request = await _guard(
          client.openUrl(hop == 0 ? method : 'GET', current),
          stageBudget(),
          cancelSignal,
          onTimeout: () => client.close(force: true),
        );
        activeRequest = request;
        request.followRedirects = false;
        request.persistentConnection = false;
        request.headers.set(HttpHeaders.userAgentHeader, 'Btmus/4.0');
        request.headers.set(HttpHeaders.acceptHeader, '*/*');
        // Identity encoding keeps Content-Length / progress / the size
        // cap measuring the same bytes that arrive.
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        headers.forEach(request.headers.set);
        // Credentials travel ONLY to declared hosts: a redirect to
        // any other host drops auth headers for that hop.
        // Never send credentials over plain http when the original
        // request was https (downgrade redirect), even to same host.
        final downgrade =
            url.scheme == 'https' && current.scheme != 'https';
        if (!downgrade &&
            authHosts.contains(current.host.toLowerCase())) {
          authHeaders.forEach(request.headers.set);
        }
        if (hop == 0 && body != null) {
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await _guard(
          request.close(),
          stageBudget(),
          cancelSignal,
          onTimeout: request.abort,
        );

        final status = response.statusCode;
        if (_isRedirect(status)) {
          final location = response.headers.value(
            HttpHeaders.locationHeader,
          );
          await _discard(response);
          activeRequest = null;
          if (location == null || location.trim().isEmpty) {
            throw SafeUrlException(
              '${current.host} answered HTTP $status without a '
              'redirect target.',
            );
          }
          if (hop >= maxRedirects) {
            throw const SafeUrlException(
              'Too many redirects (more than $maxRedirects).',
            );
          }
          current = _structuralCheck(current.resolve(location.trim()));
          continue;
        }
        if (status != HttpStatus.ok) {
          // Item 40: keep the server's real error text (bounded)
          // instead of discarding the body — "HTTP 502" alone tells
          // the user nothing. Snippet is capped and sanitised in
          // _errorSnippet; the UI shows it beside Retry.
          final snippet = await _errorSnippet(response);
          throw SafeUrlException(
            '${current.host} answered HTTP $status.'
            '${snippet.isEmpty ? '' : ' Server said: $snippet'}',
          );
        }
        final declared = response.contentLength;
        if (declared > maxBytes) {
          await _discard(response);
          throw SafeUrlException(
            'That file is larger than the '
            '${(maxBytes / (1024 * 1024)).toStringAsFixed(1)} MB limit.',
          );
        }
        final total = declared >= 0 ? declared : null;
        var received = 0;
        await _streamBody(
          response,
          budget: stageBudget,
          cancelToken: cancelToken,
          registerInterrupt: (fn) => interruptStream = fn,
          onChunk: (chunk) async {
            received += chunk.length;
            if (received > maxBytes) {
              throw SafeUrlException(
                'That file is larger than the '
                '${(maxBytes / (1024 * 1024)).toStringAsFixed(1)} MB '
                'limit.',
              );
            }
            await onChunk(chunk);
            onProgress?.call(received, total);
          },
        );
        return _Outcome(
          finalUrl: current,
          contentType: response.headers.contentType?.mimeType,
          total: received,
        );
      }
    } on SafeUrlException {
      rethrow;
    } on TimeoutException {
      throw const SafeUrlException('The request timed out.');
    } on SocketException catch (e) {
      throw SafeUrlException('Network error: ${e.message}');
    } on HttpException catch (e) {
      throw SafeUrlException('Network error: ${e.message}');
    } finally {
      cancelToken?._removeListener(onCancel);
      client.close(force: true);
    }
  }

  /// Scheme/userinfo/host/port rules, enforced even when a test
  /// validator is injected. Host/IP/DNS policy is the validator's job
  /// (default: [SafeUrl.resolveAndValidate]).
  Uri _structuralCheck(Uri url) {
    final scheme = url.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw SafeUrlException(
        'Only http and https links are allowed (got '
        '${scheme.isEmpty ? 'no scheme' : scheme}).',
      );
    }
    if (url.userInfo.isNotEmpty) {
      throw const SafeUrlException(
        'Links with embedded credentials are not allowed.',
      );
    }
    if (url.host.isEmpty || url.host.contains('%')) {
      throw const SafeUrlException('That link has no valid host.');
    }
    if (url.hasPort && (url.port < 1 || url.port > 65535)) {
      throw SafeUrlException('That link has an invalid port: ${url.port}');
    }
    return url.removeFragment();
  }

  bool _isRedirect(int status) =>
      status == HttpStatus.movedPermanently ||
      status == HttpStatus.found ||
      status == HttpStatus.seeOther ||
      status == HttpStatus.temporaryRedirect ||
      status == HttpStatus.permanentRedirect;

  /// Reads at most 4 KiB of an error body and reduces it to a short,
  /// display-safe server message: JSON `error`/`message`/`detail`
  /// string when present, else tag-stripped text, whitespace
  /// collapsed, control characters removed, capped at 240 chars.
  /// Never throws — an unreadable body yields ''.
  Future<String> _errorSnippet(HttpClientResponse response) async {
    final bytes = <int>[];
    try {
      await for (final chunk in response.timeout(
        const Duration(seconds: 5),
      )) {
        bytes.addAll(chunk);
        if (bytes.length >= 4096) break;
      }
    } catch (_) {
      // Timeout / reset mid-body: use whatever arrived.
    }
    if (bytes.isEmpty) return '';
    final text = utf8.decode(
      bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
      allowMalformed: true,
    );
    var message = '';
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        for (final key in const ['error', 'message', 'detail']) {
          final v = decoded[key];
          if (v is String && v.trim().isNotEmpty) {
            message = v;
            break;
          }
          if (v is Map && v['message'] is String) {
            message = v['message'] as String;
            break;
          }
        }
      }
    } catch (_) {
      // Not JSON — fall through to plain text.
    }
    if (message.isEmpty) {
      message = text.replaceAll(RegExp(r'<[^>]*>'), ' ');
    }
    message = message
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (message.length > 240) message = '${message.substring(0, 240)}…';
    return message;
  }

  Future<void> _discard(HttpClientResponse response) async {
    try {
      await response.listen((_) {}).cancel();
    } catch (_) {
      // Connection is being closed anyway.
    }
  }

  /// Races [future] against cancellation and a stage timeout.
  Future<T> _guard<T>(
    Future<T> future,
    Duration budget,
    Completer<void> cancelSignal, {
    void Function()? onTimeout,
  }) {
    final raced = Future.any<T>([
      future,
      cancelSignal.future.then<T>(
        (_) => throw const SafeUrlException('Cancelled.'),
      ),
    ]);
    return raced.timeout(
      budget,
      onTimeout: () {
        onTimeout?.call();
        throw const SafeUrlException('The request timed out.');
      },
    );
  }

  Future<void> _streamBody(
    HttpClientResponse response, {
    required Duration Function() budget,
    required Future<void> Function(List<int> chunk) onChunk,
    required void Function(void Function()?) registerInterrupt,
    SafeCancelToken? cancelToken,
  }) {
    final done = Completer<void>();
    StreamSubscription<List<int>>? sub;
    Timer? stall;

    void finish([Object? error]) {
      stall?.cancel();
      registerInterrupt(null);
      if (done.isCompleted) return;
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error);
      }
    }

    void fail(Object error) {
      sub?.cancel();
      finish(error);
    }

    void armStall() {
      stall?.cancel();
      final Duration wait;
      try {
        wait = budget();
      } on SafeUrlException catch (e) {
        fail(e);
        return;
      }
      stall = Timer(
        wait,
        () => fail(const SafeUrlException('The request timed out.')),
      );
    }

    registerInterrupt(
      () => fail(const SafeUrlException('Cancelled.')),
    );
    if (cancelToken?.isCancelled ?? false) {
      fail(const SafeUrlException('Cancelled.'));
      return done.future;
    }
    armStall();
    sub = response.listen(
      (chunk) async {
        sub?.pause();
        try {
          if (cancelToken?.isCancelled ?? false) {
            fail(const SafeUrlException('Cancelled.'));
            return;
          }
          await onChunk(chunk);
        } catch (e) {
          fail(e);
          return;
        }
        if (!done.isCompleted) {
          armStall();
          sub?.resume();
        }
      },
      onError: (Object e) => fail(
        e is SafeUrlException ? e : SafeUrlException('Network error: $e'),
      ),
      onDone: () => finish(),
      cancelOnError: true,
    );
    return done.future;
  }
}

class _Outcome {
  const _Outcome({
    required this.finalUrl,
    required this.contentType,
    required this.total,
  });

  final Uri finalUrl;
  final String? contentType;
  final int total;
}
