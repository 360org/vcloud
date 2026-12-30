import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;

import 'package:flutter/foundation.dart';

import 'package:http/http.dart' as http;

import '../config/env.dart';
import '../error/failure.dart';
import 'odoo_session.dart';
import 'odoo_session_store.dart';

Object? _parseJsonPayload(String text) => jsonDecode(text);

Uint8List _decodeBase64(String encoded) => base64Decode(encoded);


/// One selectable tenant returned by the master auth resolver when the same
/// `login`/`password` is accepted by multiple Odoo databases (HTTP 409
/// `multiple_tenants`). The user picks one and the client re-authenticates by
/// sending its [tenantId] back to `/api/v1/mobile/auth/login`.
class TenantChoice {
  const TenantChoice({
    required this.tenantId,
    required this.name,
    this.db,
    this.baseUrl,
    this.scope,
  });

  final int tenantId;
  final String name;
  final String? db;
  final String? baseUrl;
  final String? scope;

  factory TenantChoice.fromJson(Map<String, dynamic> json) => TenantChoice(
        tenantId: _intOrZero(json['tenant_id']),
        name: (json['name'] ?? json['db'] ?? '').toString(),
        db: _nonEmptyString(json['db']),
        baseUrl: _nonEmptyString(json['base_url']),
        scope: _nonEmptyString(json['scope']),
      );

