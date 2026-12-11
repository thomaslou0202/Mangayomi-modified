import 'dart:ui' show Size;

import 'package:mangayomi/services/http/webview_request_profile.dart';
import 'package:mangayomi/services/http/foreground_novel_webview.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/http.dart' show BaseRequest, BaseResponse, Client;
import 'package:mangayomi/eval/model/m_bridge.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:mangayomi/eval/model/m_source.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    as flutter_inappwebview;
import 'package:mangayomi/models/settings.dart';
import 'package:http/io_client.dart';
import 'package:mangayomi/services/http/rhttp/src/model/settings.dart';
import 'package:mangayomi/utils/log/log.dart';
import 'package:mangayomi/services/http/rhttp/rhttp.dart' as rhttp;
import 'package:mangayomi/services/http/dns_http_client.dart';
import 'package:mangayomi/services/http/doh/doh_resolver.dart';
import 'package:mangayomi/services/http/doh/doh_providers.dart';
import 'package:mangayomi/services/http/doh/doh_custom_store.dart';
import 'package:mangayomi/services/http/cf_proxy_store.dart';
import 'package:mangayomi/services/remote_webview/remote_webview_host.dart';
import 'package:mangayomi/utils/localized_message.dart';
import 'package:mangayomi/utils/constant.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/log/report_swallowed.dart';

flutter_inappwebview.WebViewEnvironment? webViewEnvironment;
String? customDns;

class MClient {
  MClient();
  static final defaultClient = IOClient(HttpClient());
  // One Rust client per distinct configuration. It used to be keyed by the
  // ClientSettings object itself, which has no ==, so every request built a
  // fresh key, missed, and created (and kept) another native client.
  static final Map<(Object, String), Client> rhttpPool = {};

  @visibleForTesting
  static rhttp.ClientSettings defaultSettings(
    Map<String, dynamic>? reqcopyWith,
  ) => rhttp.ClientSettings(
    throwOnStatusCode: false,
    proxySettings: reqcopyWith?["noProxy"] ?? false
        ? const rhttp.ProxySettings.noProxy()
        : null,
    timeout: reqcopyWith?["timeout"] != null
        ? Duration(seconds: reqcopyWith?["timeout"])
        : null,
    timeoutSettings: TimeoutSettings(
      connectTimeout: reqcopyWith?["connectTimeout"] != null
          ? Duration(seconds: reqcopyWith?["connectTimeout"])
          : null,
    ),
    // Verified against the bundled Mozilla roots (see rust/src/api/rhttp/
    // client.rs). This used to default to false, so every source, image and
    // download accepted any certificate and sent cookies to whoever answered.
    // An extension that really needs it can still pass false.
    tlsSettings: rhttp.TlsSettings(
      verifyCertificates: reqcopyWith?["verifyCertificates"] ?? true,
    ),
  );

  /// What [defaultSettings] reads from [reqcopyWith], as a pool key.
  static String _defaultSettingsKey(Map<String, dynamic>? reqcopyWith) => [
    reqcopyWith?["noProxy"] ?? false,
    reqcopyWith?["timeout"],
    reqcopyWith?["connectTimeout"],
    reqcopyWith?["verifyCertificates"] ?? true,
  ].join('|');

  /// [settings] given by a caller are pooled by identity (callers pass const
  /// instances). [dnsSettings] carry a resolver closure that cannot be
  /// compared, so [dnsKey] names what it resolves with.
  static Client httpClient({
    Map<String, dynamic>? reqcopyWith,
    rhttp.ClientSettings? settings,
    DnsSettings? dnsSettings,
    String dnsKey = '',
  }) {
    if (!(reqcopyWith?["useDartHttpClient"] ?? false)) {
      try {
        final key = (
          settings ?? _defaultSettingsKey(reqcopyWith),
          dnsSettings == null ? '' : dnsKey,
        );
        return rhttpPool.putIfAbsent(key, () {
          var clientSettings = settings ?? defaultSettings(reqcopyWith);
          // Added on top of the defaults: the DoH and custom DNS paths used
          // to replace them, dropping throwOnStatusCode: false, timeouts,
          // proxy and certificate settings.
          if (dnsSettings != null) {
            clientSettings = clientSettings.copyWith(dnsSettings: dnsSettings);
          }
          return _SharedClient(
            rhttp.RhttpCompatibleClient.createSync(settings: clientSettings),
          );
        });
      } catch (e, st) {
        reportSwallowed(e, st, context: 'MClient: create shared rhttp client');
      }
    }
    return dartClient(dnsSettings: dnsSettings, dnsKey: dnsKey);
  }

  /// Dart clients that resolve through DoH or custom DNS, one per [dnsKey]
  /// like [rhttpPool], so connections are reused instead of each request
  /// opening a new `HttpClient`.
  static final Map<String, Client> dartDnsPool = {};

  /// The Dart `IOClient` used for `useDartHttpClient` and when rhttp cannot
  /// be created. It used to always be [defaultClient], which resolves with
  /// the system DNS, so those requests ignored the user's DoH setting.
  @visibleForTesting
  static Client dartClient({DnsSettings? dnsSettings, String dnsKey = ''}) {
    // Only the dynamic form is built by [init]; a static one is not mapped
    // here and keeps the system resolver as before.
    if (dnsSettings is! DynamicDnsSettings || dnsKey.isEmpty) {
      return defaultClient;
    }
    return dartDnsPool.putIfAbsent(
      dnsKey,
      () => _SharedClient(IOClient(createDnsHttpClient(dnsSettings.resolver))),
    );
  }

  static MHttpClient init({
    MSource? source,
    Map<String, dynamic>? reqcopyWith,
    rhttp.ClientSettings? settings,
    bool showCloudFlareError = true,
    bool useDefaultUserAgent = false,
  }) {
    final appSettings = settingsRepository.currentOrNull;
    final useDoH = appSettings?.doHEnabled ?? false;
    final doHProviderId = appSettings?.doHProviderId;

    DnsSettings? dnsSettings;
    var dnsKey = '';

    if (useDoH && doHProviderId != null) {
      // Use DoH resolver with the selected provider — either a preset or, when
      // the custom sentinel id is set, one built from the user's saved URL.
      final customUrl = DohCustomStore.url.trim();
      final provider = doHProviderId == DoHProviders.customId
          ? (customUrl.isNotEmpty ? DoHProviders.custom(customUrl) : null)
          : DoHProviders.byId[doHProviderId];
      if (provider != null) {
        dnsSettings = DnsSettings.dynamic(
          resolver: (host) => DoHResolver.resolve(host, provider: provider),
        );
        dnsKey = doHProviderId == DoHProviders.customId
            ? 'doh:custom:$customUrl'
            : 'doh:$doHProviderId';
      }
    } else if (customDns != null && customDns!.trim().isNotEmpty) {
      // Fallback to custom static DNS
      final dns = customDns!;
      dnsSettings = DnsSettings.dynamic(resolver: (host) async => [dns]);
      dnsKey = 'static:$dns';
    }

    return MHttpClient(
      httpClient(
        settings: settings,
        reqcopyWith: reqcopyWith,
        dnsSettings: dnsSettings,
        dnsKey: dnsKey,
      ),
      reqcopyWith: reqcopyWith,
      showCloudFlareError: showCloudFlareError,
      useDefaultUserAgent: useDefaultUserAgent,
    );
  }

  /// A bare Dart client for requests that must not carry the user's browsing
  /// identity: the local loopback bridges, third-party metadata APIs and
  /// GitHub downloads. [init] would attach stored cookies for the host, fill
  /// in the configured User-Agent and pop the Cloudflare dialog; those
  /// callers used to build `http.Client()` themselves to avoid that, which
  /// left HTTP construction scattered outside this class. Kept a plain
  /// `IOClient` (not the shared rhttp pool) so behaviour stays exactly what
  /// `package:http` gave them, and it is safe to call from any isolate since
  /// it reads no settings. The caller owns it and must [http.Client.close] it.
  static http.Client plain() => http.Client();

  /// One-shot request on a [plain] client that is closed afterwards, the same
  /// lifecycle as `package:http`'s top-level functions these replace.
  static Future<T> _withPlain<T>(Future<T> Function(http.Client) fn) async {
    final client = plain();
    try {
      return await fn(client);
    } finally {
      client.close();
    }
  }

  static Future<http.Response> plainGet(
    Uri url, {
    Map<String, String>? headers,
  }) => _withPlain((client) => client.get(url, headers: headers));

  static Future<http.Response> plainHead(
    Uri url, {
    Map<String, String>? headers,
  }) => _withPlain((client) => client.head(url, headers: headers));