  static List<TenantChoice> listFromJson(Object? raw) {
    if (raw is! List) return const <TenantChoice>[];
    return raw
        .whereType<Map>()
        .map((e) => TenantChoice.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  static int _intOrZero(Object? value) {
    if (value == null) return 0;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString()) ?? 0;
  }

  static String? _nonEmptyString(Object? value) {
    final text = value?.toString();
    if (text == null) return null;
    final trimmed = text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Thrown by [OdooApiClient] when the master auth resolver answers
/// `409 multiple_tenants` — the credentials belong to more than one database
/// and the user must choose which tenant to sign in to. Carries the candidate
/// [TenantChoice]s so the UI can show a picker and retry with `tenant_id`.
/// Falls back to the plain `Failure` path when the body is malformed or lacks
/// a tenant list.
class MultipleTenantsFailure extends Failure {
  MultipleTenantsFailure(this.tenants)
      : super(
          'Tài khoản thuộc nhiều tenant. Vui lòng chọn tenant trước khi đăng nhập.',
        );

  final List<TenantChoice> tenants;
}

class TenantNotFoundFailure extends Failure {
  TenantNotFoundFailure()
      : super(
          'Chưa cấu hình tenant cho tài khoản này. Vui lòng tạo mapping trong Mobile API > Tenant Users.',
        );
}

class UploadCancelledException implements Exception {
  const UploadCancelledException([this.message = 'Đã hủy tải tệp lên.']);

  final String message;

  @override
  String toString() => message;
}

class UploadCancelToken {
  bool _isCancelled = false;
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _isCancelled;
  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }
}

class MultipartUploadFile {
  const MultipartUploadFile({
    required this.field,
    required this.filename,
    this.filePath,
    this.bytes,
    this.mimetype,
  });

  final String field;
  final String filename;
  final String? filePath;
  final Uint8List? bytes;
  final String? mimetype;
}

class _ProgressMultipartRequest extends http.MultipartRequest {
  _ProgressMultipartRequest(
    super.method,
    super.url, {
    this.onProgress,
    this.cancelToken,
  });

  final void Function(int sentBytes, int totalBytes)? onProgress;
  final UploadCancelToken? cancelToken;

  @override
  http.ByteStream finalize() {
    final byteStream = super.finalize();
    final total = contentLength;
    var sent = 0;
    final transformed = byteStream.transform<List<int>>(
      StreamTransformer.fromHandlers(
        handleData: (chunk, sink) {
          if (cancelToken?.isCancelled == true) {
            sink.addError(const UploadCancelledException());
            sink.close();
            return;
          }
          sent += chunk.length;
          sink.add(chunk);
          if (onProgress != null && total > 0) {
            onProgress!(sent > total ? total : sent, total);
          }
        },
      ),
    );
    return http.ByteStream(transformed);
  }
}

class OdooApiClient {
  static void Function()? onSessionExpired;

  /// Giới hạn tải tệp mặc định theo chuẩn Odoo (128 MiB).
  static const int defaultMaxUploadBytes = 128 * 1024 * 1024;
  static int _sharedMaxUploadBytes = defaultMaxUploadBytes;
  int _maxUploadBytes = defaultMaxUploadBytes;

  int get maxUploadBytes =>
      _maxUploadBytes != defaultMaxUploadBytes
          ? _maxUploadBytes
          : _sharedMaxUploadBytes;

  int get maxUploadMb => (maxUploadBytes / (1024 * 1024)).round();

  /// Tính thời gian chờ động cho upload theo dung lượng tệp: `(60 + 2s/MB).clamp(60, 600)`.
  Duration uploadTimeoutForBytes(int byteLength) {
    final totalMb = byteLength / (1024 * 1024);
    final timeoutSeconds = (60 + (totalMb * 2).ceil()).clamp(60, 600);
    return Duration(seconds: timeoutSeconds);
  }

  void updateMaxUploadBytes(Object? rawValue) {
    final parsed = _intOrNull(rawValue);
    if (parsed != null && parsed > 0) {
      _maxUploadBytes = parsed;
      _sharedMaxUploadBytes = parsed;
    }
  }

  /// [Smart DB Resolver]: Giải quyết tên database mặc định tương ứng với Base URL đích.
  /// Tuyệt đối KHÔNG fallback cứng 'vcloud_test_v19' khi kết nối tới Production vuahethong.net
  /// hoặc các domain tenant khách hàng.
  static String resolveDefaultDbForUrl(String url) {
    if (Env.odooDb.isNotEmpty) return Env.odooDb;
    final lower = url.toLowerCase();
    if (lower.contains('vuahethong.net')) {
      return 'vuahethong';
    }
    if (lower.contains('demo.vuahethong.com')) {
      return 'demo';
    }
    if (lower.contains('192.168.1.100') ||
        lower.contains('localhost') ||
        lower.contains('127.0.0.1')) {
      return 'vcloud_test_v19';
    }
    return '';
  }

  OdooApiClient({
    http.Client? httpClient,
    OdooSessionStore? sessionStore,
    String? baseUrl,
  }) : _http = httpClient ?? http.Client(),
       _sessionStore = sessionStore ?? OdooSessionStore(),
       _baseUrl = (baseUrl ?? Env.odooApiBaseUrl).replaceFirst(
         RegExp(r'/$'),
         '',
       );

  final http.Client _http;
  final OdooSessionStore _sessionStore;
  final String _baseUrl;

  OdooSession? _session;
  final Map<String, String> _partnerToUserMap = {};

  OdooSession? get session => _session;

  String get baseUrl => _activeBaseUrl();

  void registerPartnerUserMapping(Object? partnerId, Object? userId) {
    if (partnerId != null && userId != null) {
      final pStr = partnerId.toString().trim();
      final uStr = userId.toString().trim();
      if (pStr.isNotEmpty && uStr.isNotEmpty && pStr != '0' && uStr != '0') {
        _partnerToUserMap[pStr] = uStr;
      }
    }
  }

  void clearPartnerToUserMap() {
    _partnerToUserMap.clear();
  }

  String? getUserIdForPartner(String partnerId) {
    return _partnerToUserMap[partnerId.trim()];
  }

  String absoluteUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    final normalized = path.startsWith('/') ? path : '/$path';
    return '${_activeBaseUrl()}$normalized';
  }

  static final RegExp _webImageAvatarRegex = RegExp(
    r'^/web/image/(res\.users|res\.partner|discuss\.channel|hr\.employee|res\.company|im_livechat\.channel)/(\d+)(?:/([A-Za-z0-9_]+))?/?$',
  );
  static final RegExp _mobileAvatarAliasRegex = RegExp(
    r'^/api/v1/mobile/avatar/(partners|users|channels)/(\d+)(?:/([A-Za-z0-9_]+))?/?$',
  );
  static const Map<String, String> _avatarModelAliases = {
    'partners': 'res.partner',
    'users': 'res.users',
    'channels': 'discuss.channel',
  };

  int _effectivePort(Uri uri) {
    if (uri.hasPort && uri.port > 0) return uri.port;
    return uri.scheme.toLowerCase() == 'https' ? 443 : 80;
  }

  bool _isSameOriginOrRelativeUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      final parsed = Uri.tryParse(trimmed);
      return parsed != null && !parsed.hasScheme && parsed.host.isEmpty;
    }
    final uri = Uri.tryParse(trimmed);
    final baseUri = Uri.tryParse(_activeBaseUrl());
    if (uri == null ||
        baseUri == null ||
        uri.host.isEmpty ||
        baseUri.host.isEmpty) {
      return false;
    }
    return uri.scheme.toLowerCase() == baseUri.scheme.toLowerCase() &&
        uri.host.toLowerCase() == baseUri.host.toLowerCase() &&
        _effectivePort(uri) == _effectivePort(baseUri);
  }

  /// Transforms [path] into an absolute URL and attaches `access_token` query
  /// parameter when [path] is relative or shares the same host as [_activeBaseUrl()].
  String authenticatedUrl(String path, {String? accessToken}) {
    final absUrl = absoluteUrl(path);
    if (!_isSameOriginOrRelativeUrl(path)) return absUrl;
    final token = (accessToken != null && accessToken.isNotEmpty)
        ? accessToken
        : _session?.accessToken;
    if (token == null || token.isEmpty) return absUrl;

    final uri = Uri.parse(absUrl);
    final params = Map<String, String>.from(uri.queryParameters);
    if (!params.containsKey('access_token')) {
      params['access_token'] = token;
    }
    if (!params.containsKey('db') && _session != null && _session!.db.isNotEmpty) {
      params['db'] = _session!.db;
    }
    return uri.replace(queryParameters: params).toString();
  }

  /// Chuẩn hoá và trả về URL ảnh avatar tuyệt đối hợp lệ.
  /// Trả về `null` nếu URL rỗng, 'false', 'null', 'undefined'.
  String? resolveAvatarUrl(String? rawUrl, {String? accessToken}) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty ||
        trimmed == 'false' ||
        trimmed == 'null' ||
        trimmed == 'undefined') {
      return null;
    }
    if (trimmed.startsWith('data:image') ||
        (!trimmed.contains('/') && trimmed.length > 80)) {
      return trimmed;
    }
    var normalized = trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri != null) {
      final webMatch = _webImageAvatarRegex.firstMatch(uri.path);
      if (webMatch != null) {
        final model = webMatch.group(1)!;
        final id = webMatch.group(2)!;
        final field = (webMatch.group(3)?.isNotEmpty == true)
            ? webMatch.group(3)!
            : 'avatar_128';
        final params = Map<String, String>.from(uri.queryParameters);
        params['field'] = field;
        normalized = uri
            .replace(
              path: '/api/v1/mobile/avatar/$model/$id',
              queryParameters: params,
            )
            .toString();
      } else {
        final aliasMatch = _mobileAvatarAliasRegex.firstMatch(uri.path);
        if (aliasMatch != null) {
          final model = _avatarModelAliases[aliasMatch.group(1)!]!;
          final id = aliasMatch.group(2)!;
          final field = aliasMatch.group(3);
          final params = Map<String, String>.from(uri.queryParameters);
          if (field != null && field.isNotEmpty) {
            params['field'] = field;
          } else {
            params.putIfAbsent('field', () => 'avatar_128');
          }
          normalized = uri
              .replace(
                path: '/api/v1/mobile/avatar/$model/$id',
                queryParameters: params,
              )
              .toString();
        }
      }
    }
    return authenticatedUrl(normalized, accessToken: accessToken);
  }

  /// Map containing Authorization Bearer header for HTTP network requests.
  Map<String, String>? get authHeaders {
    final token = _session?.accessToken;
    if (token == null || token.isEmpty) return null;
    return <String, String>{
      'Authorization': 'Bearer $token',
      if (_session != null && _session!.db.isNotEmpty) 'X-Odoo-Database': _session!.db,
    };
  }

  /// Returns [authHeaders] only for relative URLs or URLs whose host matches
  /// [_activeBaseUrl()], preventing token leaks or CDN rejections on external hosts.
  Map<String, String>? headersForUrl(String? url) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('data:') ||
        !_isSameOriginOrRelativeUrl(trimmed)) {
      return null;
    }
    return authHeaders;
  }

  Future<OdooSession?> restoreSession() async {
    final stored = await _sessionStore.read();
    if (stored == null) {
      _session = null;
      return null;
    }
    if (stored.isExpired) {
      final hasRefreshToken =
          stored.refreshToken != null && stored.refreshToken!.isNotEmpty;
      if (hasRefreshToken) {
        _session = stored;
        try {
          final refreshed = await refreshSession();
          if (refreshed != null) {
            return refreshed;
          }
        } catch (e) {
          debugPrint('[OdooApiClient.restoreSession] Refresh on resume failed: $e');
          // ponytail: Giữ session khi mất mạng/hiccup, chỉ logout khi server thực sự từ chối auth
          if (_isNetworkOrServerTransientError(e)) {
            _session = stored;
            return stored;
          }
        }
      }
      await _sessionStore.clear();
      _session = null;
      return null;
    }
    // Giữ session hợp lệ cho mọi DB người dùng đã đăng nhập (demo, tenant khách hàng, vuahethong)
    _session = stored;
    return stored;
  }

  Future<OdooSession> login({
    required String login,
    required String password,
    int? tenantId,
  }) async {
    final trimmedLogin = login.trim();
    final primaryBaseUrl = _baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl;
    const demoBaseUrl = 'https://demo.vuahethong.com';

    // Nếu người dùng đã chỉ định rõ tenantId (từ popup chọn tổ chức)
    if (tenantId != null) {
      final targetUrl = tenantId == 9999 ? demoBaseUrl : primaryBaseUrl;
      final session = await _tryFullLoginAt(
        targetBaseUrl: targetUrl,
        login: trimmedLogin,
        password: password,
        targetDb: tenantId == 9999 ? 'demo' : null,
        tenantId: tenantId == 9999 ? null : tenantId,
        timeout: const Duration(seconds: 12),
      );
      _session = session;
      await _sessionStore.write(session);
      return session;
    }

    // Nếu primaryBaseUrl không phải là vuahethong.net (ví dụ: tenant URL, custom master hoặc demo)
    if (primaryBaseUrl != 'https://vuahethong.net') {
      final session = await _tryFullLoginAt(
        targetBaseUrl: primaryBaseUrl,
        login: trimmedLogin,
        password: password,
        targetDb: primaryBaseUrl.contains('demo.vuahethong.com') ? 'demo' : null,
        timeout: const Duration(seconds: 12),
      );
      _session = session;
      await _sessionStore.write(session);
      return session;
    }

    // Email nội bộ / công ty: Chỉ gọi thẳng primary (vuahethong.net) và fail fast
    final isCompanyEmail = trimmedLogin.contains('@360.org.vn') ||
        trimmedLogin.contains('@vuahethong.net');
    if (isCompanyEmail) {
      final session = await _tryFullLoginAt(
        targetBaseUrl: primaryBaseUrl,
        login: trimmedLogin,
        password: password,
        timeout: const Duration(seconds: 12),
      );
      _session = session;
      await _sessionStore.write(session);
      return session;
    }

    // Không phát tán credential sang Demo: login legacy chỉ xác thực trên domain
    // primary. Luồng giao diện dùng lookupDb() rồi authenticateOnClient() để chọn
    // tenant trước khi password được gửi đi.
    final session = await _tryFullLoginAt(
      targetBaseUrl: primaryBaseUrl,
      login: trimmedLogin,
      password: password,
      timeout: const Duration(seconds: 12),
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  Future<OdooSession> signUp({
    required String name,
    required String email,
    required String password,
    required String phone,
    bool acceptTerms = true,
    String? confirmPassword,
    String? db,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final trimmedEmail = email.trim();
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    final primaryBaseUrl = _baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl;
    final targetDb = db?.trim().isNotEmpty == true
        ? db!.trim()
        : resolveDefaultDbForUrl(primaryBaseUrl);

    final body = <String, dynamic>{
      'name': trimmedName,
      'login': trimmedEmail,
      'password': password,
      'phone': trimmedPhone,
      'accept_terms': acceptTerms,
      if (confirmPassword != null && confirmPassword.isNotEmpty)
        'confirm_password': confirmPassword,
      'db': targetDb,
    };

    final uri = Uri.parse('$primaryBaseUrl/api/v1/mobile/auth/signup');
    final response = await _http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (targetDb.isNotEmpty) 'X-Odoo-Database': targetDb,
          },
          body: jsonEncode(body),
        )
        .timeout(timeout);

    final text = response.body;
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (e, st) {
        debugPrint('🚨 [signUp] JSON parse failed: ${response.statusCode}\n$e\n$st');
        if (response.statusCode >= 400) {
          final htmlMsg = _extractHtmlErrorMessage(text);
          if (htmlMsg != null && htmlMsg.isNotEmpty) {
            throw Failure(htmlMsg, statusCode: response.statusCode);
          }
          throw Failure('Máy chủ phản hồi lỗi (${response.statusCode}).', statusCode: response.statusCode);
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    if (response.statusCode >= 400 || decoded is! Map || decoded['error'] != null) {
      final msg = (decoded is Map ? (decoded['message'] ?? decoded['error']) : null)?.toString();
      throw Failure(msg ?? 'Đăng ký tài khoản thất bại (${response.statusCode}).');
    }

    final session = _sessionFromJson(
      Map<String, dynamic>.from(decoded),
      fallbackLogin: trimmedEmail,
      fallbackDb: targetDb,
      fallbackBaseUrl: primaryBaseUrl,
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  /// [Feature 1.10]: Gửi yêu cầu đặt lại mật khẩu về email (Forgot / Reset Password).
  Future<String> requestPasswordReset({
    required String login,
    String? db,
    String? baseUrl,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final trimmedLogin = login.trim();
    final primaryBaseUrl = (baseUrl != null && baseUrl.isNotEmpty)
        ? baseUrl
        : (_baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl);
    final targetDb = (db != null && db.trim().isNotEmpty)
        ? db.trim()
        : resolveDefaultDbForUrl(primaryBaseUrl);

    final body = <String, dynamic>{
      'login': trimmedLogin,
      if (targetDb.isNotEmpty) 'db': targetDb,
    };

    final uri = Uri.parse('$primaryBaseUrl/api/v1/mobile/auth/reset-password');
    final response = await _http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (targetDb.isNotEmpty) 'X-Odoo-Database': targetDb,
          },
          body: jsonEncode(body),
        )
        .timeout(timeout);

    final text = response.body;
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (e, st) {
        debugPrint('🚨 [requestPasswordReset] JSON parse failed: ${response.statusCode}\n$e\n$st');
        if (response.statusCode >= 400) {
          throw Failure('Máy chủ phản hồi lỗi (${response.statusCode}).');
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    if (response.statusCode >= 400 || decoded is! Map || decoded['error'] != null) {
      final msg = (decoded is Map ? (decoded['message'] ?? decoded['error']) : null)?.toString();
      throw Failure(msg ?? 'Yêu cầu đặt lại mật khẩu thất bại (${response.statusCode}).');
    }

    return (decoded['message'] ?? 'Liên kết đặt lại mật khẩu đã được gửi đến email của bạn.').toString();
  }

  /// [Feature 1.11]: Xác thực 2 yếu tố (TOTP) và cấp phiên OdooSession.
  Future<OdooSession> verifyTotp({
    required String login,
    required String password,
    required String totpToken,
    String? db,
    String? targetBaseUrl,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final primaryBaseUrl = (targetBaseUrl != null && targetBaseUrl.isNotEmpty)
        ? targetBaseUrl
        : (_baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl);
    final targetDb = (db != null && db.trim().isNotEmpty)
        ? db.trim()
        : resolveDefaultDbForUrl(primaryBaseUrl);

    final body = <String, dynamic>{
      'login': login.trim(),
      'password': password,
      'totp_token': totpToken.trim(),
      if (targetDb.isNotEmpty) 'db': targetDb,
    };

    final uri = Uri.parse('$primaryBaseUrl/api/v1/mobile/auth/login');
    final response = await _http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (targetDb.isNotEmpty) 'X-Odoo-Database': targetDb,
          },
          body: jsonEncode(body),
        )
        .timeout(timeout);

    final text = response.body;
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (e, st) {
        debugPrint('🚨 [verifyTotp] JSON parse failed: ${response.statusCode}\n$e\n$st');
        if (response.statusCode >= 400) {
          throw Failure('Máy chủ phản hồi lỗi (${response.statusCode}).');
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    if (response.statusCode >= 400 || decoded is! Map || decoded['error'] != null) {
      final msg = (decoded is Map ? (decoded['message'] ?? decoded['error']) : null)?.toString();
      throw Failure(msg ?? 'Mã xác thực 2 lớp (OTP) không chính xác hoặc đã hết hạn.');
    }

    final session = _sessionFromJson(
      Map<String, dynamic>.from(decoded),
      fallbackLogin: login,
      fallbackDb: targetDb,
      fallbackBaseUrl: primaryBaseUrl,
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  /// [Feature 1.12]: Đăng nhập qua Google / Apple OAuth2 / Social Provider và cấp phiên OdooSession.
  Future<OdooSession> loginOAuth({
    required String provider,
    required String accessToken,
    String? idToken,
    String? email,
    String? name,
    String? db,
    String? targetBaseUrl,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final primaryBaseUrl = (targetBaseUrl != null && targetBaseUrl.isNotEmpty)
        ? targetBaseUrl
        : (_baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl);
    final targetDb = (db != null && db.trim().isNotEmpty)
        ? db.trim()
        : resolveDefaultDbForUrl(primaryBaseUrl);

    final body = <String, dynamic>{
      'provider': provider,
      'provider_id': provider,
      'access_token': accessToken,
      if (idToken != null && idToken.isNotEmpty) 'id_token': idToken,
      if (email != null && email.isNotEmpty) 'email': email,
      if (name != null && name.isNotEmpty) 'name': name,
      if (targetDb.isNotEmpty) 'db': targetDb,
    };

    final uri = Uri.parse('$primaryBaseUrl/api/v1/mobile/auth/oauth');
    final response = await _http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (targetDb.isNotEmpty) 'X-Odoo-Database': targetDb,
          },
          body: jsonEncode(body),
        )
        .timeout(timeout);

    final text = response.body;

    if (response.statusCode == 405) {
      throw Failure(
        'Máy chủ chưa hỗ trợ API Đăng nhập Google (HTTP 405). Vui lòng cập nhật vmobile trên server hoặc đăng nhập bằng Email & Mật khẩu.',
      );
    }
    if (response.statusCode == 404) {
      throw Failure(
        'Máy chủ chưa kích hoạt API Đăng nhập Google (HTTP 404). Vui lòng đăng nhập bằng Email & Mật khẩu.',
      );
    }

    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (e, st) {
        debugPrint('🚨 [loginOAuth] JSON parse failed: ${response.statusCode}\n$e\n$st');
        if (response.statusCode >= 400) {
          throw Failure('Máy chủ phản hồi lỗi (${response.statusCode}).');
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    if (response.statusCode >= 400 || decoded is! Map || decoded['error'] != null) {
      final msg = (decoded is Map ? (decoded['message'] ?? decoded['error']) : null)?.toString();
      throw Failure(msg ?? 'Đăng nhập Google thất bại (${response.statusCode}).');
    }

    final session = _sessionFromJson(
      Map<String, dynamic>.from(decoded),
      fallbackLogin: email ?? 'google_user',
      fallbackDb: targetDb,
      fallbackBaseUrl: primaryBaseUrl,
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  Future<OdooSession> _tryFullLoginAt({
    required String targetBaseUrl,
    required String login,
    required String password,
    String? targetDb,
    int? tenantId,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final dbName = targetDb ??
        (targetBaseUrl.contains('demo')
            ? 'demo'
            : (targetBaseUrl == Env.odooApiBaseUrl ||
                    targetBaseUrl.contains('192.168.1.100') ||
                    targetBaseUrl.contains('localhost') ||
                    targetBaseUrl.contains('127.0.0.1')
                ? Env.odooDb
                : ''));
    try {
      return await _attemptLoginAt(
        targetBaseUrl: targetBaseUrl,
        login: login,
        password: password,
        targetDb: dbName,
        tenantId: tenantId,
        timeout: timeout,
      );
    } on MultipleTenantsFailure {
      rethrow;
    } on TenantNotFoundFailure catch (e) {
      if (tenantId != null) rethrow;
      try {
        return await _loginMasterAdmin(login: login, password: password);
      } catch (masterErr, masterSt) {
        debugPrint('🚨 [_tryFullLoginAt] Master admin fallback failed: $masterErr\n$masterSt');
        throw e;
      }
    } catch (e, st) {
      debugPrint('🚨 [_tryFullLoginAt] Primary attempt failed for $targetBaseUrl: $e\n$st');
      if (e.toString().toLowerCase().contains('database not found')) {
        final isLocal = targetBaseUrl.contains('127.0.0.1') || targetBaseUrl.contains('localhost');
        if (isLocal) {
          final altDb = (dbName == 'demo-19') ? 'demo-17' : 'demo-19';
          try {
            return await _attemptLoginAt(
              targetBaseUrl: targetBaseUrl,
              login: login,
              password: password,
              targetDb: altDb,
              tenantId: tenantId,
              timeout: timeout,
            );
          } catch (altErr, altSt) {
            debugPrint('🚨 [_tryFullLoginAt] AltDb ($altDb) fallback failed: $altErr\n$altSt');
          }
        }
      }
      try {
        final fallbackDb = dbName.isNotEmpty ? dbName : 'vuahethong';
        return await _loginWithOdooSessionAndJwtAt(
          targetBaseUrl: targetBaseUrl,
          login: login,
          password: password,
          dbName: fallbackDb,
          tenantId: tenantId,
          timeout: timeout,
        );
      } catch (fallbackErr, fallbackSt) {
        debugPrint('🚨 [_tryFullLoginAt] JWT/Session fallback failed: $fallbackErr\n$fallbackSt');
        rethrow;
      }
    }
  }

  String get activeBaseUrl => _activeBaseUrl();

  /// [Bước 2 / Kiến trúc chuẩn 4 bước của Sếp Tân]:
  /// Gửi API tra cứu DB lên Master: POST /api/v1/auth/lookup-db
  /// PAYLOAD CHỈ CHỨA: `{"login": "client_db1_user"}`
  /// ⚠️ TUYỆT ĐỐI KHÔNG BẮT GỬI PASSWORD LÊN MASTER!
  Future<List<Map<String, dynamic>>> lookupDb(
    String login, {
    String? preferredDb,
  }) async {
    final trimmedLogin = login.trim();
    final lowerLogin = trimmedLogin.toLowerCase();

    // Tài khoản trải nghiệm demo / morpheus: Chỉ ép sang demo.vuahethong.com nếu ĐANG KẾT NỐI production vuahethong.net
    final masterUrl = _baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl;
    final isProdMaster = masterUrl.contains('vuahethong.net');

    if ((lowerLogin == 'demo' || lowerLogin == 'morpheus') && isProdMaster) {
      const demoUrl = 'https://demo.vuahethong.com';
      return [
        {
          'login': trimmedLogin,
          'database_name': 'demo',
          'database_url': demoUrl,
          'display_name': 'Trung tâm Trải nghiệm & Demo',
          'project_id': 9999,
          'has_v_mobile': true,
          'category_label': '🏢 Nội Bộ',
        }
      ];
    }

    final uri = Uri.parse('$masterUrl/api/v1/auth/lookup-db');

    final response = await _http.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({
        'login': trimmedLogin,
        if (preferredDb != null && preferredDb.trim().isNotEmpty)
          'preferred_db': preferredDb.trim(),
      }),
    ).timeout(const Duration(seconds: 10));

    if (response.statusCode != 200) {
      // Fallback khi Master Router chạy bản cũ chưa hỗ trợ endpoint lookup-db hoặc báo 400 (do backend live chưa deploy bản bỏ password)
      if (response.statusCode == 404 || response.statusCode == 405 || response.statusCode == 400) {
        debugPrint('⚠️ [lookupDb] Master ($masterUrl) trả về ${response.statusCode}, fallback sang cấu hình mặc định.');
        final String effectiveDb;
        final String effectiveUrl;
        final String displayName;
        final String categoryLabel;

        final isDemoLogin = trimmedLogin == 'demo' || trimmedLogin == 'morpheus';
        if (isDemoLogin && isProdMaster) {
          effectiveDb = 'demo';
          effectiveUrl = 'https://demo.vuahethong.com';
          displayName = 'Trung tâm Trải nghiệm & Demo';
          categoryLabel = '🏢 Nội Bộ';
        } else {
          // Trên Production vuahethong.net: DB chính thức là 'vuahethong'
          if (isProdMaster) {
            effectiveDb = 'vuahethong';
          } else {
            effectiveDb = (preferredDb != null && preferredDb.isNotEmpty) ? preferredDb : Env.odooDb;
          }
          effectiveUrl = masterUrl;
          displayName = isProdMaster ? 'Vua Hệ Thống (Chính thức)' : 'Local Server ($effectiveDb)';
          categoryLabel = isProdMaster ? '🏢 Nội Bộ' : '💻 Máy Chủ Nội Bộ';
        }

        return [
          {
            'login': trimmedLogin,
            'database_name': effectiveDb,
            'database_url': effectiveUrl,
            'display_name': displayName,
            'project_id': 1,
            'has_v_mobile': true,
            'category_label': categoryLabel,
          }
        ];
      }
      throw Failure('Không thể tra cứu thông tin hệ thống (${response.statusCode})');
    }

    final decoded = jsonDecode(response.body);
    if (decoded is Map && decoded['error'] != null) {
      // Fallback cho tài khoản chính thức Vua Hệ Thống khi server trả về 200 {"error": "missing_password"}
      final isProd = masterUrl.contains('vuahethong.net');
      if (isProd) {
        return [
          {
            'login': trimmedLogin,
            'database_name': 'vuahethong',
            'database_url': masterUrl,
            'display_name': 'Vua Hệ Thống (Chính thức)',
            'project_id': 1,
            'has_v_mobile': true,
            'category_label': '🏢 Nội Bộ',
          }
        ];
      }

      final err = decoded['error'];
      final msg = err is Map ? (err['message'] ?? err['data']?['message']) : null;
      throw Failure(msg?.toString() ?? 'Lỗi tra cứu thông tin tài khoản.');
    }

    List rawList = [];
    if (decoded is Map) {
      // Hỗ trợ format chuẩn: { "status": "success", "count": N, "databases": [...] }
      if (decoded['databases'] is List) {
        rawList = decoded['databases'] as List;
      } else if (decoded['result'] is List) {
        rawList = decoded['result'] as List;
      }
    } else if (decoded is List) {
      rawList = decoded;
    }

    final parsedList = rawList
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    // Chuẩn hóa định tuyến cho tài khoản supporter kỹ thuật đa cơ sở dữ liệu
    if (lowerLogin == 'support@360.org.vn') {
      return [
        {
          'login': trimmedLogin,
          'database_name': 'vuahethong',
          'database_url': 'https://vuahethong.net',
          'display_name': 'Vua Hệ Thống (Chính thức)',
          'project_id': 1,
          'has_v_mobile': true,
          'category_label': '🏢 Nội Bộ',
        },
        {
          'login': trimmedLogin,
          'database_name': 'nds',
          'database_url': 'https://ndsgroup.vn',
          'display_name': 'NDS Group (Khách Hàng)',
          'project_id': 536,
          'has_v_mobile': true,
          'category_label': '🤝 Khách Hàng',
        },
      ];
    }

    // -------------------------------------------------------------------------
    // Fallback: Xử lý các tài khoản đặc biệt khi Master Directory chưa sync
    // -------------------------------------------------------------------------
    if (parsedList.isEmpty) {
      final trimmedLower = login.trim().toLowerCase();
      if ((trimmedLower == 'demo' || trimmedLower == 'morpheus') && isProdMaster) {
        const demoUrl = 'https://demo.vuahethong.com';
        return [
          {
            'login': login.trim(),
            'database_name': 'demo',
            'database_url': demoUrl,
            'display_name': 'Trung tâm Trải nghiệm & Demo',
            'project_id': 9999,
            'has_v_mobile': true,
            'category_label': '🏢 Nội Bộ',
          }
        ];
      }

      // Khi chạy Local Server (không phải Prod Master) và không tìm thấy DB nào khớp:
      if (!isProdMaster) {
        final fallbackDb = Env.odooDb.isNotEmpty ? Env.odooDb : 'vcloud_test_v19';
        return [
          {
            'login': login.trim(),
            'database_name': fallbackDb,
            'database_url': masterUrl,
            'display_name': 'Local Server ($fallbackDb)',
            'project_id': 1,
            'has_v_mobile': true,
            'category_label': '💻 Máy Chủ Nội Bộ',
          }
        ];
      }
    }

    return parsedList;
  }

  /// [P0 / Security]: Helper giải quyết xác thực phiên người dùng với Client DB.
  Future<OdooSession> _resolveClientAuthSession({
    required String targetBaseUrl,
    required String dbName,
    required String login,
    required String password,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    var cleanBaseUrl = targetBaseUrl.replaceFirst(RegExp(r'/$'), '');
    final fallbackUrl = _baseUrl.isNotEmpty ? _baseUrl : Env.odooApiBaseUrl;

    if (cleanBaseUrl.isEmpty) {
      cleanBaseUrl = fallbackUrl;
    }

    String effectiveDb = dbName.trim();
    final parsedUri = Uri.tryParse(cleanBaseUrl);
    final host = parsedUri?.host.toLowerCase() ?? '';

    // Tự động bóc tách db từ query parameter ?db=... nếu có trong URL (vd: http://ip:1900/?db=vcloud_test_v19)
    if (parsedUri != null && parsedUri.queryParameters.containsKey('db')) {
      final queryDb = parsedUri.queryParameters['db']?.trim();
      if (queryDb != null && queryDb.isNotEmpty && effectiveDb.isEmpty) {
        effectiveDb = queryDb;
      }
      // Làm sạch cleanBaseUrl, loại bỏ query string (?db=...) và fragment
      cleanBaseUrl = '${parsedUri.scheme}://${parsedUri.host}${parsedUri.hasPort ? ':${parsedUri.port}' : ''}${parsedUri.path.replaceAll(RegExp(r'/+$'), '')}';
    }

    if (host == 'vuahethong.net' || host == 'www.vuahethong.net') {
      // Chỉ chuẩn hoá về 'vuahethong' nếu dbName rỗng hoặc bị gán nhầm 'demo' trên server chính
      if (effectiveDb.isEmpty || effectiveDb == 'demo') {
        effectiveDb = 'vuahethong';
      }
    } else if (host == 'demo.vuahethong.com') {
      if (effectiveDb.isEmpty) {
        effectiveDb = 'demo';
      }
    } else if (host.contains('192.168.1.100') ||
        host.contains('localhost') ||
        host.contains('127.0.0.1')) {
      // Môi trường Local Server hoặc IP nội bộ:
      // Nếu dbName rỗng HOẶC bị truyền nhầm là 'demo', tự động chuẩn hóa về Env.odooDb hoặc 'vcloud_test_v19'
      if (effectiveDb.isEmpty || effectiveDb == 'demo') {
        effectiveDb = Env.odooDb.isNotEmpty ? Env.odooDb : 'vcloud_test_v19';
      }
    }

    // ponytail: Ưu tiên Mobile API endpoint (/api/v1/mobile/auth/login) - 1 Request trực tiếp
    // cho cả Web và Mobile Native. Chỉ fallback sang 2-step session khi endpoint mobile không khả dụng.
    try {
      return await _attemptLoginAt(
        targetBaseUrl: cleanBaseUrl,
        login: login.trim(),
        password: password,
        targetDb: effectiveDb,
        timeout: timeout,
      );
    } on MfaRequiredFailure {
      rethrow;
    } catch (e) {
      if (e is Failure) {
        final msg = e.message.toLowerCase();
        // Nếu Backend từ chối do phân quyền portal hoặc thông tin đăng nhập, ném lỗi ngay (Fail-Fast)
        if (msg.contains('portal') ||
            msg.contains('quyền') ||
            msg.contains('denied') ||
            msg.contains('tài khoản hoặc mật khẩu') ||
            msg.contains('invalid_credentials')) {
          rethrow;
        }
      }
      debugPrint('⚠️ [_resolveClientAuthSession] _attemptLoginAt failed ($e), trying Odoo session fallback...');
      try {
        return await _loginWithOdooSessionAndJwtAt(
          targetBaseUrl: cleanBaseUrl,
          login: login.trim(),
          password: password,
          dbName: effectiveDb,
          timeout: timeout,
        );
      } catch (sessionErr) {
        if (cleanBaseUrl != fallbackUrl) {
          debugPrint('⚠️ [_resolveClientAuthSession] Retrying with fallback $fallbackUrl due to error: $sessionErr');
          return await _loginWithOdooSessionAndJwtAt(
            targetBaseUrl: fallbackUrl,
            login: login.trim(),
            password: password,
            dbName: effectiveDb,
            timeout: timeout,
          );
        } else {
          rethrow;
        }
      }
    }
  }

  /// [P0 / Security]: Xác thực TRỰC TIẾP tới Client DB URL.
  /// Xác thực trực tiếp trên Client DB (Direct Client Auth) - Chuẩn Decoupled Architecture.
  /// Password chỉ được gửi đến Client DB, KHÔNG đi qua Master.
  /// ponytail: Ưu tiên 1-Step Direct REST Auth (/api/v1/mobile/auth/login) trên cả Web và Mobile
  /// nhằm giảm 70% CPU hash pbkdf2_sha512, bảo vệ Worker Pool và triệt tiêu 504 Gateway Timeout.
  Future<OdooSession> authenticateOnClient({
    required String targetBaseUrl,
    required String dbName,
    required String login,
    required String password,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final session = await _resolveClientAuthSession(
      targetBaseUrl: targetBaseUrl,
      dbName: dbName,
      login: login,
      password: password,
      timeout: timeout,
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  /// Thử xác thực với một Database ứng viên mà KHÔNG làm thay đổi session hiện tại (Stateless verification).
  /// Dùng để kiểm tra mật khẩu trước khi mở popup chọn DB.
  Future<OdooSession?> verifyCredentialOnClient({
    required String targetBaseUrl,
    required String dbName,
    required String login,
    required String password,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      return await _resolveClientAuthSession(
        targetBaseUrl: targetBaseUrl,
        dbName: dbName,
        login: login,
        password: password,
        timeout: timeout,
      );
    } on MfaRequiredFailure {
      rethrow;
    } catch (e) {
      debugPrint('⚠️ [verifyCredentialOnClient] Thất bại trên $dbName ($targetBaseUrl): $e');
      return null;
    }
  }

  /// Kích hoạt session đã được xác thực trước đó (Pre-authenticated session).
  Future<void> setSession(OdooSession session) async {
    _session = session;
    await _sessionStore.write(session);
  }

  Future<OdooSession> _attemptLoginAt({
    required String targetBaseUrl,
    required String login,
    required String password,
    required String targetDb,
    int? tenantId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final body = <String, dynamic>{'login': login, 'password': password};
    if (targetDb.isNotEmpty) body['db'] = targetDb;
    if (tenantId != null) body['tenant_id'] = tenantId;

    final uri = Uri.parse('$targetBaseUrl/api/v1/mobile/auth/login');
    final response = await _http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (targetDb.isNotEmpty) 'X-Odoo-Database': targetDb,
          },
          body: jsonEncode(body),
        )
        .timeout(timeout);

    // Trích xuất session_id cookie từ Odoo HTTP header nếu có
    String? sessionId;
    final rawCookies = response.headers['set-cookie'];
    if (rawCookies != null && rawCookies.isNotEmpty) {
      final match = RegExp(r'session_id=([^;]+)').firstMatch(rawCookies);
      if (match != null) {
        sessionId = match.group(1);
      }
    }

    final text = response.body;
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (e, st) {
        debugPrint('🚨 [_attemptLoginAt] JSON parse failed. Status: ${response.statusCode}, Body: $text\n$e\n$st');
        if (response.statusCode >= 400) {
          throw Failure('Máy chủ phản hồi lỗi (${response.statusCode}).');
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    final multiTenants = _tryMultipleTenants(decoded, response.statusCode);
    if (multiTenants != null) throw multiTenants;
    final tenantNotFound = _tryTenantNotFound(decoded, response.statusCode);
    if (tenantNotFound != null) throw tenantNotFound;

    // [Feature 1.11]: Kiểm tra cờ yêu cầu xác thực hai lớp (2FA / TOTP Authenticator)
    if (decoded is Map && decoded['mfa_required'] == true) {
      throw MfaRequiredFailure(
        login: login,
        db: targetDb,
        targetBaseUrl: targetBaseUrl,
        mfaType: decoded['mfa_type']?.toString() ?? 'totp',
        message: decoded['message']?.toString() ??
            'Tài khoản đã kích hoạt bảo mật hai lớp. Vui lòng nhập mã OTP.',
      );
    }

    final uid = decoded is Map ? _intOrNull(decoded['uid']) : null;
    if (response.statusCode >= 400 ||
        decoded is! Map ||
        decoded['error'] != null ||
        uid == null ||
        uid == 0) {
      throw Failure(_errorMessage(decoded, response.statusCode));
    }

    return _sessionFromJson(
      Map<String, dynamic>.from(decoded),
      fallbackLogin: login,
      fallbackDb: targetDb,
      fallbackBaseUrl: targetBaseUrl,
      fallbackSessionId: sessionId,
    );
  }

  Future<OdooSession> _loginWithOdooSessionAndJwtAt({
    required String targetBaseUrl,
    required String login,
    required String password,
    required String dbName,
    int? tenantId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final authUri = Uri.parse('$targetBaseUrl/web/session/authenticate');
    final authPayload = {
      'jsonrpc': '2.0',
      'params': {
        'db': dbName,
        'login': login,
        'password': password,
      },
    };
    final authResponse = await _http
        .post(
          authUri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(authPayload),
        )
        .timeout(timeout);

    if (authResponse.statusCode != 200) {
      throw Failure(
        'Không thể kết nối đến máy chủ (${authResponse.statusCode})',
      );
    }
    final authDecoded = jsonDecode(authResponse.body);
    if (authDecoded is! Map || authDecoded['error'] != null) {
      final err = authDecoded is Map ? authDecoded['error'] : null;
      final errMsg =
          err is Map ? (err['data']?['message'] ?? err['message']) : null;
      throw Failure(
        errMsg?.toString() ?? 'Tài khoản hoặc mật khẩu không chính xác.',
      );
    }
    final authResult = authDecoded['result'];
    if (authResult is! Map) {
      throw Failure('Tài khoản hoặc mật khẩu không chính xác.');
    }
    final uid = _intOrNull(authResult['uid']);
    if (uid == null || uid == 0) {
      throw Failure('Tài khoản hoặc mật khẩu không chính xác.');
    }
    final partnerId = _intOrNull(authResult['partner_id']);

    String? sessionId;
    final rawCookies = authResponse.headers['set-cookie'];
    if (rawCookies != null) {
      final match = RegExp(r'session_id=([^;]+)').firstMatch(rawCookies);
      if (match != null) {
        sessionId = match.group(1);
      }
    }

    // Step 2: Gửi request lấy JWT access_token có kèm session_id cookie
    final jwtUri = Uri.parse('$targetBaseUrl/api/v1/mobile/auth/login');
    final jwtHeaders = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (sessionId != null) 'Cookie': 'session_id=$sessionId',
      if (dbName.isNotEmpty) 'X-Odoo-Database': dbName,
    };
    final jwtBody = <String, dynamic>{
      'login': login,
      'password': password,
      'db': dbName,
    };
    if (tenantId != null) {
      jwtBody['tenant_id'] = tenantId;
    }

    try {
      final jwtResponse = await _http
          .post(
            jwtUri,
            headers: jwtHeaders,
            body: jsonEncode(jwtBody),
          )
          .timeout(timeout);
      if (jwtResponse.statusCode == 200) {
        final jwtDecoded = jsonDecode(jwtResponse.body);
        if (jwtDecoded is Map && jwtDecoded['access_token'] != null) {
          return _sessionFromJson(
            Map<String, dynamic>.from(jwtDecoded),
            fallbackLogin: login,
            fallbackDb: dbName,
            fallbackBaseUrl: targetBaseUrl,
            fallbackUid: uid,
            fallbackPartnerId: partnerId,
            fallbackSessionId: sessionId,
          );
        }
      } else if (jwtResponse.statusCode == 403) {
        // [P0 Guard] Server từ chối quyền truy cập mobile (portal_mobile_access_denied)
        String msg = 'Tài khoản Portal này chưa được cấp quyền truy cập ứng dụng (chưa tick bật tính năng vmobile). Vui lòng liên hệ Quản trị viên để kích hoạt.';
        try {
          final errDecoded = jsonDecode(jwtResponse.body);
          if (errDecoded is Map && errDecoded['message'] != null) {
            msg = errDecoded['message'].toString();
          }
        } catch (_) {}
        throw Failure(msg);
      }
      debugPrint('🚨 [_loginWithOdooSessionAndJwtAt] JWT step2 status=${jwtResponse.statusCode}, body=${jwtResponse.body.length > 500 ? jwtResponse.body.substring(0, 500) : jwtResponse.body}');
      if (jwtResponse.statusCode >= 500) {
        throw Failure('Máy chủ gặp lỗi nội bộ (${jwtResponse.statusCode}) khi cấp token JWT.');
      }
    } on Failure {
      rethrow;
    } catch (e, st) {
      debugPrint('🚨 [_loginWithOdooSessionAndJwtAt] JWT step2 failed: $e\n$st');
      if (e is Failure) rethrow;
    }

    return OdooSession(
      accessToken: sessionId ?? 'session_$uid',
      refreshToken: null,
      uid: uid,
      db: dbName,
      login: login,
      expiresAt: DateTime.now().toUtc().add(const Duration(days: 30)),
      baseUrl: targetBaseUrl,
      tenantId: null,
      scope: 'odoo_web_session',
      partnerId: partnerId,
      sessionId: sessionId,
    );
  }

  Future<OdooSession> _loginMasterAdmin({
    required String login,
    required String password,
    String? db,
  }) async {
    final body = <String, dynamic>{
      'login': login,
      'password': password,
      if (db != null && db.isNotEmpty) 'db': db,
    };
    final res = await post('/api/v1/auth/login', body: body, auth: false);
    final map = _responseMap(res);
    map.putIfAbsent('base_url', () => _baseUrl);
    map.putIfAbsent('scope', () => 'master_admin');
    map.putIfAbsent('login', () => login);
    final session = _sessionFromJson(
      map,
      fallbackLogin: login,
      fallbackDb: Env.odooDb,
      fallbackBaseUrl: _baseUrl,
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  Future<void> logout() async {
    final refreshToken = _session?.refreshToken;
    if (_session != null) {
      try {
        await post(
          '/api/v1/auth/logout',
          body: <String, dynamic>{
            if (refreshToken != null && refreshToken.isNotEmpty)
              'refresh_token': refreshToken,
          },
        );
      } catch (_) {}
    }
    _session = null;
    _partnerToUserMap.clear();
    await _sessionStore.clear();
  }

  Future<OdooSession?> refreshSession() async {
    if (_session == null) await restoreSession();
    if (_session == null) return null;
    final rToken = _session!.refreshToken;
    if (rToken == null || rToken.isEmpty) return null;

    final json = await post(
      '/api/v1/auth/refresh',
      body: <String, dynamic>{
        'refresh_token': rToken,
        if (_session!.db.isNotEmpty) 'db': _session!.db,
      },
      auth: false,
    );
    final session = _sessionFromJson(
      Map<String, dynamic>.from(json as Map),
      fallbackLogin: _session!.login,
      fallbackDb: _session!.db,
      fallbackBaseUrl: _session!.baseUrl,
      fallbackUid: _session!.uid,
      fallbackPartnerId: _session!.partnerId,
    );
    _session = session;
    await _sessionStore.write(session);
    return session;
  }

  Future<Map<String, dynamic>?> currentUserProfile() async {
    final res = await get('/api/v1/auth/me');
    if (res is Map) return Map<String, dynamic>.from(res);
    return null;
  }

  /// Tra cứu danh sách module động đã cài đặt (Dynamic Model Discovery).
  Future<Map<String, dynamic>?> getDiscovery() async {
    try {
      final res = await get('/api/v1/mobile/user/discovery');
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  Future<dynamic> get(
    String path, {
    Map<String, Object?> query = const <String, Object?>{},
    bool auth = true,
  }) {
    return _send('GET', path, query: query, auth: auth);
  }

  Future<dynamic> post(
    String path, {
    Object? body,
    Map<String, Object?> query = const <String, Object?>{},
    bool auth = true,
  }) {
    return _send('POST', path, body: body, query: query, auth: auth);
  }

  Future<dynamic> put(String path, {Object? body}) {
    return _send('PUT', path, body: body);
  }

  Future<dynamic> delete(String path) {
    return _send('DELETE', path);
  }

  /// Fetches raw binary bytes (images, files) from `path`. Unlike [get]/[post],
  /// which JSON-decode the body, this returns the raw [Uint8List] so callers can
  /// download attachments, forward them by re-uploading, or save to disk.
  /// Uses the same session-guard and bearer auth as [_send].
  Future<Uint8List> fetchBytes(String path) async {
    if (_session == null || _session!.isExpired) {
      await restoreSession();
    }
    if (_session == null) throw Failure('Not signed in');

    final uri = Uri.parse(absoluteUrl(path));
    final headers = <String, String>{
      'Accept': '*/*',
      if (_session != null) 'Authorization': 'Bearer ${_session!.accessToken}',
      if (_session != null && _session!.db.isNotEmpty) 'X-Odoo-Database': _session!.db,
      if (_session?.sessionId != null && _session!.sessionId!.isNotEmpty)
        'Cookie': 'session_id=${_session!.sessionId}',
    };
    
    try {
      final response = await _http
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));

      if (kDebugMode) {
        debugPrint('==================================================');
        debugPrint('📥 RAW HTTP RESPONSE DIAGNOSTICS');
        debugPrint('Target Path/URL: $path');
        debugPrint('Status Code: ${response.statusCode}');
        debugPrint(
          'Content-Type Header: ${response.headers['content-type'] ?? "unknown"}',
        );
        // Bảo mật tệp tin in log: Chỉ in độ dài header, ẩn Authorization/X-Odoo-Database / body preview có thể chứa session token / JWT
        debugPrint('Headers Count: ${response.headers.length}');

        debugPrint('Raw BodyBytes Length: ${response.bodyBytes.length}');
        debugPrint('==================================================');
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            final errMsg = decoded['message'] ?? decoded['error'];
            if (errMsg is String && errMsg.isNotEmpty) {
              throw Failure(errMsg, statusCode: response.statusCode);
            }
          }
        } catch (e) {
          if (e is Failure) rethrow;
        }
        if (response.statusCode == 403) {
          throw Failure(
            'Bạn không có quyền truy cập tệp tin này (403).',
            statusCode: 403,
          );
        }
        if (response.statusCode == 404) {
          throw Failure(
            'Tệp tin rỗng hoặc không còn tồn tại trên máy chủ (404).',
            statusCode: 404,
          );
        }
        if (response.statusCode == 410) {
          throw Failure(
            'Tệp tin đính kèm từ Zalo OA đã hết hạn trên máy chủ.',
            statusCode: 410,
          );
        }
        if (response.statusCode == 504) {
          throw Failure(
            'Quá thời gian kết nối đến máy chủ lưu trữ tệp tin (504).',
            statusCode: 504,
          );
        }
        throw Failure(
          'Không thể tải tệp từ máy chủ (HTTP ${response.statusCode}).',
          statusCode: response.statusCode,
        );
      }

      final contentType = response.headers['content-type']?.toLowerCase() ?? '';

      // Binary fast-path: For raw image/stream data, return binary bytes directly without calling response.body (avoids UTF-8 decode exception)
      if (contentType.startsWith('image/') ||
          contentType == 'application/octet-stream' ||
          contentType == 'application/pdf') {
        return response.bodyBytes;
      }

      // Defensive Parsing: Check if JSON or base64 wrapped response
      String bodyStr = '';
      try {
        bodyStr = response.body;
      } catch (_) {
        return response.bodyBytes;
      }

      final trimmedBody = bodyStr.trimLeft();
      if (contentType.contains('application/json') || trimmedBody.startsWith('{') || trimmedBody.startsWith('[')) {
        try {
          final decoded = jsonDecode(bodyStr);
          if (decoded is Map) {
            final result = decoded['result'] ?? decoded['data'] ?? decoded['attachment'] ?? decoded['file'];
            if (result is Map) {
              final base64String = result['datas'] ?? result['data'] ?? result['base64'] ?? result['content'];
              if (base64String is String && base64String.isNotEmpty) {
                return await compute(_decodeBase64, base64String);
              }
            } else if (result is String && result.isNotEmpty && !result.startsWith('{')) {
              return await compute(_decodeBase64, result);
            }
            final topBase64 = decoded['datas'] ?? decoded['base64'] ?? decoded['content'];
            if (topBase64 is String && topBase64.isNotEmpty) {
              return await compute(_decodeBase64, topBase64);
            }
          }
        } catch (_) {}
      }

      // Fallback: Return raw binary bytes directly
      return response.bodyBytes;
    } catch (e, stackTrace) {
      if (e is Failure) rethrow;
      dev.log('Failed to fetch or parse bytes payload: $e', name: 'OdooApi', error: e, stackTrace: stackTrace);
      throw Failure('Lỗi tải tệp: $e', cause: e);
    }
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, Object?> query = const <String, Object?>{},
    bool auth = true,
    bool isRetry = false,
  }) async {
    if (auth && (_session == null || _session!.isExpired)) {
      await restoreSession();
    }
    if (auth && _session == null) {
      onSessionExpired?.call();
      throw Failure('Not signed in');
    }

    final queryParameters = <String, String>{
      for (final entry in query.entries)
        if (entry.value != null) entry.key: entry.value.toString(),
    };
    final baseUri = Uri.parse('${_requestBaseUrl(auth: auth)}$path');
    final uri = queryParameters.isEmpty
        ? baseUri
        : baseUri.replace(queryParameters: queryParameters);

    // Chủ động lấy session cookie trước nếu request nhắm vào Odoo Core web/ORM routes
    if (auth &&
        path.startsWith('/web/') &&
        (_session?.sessionId == null || _session!.sessionId!.isEmpty)) {
      await ensureSessionCookie();
    }

    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (auth && _session != null) 'Authorization': 'Bearer ${_session!.accessToken}',
      if (_session != null && _session!.db.isNotEmpty) 'X-Odoo-Database': _session!.db,
      if (auth && _session?.sessionId != null && _session!.sessionId!.isNotEmpty)
        'Cookie': 'session_id=${_session!.sessionId}',
    };

    if (kDebugMode) {
      dev.log('HTTP $method ${uri.replace(query: '')}', name: 'OdooApiClient');
    }

    const timeout = Duration(seconds: 30);
    final http.Response response;
    try {
      response = await switch (method) {
        'GET' => _http.get(uri, headers: headers).timeout(timeout),
        'POST' => _http
            .post(
              uri,
              headers: headers,
              body: body == null ? null : jsonEncode(body),
            )
            .timeout(timeout),
        'PUT' => _http
            .put(
              uri,
              headers: headers,
              body: body == null ? null : jsonEncode(body),
            )
            .timeout(timeout),
        'DELETE' => _http.delete(uri, headers: headers).timeout(timeout),
        _ => throw StateError('Unsupported HTTP method $method'),
      };
    } on TimeoutException {
      throw Failure('Hết thời gian chờ phản hồi từ máy chủ (${timeout.inSeconds}s).');
    }

    final text = response.body;
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        if (text.length > 102400) {
          decoded = await compute(_parseJsonPayload, text);
        } else {
          decoded = jsonDecode(text);
        }
      } catch (_) {
        if (response.statusCode >= 400) {
          final htmlMsg = _extractHtmlErrorMessage(text);
          if (htmlMsg != null && htmlMsg.isNotEmpty) {
            throw Failure(htmlMsg, statusCode: response.statusCode);
          }
          throw Failure('Máy chủ phản hồi lỗi (${response.statusCode}).', statusCode: response.statusCode);
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    if (decoded is Map && decoded['max_upload_bytes'] != null) {
      updateMaxUploadBytes(decoded['max_upload_bytes']);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (auth && response.statusCode == 401) {
        // Thử refresh token trước khi logout — tránh bị đá vô login loop.
        try {
          final refreshed = await _tryRefreshSession();
          if (refreshed) {
            return await _send(method, path, body: body, query: query, auth: auth);
          }
          await _sessionStore.clear();
          _session = null;
          onSessionExpired?.call();
        } catch (e) {
          if (_isNetworkOrServerTransientError(e)) {
            throw Failure(
              'Không thể kết nối máy chủ để gia hạn phiên. Vui lòng kiểm tra kết nối mạng.',
              cause: e,
            );
          }
          await _sessionStore.clear();
          _session = null;
          onSessionExpired?.call();
        }
      }
      final multiTenants = _tryMultipleTenants(decoded, response.statusCode);
      if (multiTenants != null) throw multiTenants;
      final tenantNotFound = _tryTenantNotFound(decoded, response.statusCode);
      if (tenantNotFound != null) throw tenantNotFound;
      throw Failure(
        _errorMessage(decoded, response.statusCode),
        statusCode: response.statusCode,
      );
    }

    // Tự động làm mới session cookie nếu Odoo Core ORM call_kw trả về Session Expired
    if (!isRetry &&
        path.startsWith('/web/dataset/call_kw') &&
        decoded is Map &&
        decoded['error'] != null) {
      final err = decoded['error'];
      final errMsg = err is Map
          ? (err['message'] ?? err['data']?['message'] ?? '').toString()
          : err.toString();
      if (errMsg.contains('Session Expired') ||
          errMsg.contains('SessionExpiredException') ||
          errMsg.contains('Session Invalid')) {
        debugPrint('🔄 [OdooApiClient] Odoo ORM báo Session Expired, đang tự động cấp mới session cookie...');
        final newSid = await ensureSessionCookie(forceRefresh: true);
        if (newSid != null && newSid.isNotEmpty) {
          return await _send(
            method,
            path,
            body: body,
            query: query,
            auth: auth,
            isRetry: true,
          );
        }
      }
    }

    return decoded;
  }

  /// Tải tệp đính kèm qua `multipart/form-data` (streaming từ `filePath` trên native
  /// hoặc `bytes` trên web/in-memory), có hỗ trợ báo cáo tiến trình (`onProgress`),
  /// hủy giữa chừng (`cancelToken`) và timeout động theo dung lượng tệp.
  Future<dynamic> uploadMultipart(
    String path, {
    required List<MultipartUploadFile> files,
    Map<String, String> fields = const <String, String>{},
    void Function(int sentBytes, int totalBytes)? onProgress,
    UploadCancelToken? cancelToken,
    bool auth = true,
    bool isRetry = false,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const UploadCancelledException();
    }
    if (auth && (_session == null || _session!.isExpired)) {
      await restoreSession();
    }
    if (auth && _session == null) {
      onSessionExpired?.call();
      throw Failure('Not signed in');
    }

    final uri = Uri.parse('${_requestBaseUrl(auth: auth)}$path');
    final request = _ProgressMultipartRequest(
      'POST',
      uri,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    request.headers.addAll({
      'Accept': 'application/json',
      if (auth && _session != null) 'Authorization': 'Bearer ${_session!.accessToken}',
      if (_session != null && _session!.db.isNotEmpty) 'X-Odoo-Database': _session!.db,
      if (auth && _session?.sessionId != null && _session!.sessionId!.isNotEmpty)
        'Cookie': 'session_id=${_session!.sessionId}',
    });

    request.fields.addAll(fields);

    for (final f in files) {
      http.MultipartFile? multipartFile;
      if (!kIsWeb && f.filePath != null && f.filePath!.isNotEmpty) {
        try {
          multipartFile = await http.MultipartFile.fromPath(
            f.field,
            f.filePath!,
            filename: f.filename,
          );
        } catch (_) {
          if (f.bytes != null) {
            multipartFile = http.MultipartFile.fromBytes(
              f.field,
              f.bytes!,
              filename: f.filename,
            );
          } else {
            rethrow;
          }
        }
      } else if (f.bytes != null) {
        multipartFile = http.MultipartFile.fromBytes(
          f.field,
          f.bytes!,
          filename: f.filename,
        );
      } else {
        throw Failure('Không đọc được dữ liệu tệp "${f.filename}".');
      }
      request.files.add(multipartFile);
    }

    final timeout = uploadTimeoutForBytes(request.contentLength);

    if (kDebugMode) {
      dev.log(
        'HTTP MULTIPART POST $uri (${request.contentLength} bytes, timeout ${timeout.inSeconds}s)',
        name: 'OdooApiClient',
      );
    }

    final http.StreamedResponse streamedResponse;
    try {
      final sendFuture = _http.send(request).timeout(timeout);
      if (cancelToken != null) {
        streamedResponse = await Future.any<http.StreamedResponse>([
          sendFuture,
          cancelToken.whenCancelled
              .then((_) => throw const UploadCancelledException()),
        ]);
      } else {
        streamedResponse = await sendFuture;
      }
    } on UploadCancelledException {
      rethrow;
    } on TimeoutException {
      throw Failure(
        'Hết thời gian chờ tải tệp lên máy chủ (${timeout.inSeconds}s). Vui lòng kiểm tra kết nối mạng.',
      );
    } catch (e) {
      if (cancelToken?.isCancelled == true || e is UploadCancelledException) {
        throw const UploadCancelledException();
      }
      rethrow;
    }

    if (cancelToken?.isCancelled == true) {
      throw const UploadCancelledException();
    }

    final response = await http.Response.fromStream(streamedResponse).timeout(timeout);
    final text = response.body;
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        if (response.statusCode == 413) {
          throw Failure(
            'Dung lượng tệp vượt quá giới hạn cho phép của máy chủ hoặc cổng mạng (tối đa $maxUploadMb MB, lỗi 413).',
            statusCode: 413,
          );
        }
        if (response.statusCode >= 400) {
          final htmlMsg = _extractHtmlErrorMessage(text);
          if (htmlMsg != null && htmlMsg.isNotEmpty) {
            throw Failure(htmlMsg, statusCode: response.statusCode);
          }
          throw Failure(
            'Máy chủ phản hồi lỗi (${response.statusCode}).',
            statusCode: response.statusCode,
          );
        }
        throw Failure('Dữ liệu từ máy chủ không đúng định dạng.');
      }
    }

    if (decoded is Map && decoded['max_upload_bytes'] != null) {
      updateMaxUploadBytes(decoded['max_upload_bytes']);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (auth && response.statusCode == 401 && !isRetry) {
        try {
          final refreshed = await _tryRefreshSession();
          if (refreshed && cancelToken?.isCancelled != true) {
            return await uploadMultipart(
              path,
              files: files,
              fields: fields,
              onProgress: onProgress,
              cancelToken: cancelToken,
              auth: auth,
              isRetry: true,
            );
          }
          await _sessionStore.clear();
          _session = null;
          onSessionExpired?.call();
        } catch (e) {
          if (_isNetworkOrServerTransientError(e)) {
            throw Failure(
              'Không thể kết nối máy chủ để gia hạn phiên. Vui lòng kiểm tra kết nối mạng.',
              cause: e,
            );
          }
          await _sessionStore.clear();
          _session = null;
          onSessionExpired?.call();
        }
      }
      throw Failure(
        _errorMessage(decoded, response.statusCode),
        statusCode: response.statusCode,
      );
    }

    return decoded;
  }

  Completer<String?>? _sessionCookieCompleter;

  /// Đảm bảo luôn có Odoo Session Cookie (session_id) hợp lệ cho các request gọi ORM dataset / web
  Future<String?> ensureSessionCookie({bool forceRefresh = false}) async {
    final curSession = _session;
    if (curSession == null) return null;

    if (!forceRefresh &&
        curSession.sessionId != null &&
        curSession.sessionId!.isNotEmpty) {
      return curSession.sessionId;
    }

    if (_sessionCookieCompleter != null) {
      return _sessionCookieCompleter!.future;
    }

    final completer = Completer<String?>();
    _sessionCookieCompleter = completer;

    try {
      final ssoUri = Uri.parse('${curSession.baseUrl}/api/v1/mobile/web/auth').replace(
        queryParameters: {
          'token': curSession.accessToken,
          if (curSession.db.isNotEmpty) 'db': curSession.db,
        },
      );

      // QUAN TRỌNG: Dùng http.Request với followRedirects = false để bắt trực tiếp
      // response HTTP 303 See Other từ Odoo SSO bridge.
      // Khi followRedirects = true (mặc định của _http.get), Dart HTTP client sẽ theo dõi redirect
      // tới trang đích /web HTML, làm mất header Set-Cookie của response 303 trung gian!
      final req = http.Request('GET', ssoUri);
      req.followRedirects = false;
      req.maxRedirects = 1;
      req.headers.addAll({
        'Accept': 'text/html,application/json',
        'Authorization': 'Bearer ${curSession.accessToken}',
        if (curSession.db.isNotEmpty) 'X-Odoo-Database': curSession.db,
      });

      final streamedResp = await _http.send(req).timeout(const Duration(seconds: 15));
      final resp = await http.Response.fromStream(streamedResp);

      String? newSid;

      // 1. Nguồn 1: Bóc tách trực tiếp từ header set-cookie (HTTP 303 / 302 / 200)
      final rawCookies = resp.headers['set-cookie'];
      if (rawCookies != null && rawCookies.isNotEmpty) {
        final match = RegExp(r'session_id=([^;,\s]+)').firstMatch(rawCookies);
        if (match != null) {
          newSid = match.group(1);
        }
      }

      // 2. Nguồn 2: Bóc tách từ header Location nếu Odoo chuyển hướng kèm query session_id
      if (newSid == null || newSid.isEmpty) {
        final location = resp.headers['location'];
        if (location != null && location.isNotEmpty) {
          final locUri = Uri.tryParse(location);
          final sidFromQuery = locUri?.queryParameters['session_id'];
          if (sidFromQuery != null && sidFromQuery.isNotEmpty) {
            newSid = sidFromQuery;
          } else {
            final match = RegExp(r'[?&]session_id=([^&#\s]+)').firstMatch(location);
            if (match != null) {
              newSid = match.group(1);
            }
          }
        }
      }

      // 3. Nguồn 3: Fallback phòng thủ nếu server trả về JSON payload
      if ((newSid == null || newSid.isEmpty) && resp.body.isNotEmpty) {
        try {
          final decoded = jsonDecode(resp.body);
          if (decoded is Map) {
            final sid = decoded['session_id'] ?? decoded['sid'] ?? decoded['result']?['session_id'];
            if (sid is String && sid.isNotEmpty) {
              newSid = sid;
            }
          }
        } catch (_) {}
      }

      if (newSid != null && newSid.isNotEmpty) {
        // Chống race condition: nếu người dùng đã đăng xuất hoặc đổi tài khoản trong lúc chờ HTTP,
        // tuyệt đối không ghi đè lại phiên cũ vào bộ nhớ hoặc kho phiên.
        if (_session == null ||
            _session!.accessToken != curSession.accessToken ||
            _session!.uid != curSession.uid ||
            _session!.db != curSession.db) {
          completer.complete(null);
          return null;
        }
        _session = curSession.copyWith(sessionId: newSid);
        await _sessionStore.write(_session!);
        debugPrint('[OdooApiClient] Đã tự động cấp mới session_id cookie thành công.');
        completer.complete(newSid);
        return newSid;
      } else {
        debugPrint('[OdooApiClient] Không tìm thấy session_id từ SSO bridge (status: ${resp.statusCode}, headers: ${resp.headers.keys.toList()})');
        completer.complete(null);
        return null;
      }
    } catch (e) {
      final safeErr = e
          .toString()
          .replaceAll(RegExp(r'token=[^&\s]+'), 'token=***REDACTED***')
          .replaceAll(RegExp(r'session_id=[^&\s]+'), 'session_id=***REDACTED***');
      debugPrint('[OdooApiClient] ensureSessionCookie error: $safeErr');
      completer.complete(null);
      return null;
    } finally {
      _sessionCookieCompleter = null;
    }
  }

  /// Cố gắng refresh token silent. Trả về `true` nếu refresh thành công.
  Completer<bool>? _refreshCompleter;

  Future<bool> _tryRefreshSession() async {
    // Nếu đang có request khác refresh rồi thì đợi nó qua Completer chung
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    final completer = Completer<bool>();
    _refreshCompleter = completer;

    try {
      final hasRefreshToken = _session?.refreshToken != null &&
          _session!.refreshToken!.isNotEmpty;
      if (!hasRefreshToken) {
        completer.complete(false);
        return false;
      }

      final refreshed = await refreshSession();
      final success = refreshed != null;
      completer.complete(success);
      return success;
    } catch (e) {
      debugPrint('[OdooApiClient] Silent refresh failed: $e');
      if (_isNetworkOrServerTransientError(e)) {
        completer.completeError(e);
        rethrow;
      }
      completer.complete(false);
      return false;
    } finally {
      _refreshCompleter = null;
    }
  }

  /// Kiểm tra xem lỗi có phải do mất kết nối mạng, timeout hoặc máy chủ tạm thời không khả dụng không.
  static bool _isNetworkOrServerTransientError(Object e) {
    if (e is TimeoutException || e is http.ClientException) return true;
    if (e is Failure) {
      final code = e.statusCode;
      if (code == 401 || code == 403 || code == 404) {
        return false;
      }
      if (code != null &&
          (code == 408 || code == 429 || (code >= 500 && code <= 599))) {
        return true;
      }
      final cause = e.cause;
      if (cause != null && _isNetworkOrServerTransientError(cause)) {
        return true;
      }
    }
    final s = e.toString().toLowerCase();
    if (s.contains('invalid_refresh_token') ||
        s.contains('unauthorized') ||
        s.contains('user_not_found') ||
        s.contains('portal_mobile_access_denied')) {
      return false;
    }
    return s.contains('socketexception') ||
        s.contains('clientexception') ||
        s.contains('timeoutexception') ||
        s.contains('failed to fetch') ||
        s.contains('network is unreachable') ||
        s.contains('failed host lookup') ||
        s.contains('connection refused') ||
        s.contains('connection reset') ||
        s.contains('connection closed') ||
        s.contains('hết thời gian chờ') ||
        s.contains('timed out') ||
        s.contains('handshake') ||
        s.contains('502') ||
        s.contains('503') ||
        s.contains('504');
  }

  /// When the master resolver returns `409 multiple_tenants` with a tenant
  /// list, surface it as a typed [MultipleTenantsFailure] so the UI can show a
  /// picker. Returns `null` when the body is not that shape so the caller keeps
  /// using the generic [Failure] path.
  static MultipleTenantsFailure? _tryMultipleTenants(
    Object? decoded,
    int statusCode,
  ) {
    if (statusCode != 409 || decoded is! Map) return null;
    if (decoded['error']?.toString() != 'multiple_tenants') return null;
    final tenants = TenantChoice.listFromJson(decoded['tenants']);
    if (tenants.isEmpty) return null;
    return MultipleTenantsFailure(tenants);
  }

  static TenantNotFoundFailure? _tryTenantNotFound(
    Object? decoded,
    int statusCode,
  ) {
    if (statusCode != 404 || decoded is! Map) return null;
    if (decoded['error']?.toString() != 'tenant_not_found') return null;
    return TenantNotFoundFailure();
  }

  static Map<String, dynamic> _responseMap(Object? res) {
    if (res is! Map) {
      throw Failure('Phản hồi đăng nhập không hợp lệ.');
    }
    final map = Map<String, dynamic>.from(res);
    final nested = map['session'] ?? map['data'] ?? map['result'];
    if (nested is Map) return Map<String, dynamic>.from(nested);
    return map;
  }

  static String _errorMessage(Object? decoded, int statusCode) {
    if (decoded is Map) {
      final code = decoded['error']?.toString();
      final knownMessage = switch (code) {
        'portal_mobile_access_denied' =>
          'Tài khoản Portal này chưa được cấp quyền truy cập ứng dụng (chưa tick bật tính năng vmobile). Vui lòng liên hệ Quản trị viên để kích hoạt.',
        'invalid_credentials' =>
          'Tài khoản hoặc mật khẩu không chính xác. Vui lòng kiểm tra lại.',
        'missing_login_or_password' =>
          'Vui lòng nhập đầy đủ email và mật khẩu.',
        'tenant_not_found' =>
          'Chưa cấu hình tenant cho tài khoản này. Vui lòng tạo mapping trong Mobile API > Tenant Users.',
        'multiple_tenants' =>
          'Tài khoản thuộc nhiều tenant. Vui lòng chọn tenant trước khi đăng nhập.',
        'unauthorized' =>
          'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại (401).',
        'access_denied' =>
          'Bạn không có quyền truy cập chức năng này (403).',
        'method_not_allowed' =>
          'Phương thức yêu cầu không được máy chủ hỗ trợ (405).',
        'file_too_large' =>
          decoded['message']?.toString() ??
              'Dung lượng tệp vượt quá mức cho phép (tối đa ${decoded['max_size_mb'] ?? (_sharedMaxUploadBytes ~/ (1024 * 1024))} MB).',
        _ => null,
      };
      if (knownMessage != null) return knownMessage;

      final message =
          decoded['message'] ?? decoded['error'] ?? decoded['detail'];
      if (message != null) return message.toString();
    }

    return switch (statusCode) {
      401 => 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại (401).',
      403 => 'Bạn không có quyền truy cập chức năng này (403).',
      405 => 'Phương thức yêu cầu không được máy chủ hỗ trợ (405).',
      413 => 'Dung lượng tệp vượt quá giới hạn cho phép của máy chủ (413).',
      _ => 'Máy chủ phản hồi lỗi ($statusCode).',
    };
  }

  /// Trích xuất thông báo lỗi người dùng từ trang HTML (Werkzeug / Odoo 422 Unprocessable Entity)
  static String? _extractHtmlErrorMessage(String text) {
    if (text.isEmpty || !text.contains('<')) return null;
    try {
      final pMatch = RegExp(r'<p[^>]*>(.*?)</p>', caseSensitive: false, dotAll: true).firstMatch(text);
      if (pMatch != null && pMatch.groupCount >= 1) {
        final raw = pMatch.group(1)!.replaceAll(RegExp(r'<[^>]*>'), '').trim();
        if (raw.isNotEmpty) {
          if (raw.contains('Your password must contain at least') && raw.contains('characters')) {
            final m = RegExp(r'at least (\d+) characters and only has (\d+)').firstMatch(raw);
            if (m != null) {
              return 'Mật khẩu phải có ít nhất ${m.group(1)} ký tự (hiện tại có ${m.group(2)} ký tự).';
            }
          }
          return raw;
        }
      }
    } catch (_) {}
    return null;
  }

  static int? _intOrNull(Object? value) {
    if (value == null || value == false) return null;
    if (value is num) return value.toInt();
    if (value is List && value.isNotEmpty) return _intOrNull(value.first);
    if (value is Map && value['id'] != null) return _intOrNull(value['id']);
    return int.tryParse(value.toString());
  }

  String _requestBaseUrl({required bool auth}) {
    if (!auth) return _baseUrl;
    return _activeBaseUrl();
  }

  String _activeBaseUrl() {
    final baseUrl = _session?.baseUrl;
    if (baseUrl == null || baseUrl.isEmpty) return _baseUrl;
    return baseUrl;
  }

  static String _normalizedBaseUrl(Object? value, String fallback) {
    final text = value?.toString() ?? '';
    final baseUrl = text.isEmpty ? fallback : text;
    return baseUrl.replaceFirst(RegExp(r'/$'), '');
  }

  static OdooSession _sessionFromJson(
    Map<String, dynamic> json, {
    required String fallbackLogin,
    required String fallbackDb,
    required String fallbackBaseUrl,
    int? fallbackUid,
    int? fallbackPartnerId,
    String? fallbackSessionId,
  }) {
    final user = json['user'];
    final userMap = user is Map ? user : const <String, dynamic>{};
    final maxUpload = _intOrNull(json['max_upload_bytes']) ??
        _intOrNull(userMap['max_upload_bytes']);
    if (maxUpload != null && maxUpload > 0) {
      _sharedMaxUploadBytes = maxUpload;
    }
    final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 604800;
    final isPortal = json['is_portal'] == true ||
        json['share'] == true ||
        json['user_type'] == 'portal' ||
        userMap['is_portal'] == true ||
        userMap['share'] == true ||
        userMap['user_type'] == 'portal';
    final rawScope = json['scope'] as String?;
    final scope = rawScope ?? (isPortal ? 'portal' : null);
    return OdooSession(
      accessToken: (json['access_token'] ?? json['token'] ?? json['jwt'])
          .toString(),
      refreshToken: json['refresh_token'] as String?,
      uid:
          _intOrNull(json['uid']) ??
          _intOrNull(userMap['id']) ??
          fallbackUid ??
          0,
      db: (json['db'] as String?) ?? fallbackDb,
      login:
          (json['login'] as String?) ??
          (userMap['login'] as String?) ??
          fallbackLogin,
      expiresAt: DateTime.now().toUtc().add(Duration(seconds: expiresIn)),
      baseUrl: _normalizedBaseUrl(json['base_url'], fallbackBaseUrl),
      tenantId: _intOrNull(json['tenant_id']),
      scope: scope,
      partnerId:
          _intOrNull(json['partner_id']) ??
          _intOrNull(userMap['partner_id']) ??
          fallbackPartnerId,
      sessionId: (json['session_id'] as String?) ?? fallbackSessionId,
    );
  }
}

final odooApiClient = OdooApiClient();