  static Future<http.Response> plainPost(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => _withPlain(
    (client) =>
        client.post(url, headers: headers, body: body, encoding: encoding),
  );

  // Matches request/stored hosts either way (exact, or one a subdomain of
  // the other) on a real dot boundary - a plain host.contains(stored) check
  // only matched when the stored host happened to be the shorter one, so a
  // cookie captured under a more specific host (e.g. the WebView landing on
  // "www.example.com") never got attached to requests against the bare
  // domain "example.com" a source actually scrapes, leaving Cloudflare
  // looking "unresolved" even right after a successful manual bypass.
  static bool _hostsMatch(String a, String b) {
    return a == b || a.endsWith('.$b') || b.endsWith('.$a');
  }

  static Map<String, String> getCookiesPref(
    String url, {
    List<MCookie>? cookiesList,
  }) {
    cookiesList ??= settingsRepository.currentOrNull?.cookiesList ?? [];
    if (cookiesList.isEmpty) return {};
    final host = Uri.parse(url).host;
    final matching = cookiesList.where(
      (element) =>
          element.host != null &&
          element.cookie != null &&
          element.cookie!.isNotEmpty &&
          _hostsMatch(host, element.host!),
    );
    if (matching.isEmpty) return {};
    final cookieMap = <String, String>{};
    for (final entry in matching) {
      for (final pair in entry.cookie!.split(';')) {
        final trimmed = pair.trim();
        if (trimmed.isEmpty) continue;
        final parts = trimmed.split('=');
        if (parts.length >= 2) {
          final key = parts[0].trim();
          final val = parts.sublist(1).join('=').trim();
          cookieMap[key] = val;
        }
      }
    }
    if (cookieMap.isEmpty) return {};
    final combined = cookieMap.entries
        .map((e) => '${e.key}=${e.value}')
        .join('; ');
    return {HttpHeaders.cookieHeader: combined};
  }

  static Future<void> setCookie(
    String url,
    String ua,
    flutter_inappwebview.InAppWebViewController? webViewController, {
    String? cookie,
  }) async {
    List<String> cookies = [];
    // if incoming cookie is not empty, use it first
    if (cookie != null && cookie.isNotEmpty) {
      cookies = cookie
          .split(RegExp('(?<=)(,)(?=[^;]+?=)'))
          .where((cookie) => cookie.isNotEmpty)
          .toList();
    } else {
      cookies =
          (await flutter_inappwebview.CookieManager.instance(
                webViewEnvironment: webViewEnvironment,
              ).getCookies(
                url: flutter_inappwebview.WebUri(url),
                webViewController: webViewController,
              ))
              .map((e) => "${e.name}=${e.value}")
              .toList();
    }
    if (cookies.isNotEmpty) {
      final host = Uri.parse(url).host;
      final newCookie = cookies.join("; ");
      final existingCookies = settingsRepository.current.cookiesList ?? [];
      final filteredCookies = removeCookiesForHost(existingCookies, host);
      filteredCookies.add(
        MCookie()
          ..host = host
          ..cookie = newCookie,
      );
      await settingsRepository.update((s) => s.cookiesList = filteredCookies);
    }
    ua = normalizeUserAgent(ua);
    if (ua.isNotEmpty) {
      await settingsRepository.update((s) => s.userAgent = ua);
    }
  }

  static List<MCookie> removeCookiesForHost(
    List<MCookie> allCookies,
    String host,
  ) {
    return allCookies
        .where((cookie) => !_hostsMatch(host, cookie.host!))
        .toList();
  }

  static Future<void> deleteAllCookies(String url) async {
    final oldCookies = settingsRepository.current.cookiesList ?? [];
    final host = Uri.parse(url).host;
    final newCookies = removeCookiesForHost(oldCookies, host);
    await settingsRepository.update((s) => s.cookiesList = newCookies);
  }
}

/// The client [MClient.init] hands out. Before every send it attaches the
/// stored cookies and User-Agent for the host and logs the request; when the
/// answer is a Cloudflare challenge it solves it (FlareSolverr/Byparr proxy or
/// the WebView bridge) and sends again, at most [maxRetryAttempts] times.
///
/// This used to be `http_interceptor`'s `InterceptedClient`, which broke on
/// exactly these paths: a retry inside `send()` returned a `Response` where a
/// `StreamedResponse` was expected (TypeError right after a solved
/// challenge), every send went through `Request.copyWith`, which decodes
/// `bodyBytes` as UTF-8 (binary bodies threw) and turned an empty body into
/// `content-type: text/plain`, a copied `StreamedRequest` never received its
/// body and hung, and the retry counter lived on the client, so concurrent
/// requests through one cached client used up each other's retries.
///
/// Public because the d4rt bridge (`lib/eval/dart/bridge/http.dart`) names it
/// as the `nativeType` of a Dart extension's `Client`.
class MHttpClient extends http.BaseClient {
  MHttpClient(
    this._inner, {
    this.reqcopyWith,
    this.showCloudFlareError = true,
    this.useDefaultUserAgent = false,
    @visibleForTesting Future<bool> Function(Uri url)? solveChallenge,
    @visibleForTesting Settings? Function()? readSettings,
  }) : _solveChallenge = solveChallenge ?? _resolveCloudflareChallenge,
       _readSettings = readSettings ?? _currentSettings;

  static const maxRetryAttempts = 2;

  final http.Client _inner;
  final Map<String, dynamic>? reqcopyWith;

  /// False for background work (image loading, downloads, optional APIs):
  /// no challenge solving, no response log and no Cloudflare prompt.
  final bool showCloudFlareError;
  final bool useDefaultUserAgent;
  final Future<bool> Function(Uri url) _solveChallenge;
  final Settings? Function() _readSettings;

  static Settings? _currentSettings() => settingsRepository.currentOrNull;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // Only a plain Request can be sent twice: its body is a byte buffer that
    // can be copied. A streamed or multipart body is consumed by the first
    // send, so those go out once, as given, and a challenge only prompts.
    final replayable = request is http.Request;
    var retries = 0;
    while (true) {
      final outgoing = request is http.Request ? copyRequest(request) : request;
      _applyRequestOptions(outgoing);
      _logRequest(outgoing);
      final response = await _inner.send(outgoing);
      if (replayable &&
          retries < maxRetryAttempts &&
          showCloudFlareError &&
          isCloudflare(response)) {
        final bool solved;
        try {
          solved = await _solveChallenge(outgoing.url);
        } catch (_) {
          await _discard(response);
          rethrow;
        }
        if (solved) {
          retries++;
          // The challenge page is not handed to anyone; release its
          // connection instead of leaving the body unread.
          await _discard(response);
          continue;
        }
      }
      reportFinalResponse(response, showCloudFlareError: showCloudFlareError);
      return response;
    }
  }

  @override
  void close() => _inner.close();

  /// Re-read on every attempt, so a retry after a solved challenge carries
  /// the `cf_clearance` cookie the solver just stored.
  void _applyRequestOptions(http.BaseRequest request) {
    final settings = _readSettings();
    final cookie = MClient.getCookiesPref(
      request.url.toString(),
      cookiesList: settings?.cookiesList ?? const <MCookie>[],
    );
    applyStoredRequestHeaders(
      request,
      cookieHeaders: cookie,
      userAgent: settings?.userAgent ?? defaultUserAgent,
      useDefaultUserAgent: useDefaultUserAgent,
    );
    final options = reqcopyWith;
    if (options == null) return;
    try {
      if (options["followRedirects"] != null) {
        request.followRedirects = options["followRedirects"];
      }
      if (options["maxRedirects"] != null) {
        request.maxRedirects = options["maxRedirects"];
      }
      // A plain Request derives its length from the body and throws on this
      // setter; it only means something for streamed bodies.
      if (options["contentLength"] != null && request is! http.Request) {
        request.contentLength = options["contentLength"];
      }
      if (options["persistentConnection"] != null) {
        request.persistentConnection = options["persistentConnection"];
      }
    } catch (e, st) {
      reportSwallowed(e, st, context: 'MClient: apply request options');
    }
  }

  void _logRequest(http.BaseRequest request) {
    if (!(kDebugMode || useLogger)) return;
    final head = "----- Request -----\n${request.toString()}\nheaders: ";
    // The console keeps the real headers for debugging; only the log file,
    // which gets shared, has them redacted.
    // ignore: avoid_print
    print("$head${request.headers}");
    Logger.add(LoggerLevel.info, "$head${redactHeaders(request.headers)}");
  }

  static Future<void> _discard(http.StreamedResponse response) async {
    try {
      await response.stream.listen(null).cancel();
    } catch (e, st) {
      reportSwallowed(e, st, context: 'MClient: discard challenge response');
    }
  }
}

/// A fresh, unfinalized copy of [request] for one send. The body is copied as
/// bytes: going through `body` would decode it as text (binary bodies throw)
/// and would add a `content-type` header to a bodiless GET.
@visibleForTesting
http.Request copyRequest(http.Request request) {
  final copy = http.Request(request.method, request.url)
    ..followRedirects = request.followRedirects
    ..maxRedirects = request.maxRedirects
    ..persistentConnection = request.persistentConnection;
  copy.headers.addAll(request.headers);
  copy.bodyBytes = request.bodyBytes;
  return copy;
}

/// Linux WebViews can persist `navigator.userAgent` as a JSON string, including
/// the outer quotes. Normalize both newly captured and already saved values so
/// they cannot keep producing rejected requests after an app update.
@visibleForTesting
String normalizeUserAgent(String userAgent) {
  final value = userAgent.trim();
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is String) return decoded.trim();
    } catch (_) {
      // Not JSON-encoded: use the raw value as is.
    }
  }
  return value;
}

/// Applies the configured browser identity as a fallback. Extensions that need
/// a source-specific user agent keep their explicit header.
@visibleForTesting
void applyDefaultUserAgent(BaseRequest request, String? userAgent) {
  if (hasUserAgentHeader(request.headers) || userAgent == null) return;

  final normalized = normalizeUserAgent(userAgent);
  if (normalized.isNotEmpty) {
    request.headers[HttpHeaders.userAgentHeader] = normalized;
  }
}

@visibleForTesting
bool hasUserAgentHeader(Map<String, String> headers) =>
    headers.keys.any((key) => key.toLowerCase() == HttpHeaders.userAgentHeader);

@visibleForTesting
void applyStoredRequestHeaders(
  BaseRequest request, {
  required Map<String, String> cookieHeaders,
  required String? userAgent,
  required bool useDefaultUserAgent,
}) {
  if (cookieHeaders.isNotEmpty &&
      request.headers[HttpHeaders.cookieHeader] == null) {
    request.headers.addAll(cookieHeaders);
  }
  if (cookieHeaders.isNotEmpty || useDefaultUserAgent) {
    applyDefaultUserAgent(request, userAgent);
  }
}

const _redactedHeaders = {
  'authorization',
  'proxy-authorization',
  'cookie',
  'set-cookie',
  'x-api-key',
  'simkl-api-key',
  'trakt-api-key',
};

/// Logs end up in a file users share on bug reports, so tracker bearer
/// tokens and site session cookies must never be written there.
@visibleForTesting
Map<String, String> redactHeaders(Map<String, String> headers) => {
  for (final MapEntry(:key, :value) in headers.entries)
    key: _redactedHeaders.contains(key.toLowerCase()) ? '<redacted>' : value,
};

final _redactedHeaderInText = RegExp(
  '\\b(${_redactedHeaders.map(RegExp.escape).join('|')}): [^,}]*',
  caseSensitive: false,
);

/// [redactHeaders] for a line that already holds a printed header map, such
/// as the worker isolate's request logs, which reach the main isolate as text.
String redactHeadersInText(String text) =>
    text.replaceAllMapped(_redactedHeaderInText, (m) => '${m[1]}: <redacted>');

/// Logs the response a caller finally gets (not the challenge pages that
/// were solved and retried) and raises the Cloudflare prompt when it is
/// still a challenge: deferred to an enclosing [CloudflareAlertScope] if
/// there is one, forwarded to the root isolate from a worker isolate.
@visibleForTesting
void reportFinalResponse(
  BaseResponse response, {
  required bool showCloudFlareError,
}) {
  if (!showCloudFlareError) return;
  final cloudflare = isCloudflare(response);
  final content =
      "----- Response -----\n${response.request?.method}: ${response.request?.url}, statusCode: ${response.statusCode} ${cloudflare ? "Failed to bypass Cloudflare" : ""}";

  if (kDebugMode || useLogger) {
    // ignore: avoid_print
    print(content);
    Logger.add(LoggerLevel.info, content);
  }
  if (cloudflare) {
    final scope = Zone.current[_cloudflareAlertScopeKey];
    if (scope is CloudflareAlertScope) {
      scope._record(response);
    } else {
      _showCloudflareAlert(response);
    }
  }
}

final _cloudflareAlertScopeKey = Object();

/// Defers a final Cloudflare alert until a higher-level operation knows
/// whether that challenged request actually prevented a usable result.
class CloudflareAlertScope {
  CloudflareAlertScope({void Function(BaseResponse)? onShow})
    : _onShow = onShow ?? _showCloudflareAlert;

  final void Function(BaseResponse) _onShow;
  BaseResponse? _pendingResponse;

  Future<T> run<T>(
    Future<T> Function() operation, {
    required bool Function(T result) hasUsableResult,
  }) async {
    _pendingResponse = null;
    try {
      final result = await runZoned(
        operation,
        zoneValues: {_cloudflareAlertScopeKey: this},
      );
      _complete(hasUsableResult: hasUsableResult(result));
      return result;
    } catch (_) {
      _complete(hasUsableResult: false);
      rethrow;
    }
  }

  void _record(BaseResponse response) {
    _pendingResponse = response;
  }

  void _complete({required bool hasUsableResult}) {
    if (hasUsableResult) {
      _pendingResponse = null;
      return;
    }
    final response = _pendingResponse;
    _pendingResponse = null;
    if (response != null) _onShow(response);
  }
}

/// Set in an extension worker isolate, which has no toast host of its own: a
/// Cloudflare alert raised there is handed to the root isolate through this.
void Function(String? url, int statusCode)? cloudflareAlertForwarder;

void _showCloudflareAlert(BaseResponse response) {
  final url = response.request?.url.toString();
  final forward = cloudflareAlertForwarder;
  if (forward != null) {
    forward(url, response.statusCode);
    return;
  }
  showCloudflareAlertFor(url: url, statusCode: response.statusCode);
}

/// The Cloudflare toast, with its button to solve the challenge in a WebView.
/// Root isolate only; worker isolates reach it via [cloudflareAlertForwarder].
void showCloudflareAlertFor({required String? url, required int statusCode}) {
  try {
    botToast(
      "Cloudflare verification required (HTTP $statusCode)",
      hasCloudFlare: true,
      url: url,
      maxLines: 2,
    );
  } catch (e) {
    throw "Failed to bypass Cloudflare.\n\n\nYou can try to bypass it manually in the webview \n\n\nstatusCode: $statusCode";
  }
}

bool isCloudflare(BaseResponse response) {
  // `server: cloudflare` only means Cloudflare proxied the response. The
  // origin can still return its own ordinary 403 or 503. Cloudflare documents
  // `cf-mitigated: challenge` as the authoritative Challenge Page signal.
  for (final entry in response.headers.entries) {
    if (entry.key.trim().toLowerCase() == 'cf-mitigated') {
      return entry.value.trim().toLowerCase() == 'challenge';
    }
  }
  return false;
}

/// Tries to clear the challenge on [targetUrl] so the request can be sent
/// again; true when cookies for a retry were stored.
Future<bool> _resolveCloudflareChallenge(Uri targetUrl) async {
  final url = targetUrl.toString();

  // Prefer an external Cloudflare-bypass proxy (FlareSolverr / Byparr) when
  // one is configured.
  final proxyUrl = CfProxyStore.url.trim();
  if (proxyUrl.isNotEmpty) {
    return solveWithCfProxy(proxyUrl, url);
  }

  // Fall back to the bundled webview resolver.
  try {
    return await http
        .post(
          Uri.parse('http://localhost:$cfPort/resolve_cf'),
          headers: {HttpHeaders.contentTypeHeader: 'application/json'},
          body: jsonEncode({'url': url}),
        )
        .then((res) {
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            return data['result'] as bool;
          }
          return false;
        });
  } catch (e, stackTrace) {
    recordError(e, stack: stackTrace, source: 'm_client');
    return false;
  }
}

/// Solves a Cloudflare challenge for [targetUrl] through a FlareSolverr- /
/// Byparr-compatible proxy at [proxyUrl] (e.g. `http://localhost:8191/v1`).
///
/// On success it stores the returned `cf_clearance` cookies + user-agent via
/// [MClient.setCookie] (exactly like the webview resolver does), so the retried
/// request carries them, and returns `true` to trigger the retry.
Future<bool> solveWithCfProxy(String proxyUrl, String targetUrl) async {
  try {
    final res = await http
        .post(
          Uri.parse(proxyUrl),
          headers: {HttpHeaders.contentTypeHeader: 'application/json'},
          body: jsonEncode({
            'cmd': 'request.get',
            'url': targetUrl,
            'maxTimeout': 60000,
          }),
        )
        .timeout(const Duration(seconds: 70));
    if (res.statusCode != 200) return false;

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (data['status'] != 'ok') return false;

    final solution = data['solution'] as Map<String, dynamic>?;
    if (solution == null) return false;

    final cookieList = (solution['cookies'] as List?) ?? [];
    final cookie = cookieList
        .whereType<Map>()
        .map((c) => "${c['name']}=${c['value']}")
        .join('; ');
    if (cookie.isEmpty) return false;

    final ua = (solution['userAgent'] as String?) ?? '';
    await MClient.setCookie(targetUrl, ua, null, cookie: cookie);
    return true;
  } catch (e) {
    if (kDebugMode) {
      debugPrint('CF proxy solve failed: $e');
    }
    return false;
  }
}

int cfPort = 0;

/// Secret the extension server presents to drive WebViews over
/// [RemoteWebViewHost.path]; regenerated every time the server starts.
String webviewBridgeToken = '';
HttpServer? _cfServer;

String _newWebviewBridgeToken() {
  final random = Random.secure();
  return List.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Cloudflare Resolution Webview Server
Future<void> webviewServer() async {
  try {
    _cfServer = await HttpServer.bind(InternetAddress.loopbackIPv4, cfPort);
    cfPort = _cfServer!.port;
    webviewBridgeToken = _newWebviewBridgeToken();
    _cfServer!.listen(
      (HttpRequest request) {
        if (request.uri.path == RemoteWebViewHost.path) {
          unawaited(
            RemoteWebViewHost.accept(request, token: webviewBridgeToken),
          );
        } else if (request.method == 'POST' &&
            request.uri.path == '/resolve_cf') {
          _handleResolveCf(request);
        } else if (request.method == 'POST' &&
            request.uri.path == '/evaluateJavascriptViaWebview') {
          _evaluateJavascriptViaWebview(request);
        } else {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('Not Found')
            ..close();
        }
      },
      onError: (e, st) {
        if (kDebugMode) {
          debugPrint("CF server listener error: $e\n$st");
        }
      },
      cancelOnError: false,
    );
  } catch (e, st) {
    if (kDebugMode) {
      debugPrint(
        "Couldn't start Cloudflare Resolution Webview Server: $e\n$st",
      );
    }
    botToast(
      localizedMessage(
        (l10n) => l10n.cloudflare_resolution_webview_server_start_failed,
      ),
    );
  }
}

Future<void> stopwebviewServer() async {
  final server = _cfServer;
  if (server == null) return;
  try {
    await server.close(force: true);
  } finally {
    _cfServer = null;
    cfPort = 0;
    webviewBridgeToken = '';
  }
}

Future<void> _handleResolveCf(HttpRequest request) async {
  int time = 0;
  bool timeOut = false;
  bool solved = false;
  try {
    final body = await utf8.decoder.bind(request).join();
    final data = jsonDecode(body) as Map<String, dynamic>;
    final url = data['url'] as String?;

    if (url == null) {
      request.response
        ..statusCode = HttpStatus.badRequest
        ..write(jsonEncode({'error': 'Missing url parameter'}))
        ..close();
      return;
    }

    final webUri = flutter_inappwebview.WebUri(url);

    // Whether the challenge actually passed is determined by Cloudflare's
    // own cf_clearance cookie, which it only sets once the challenge is
    // solved. The previous check (a string search for '#challenge-success-
    // text' in document.head.innerHTML) is unreliable: Cloudflare's
    // challenge template references that id in a <style> block in <head>
    // from the very first load, pass or fail, so the search was true
    // immediately and the resolver silently ran out the clock without ever
    // saving cookies.
    Future<bool> hasClearanceCookie(
      flutter_inappwebview.InAppWebViewController? controller,
    ) async {
      try {
        final cookies = await flutter_inappwebview.CookieManager.instance(
          webViewEnvironment: webViewEnvironment,
        ).getCookies(url: webUri, webViewController: controller);
        return cookies.any((c) => c.name == 'cf_clearance');
      } catch (_) {
        return false;
      }
    }

    flutter_inappwebview.HeadlessInAppWebView? headlessWebView;
    headlessWebView = flutter_inappwebview.HeadlessInAppWebView(
      webViewEnvironment: webViewEnvironment,
      initialUrlRequest: flutter_inappwebview.URLRequest(url: webUri),
      onLoadStop: (controller, url) async {
        solved = await hasClearanceCookie(controller);

        await Future.doWhile(() async {
          if (!timeOut && !solved) {
            solved = await hasClearanceCookie(controller);
          }
          if (!solved) {
            await Future.delayed(const Duration(milliseconds: 300));
          }
          return !solved && !timeOut;
        });

        if (solved) {
          final ua =
              await controller.evaluateJavascript(
                source: "navigator.userAgent",
              ) ??
              "";
          await MClient.setCookie(url.toString(), ua, controller);
        }
      },
    );

    headlessWebView.run();

    await Future.doWhile(() async {
      timeOut = time == 15;
      if (solved || timeOut) {
        return false;
      }
      await Future.delayed(const Duration(seconds: 1));
      time++;
      return true;
    });
    try {
      headlessWebView.dispose();
    } catch (e, st) {
      reportSwallowed(e, st, context: 'MClient: dispose headless webview');
    }

    request.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'result': solved}))
      ..close();
  } catch (e) {
    request.response
      ..statusCode = HttpStatus.badRequest
      ..write(jsonEncode({'error': 'Invalid JSON'}))
      ..close();
  }
}

Future<void> _evaluateJavascriptViaWebview(HttpRequest request) async {
  try {
    final body = await utf8.decoder.bind(request).join();
    final data = jsonDecode(body) as Map<String, dynamic>;
    final url = data['url'] as String;
    final headers =
        (data['headers'] as Map<String, dynamic>?)?.map(
          (key, value) => MapEntry(key, value.toString()),
        ) ??
        {};
    final scripts =
        (data['scripts'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    final time = data['time'] as int? ?? 30;

    if (headers.remove(ForegroundNovelWebView.requestHeader) == '1') {
      final ua = settingsRepository.currentOrNull?.userAgent;
      final result = await ForegroundNovelWebView.capture(
        url: url,
        scripts: scripts,
        environment: webViewEnvironment,
        userAgent: ua == defaultUserAgent ? null : ua,
      );
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'result': result}))
        ..close();
      return;
    }

    int t = 0;
    bool timeOut = false;
    bool isOk = false;
    String response = "";
    flutter_inappwebview.HeadlessInAppWebView? headlessWebView;
    try {
      final profile = WebviewRequestProfile(headers);
      headlessWebView = flutter_inappwebview.HeadlessInAppWebView(
        initialSize: Size(profile.width, profile.height),
        initialSettings: flutter_inappwebview.InAppWebViewSettings(
          userAgent: profile.userAgent,
        ),
        webViewEnvironment: webViewEnvironment,
        onWebViewCreated: (controller) {
          controller.addJavaScriptHandler(
            handlerName: 'setResponse',
            callback: (args) {
              response = args[0] as String;
              isOk = true;
            },
          );
        },
        initialUrlRequest: flutter_inappwebview.URLRequest(
          url: flutter_inappwebview.WebUri(url),
          headers: headers,
        ),
        onLoadStop: (controller, url) async {
          for (var script in scripts) {
            await controller.platform.evaluateJavascript(source: script);
          }
        },
      );

      await headlessWebView.run();

      await Future.doWhile(() async {
        timeOut = time == t;
        if (timeOut || isOk) {
          return false;
        }
        await Future.delayed(const Duration(seconds: 1));
        t++;
        return true;
      });
    } finally {
      try {
        await headlessWebView?.dispose();
      } catch (e, st) {
        reportSwallowed(e, st, context: 'MClient: dispose headless webview');
      }
    }
    if (ForegroundNovelWebView.canCapture(url)) {
      if (response.isEmpty) {
        response = jsonEncode({
          'kind': 'empty',
          'url': url,
          'readerForegroundSupported': true,
        });
      } else {
        try {
          final capture = jsonDecode(response);
          if (capture is Map<String, dynamic>) {
            response = jsonEncode({
              ...capture,
              'readerForegroundSupported': true,
            });
          }
        } on FormatException {
          // Extensions may use this bridge to return plain text.
        }
      }
    }
    request.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'result': response}))
      ..close();
  } catch (_) {
    request.response
      ..statusCode = HttpStatus.badRequest
      ..write(jsonEncode({'error': 'Invalid JSON'}))
      ..close();
  }
}

/// A pooled client handed to many callers. Some close what they were given
/// (Dart extensions' Client.close, a few extractors); that must not shut the
/// shared native client for everyone else, so close() does nothing here.
class _SharedClient extends http.BaseClient {
  _SharedClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {}
}
