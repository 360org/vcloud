import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/api/auth_user.dart';
import '../../../core/api/odoo_api_client.dart';
import '../../../core/api/odoo_session.dart';
import '../../../core/error/failure.dart';
import 'db_info.dart';

/// Thin facade around Odoo auth. All auth flows in the app go
/// through here so controllers do not talk to HTTP directly.
class AuthRepository {
  AuthRepository({OdooApiClient? client, FlutterSecureStorage? storage})
      : _client = client ?? odooApiClient,
        _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: false,
              ),
            );

  final OdooApiClient _client;
  final FlutterSecureStorage _storage;

  // ---------------------------------------------------------------------------
  // [Bước 2 Theo Kiến Trúc Chuẩn Của Sếp Tân]
  // Tra cứu database của login trên Master: POST /api/v1/auth/lookup-db
  // PAYLOAD CHỈ CHỨA: {"login": "<login>"}
  // TUYỆT ĐỐI KHÔNG BẮT GỬI PASSWORD LÊN MASTER!
  // ---------------------------------------------------------------------------

  Future<List<DbInfo>> lookupDb(String login, {String? preferredDb}) async {
    try {
      final rawList = await _client.lookupDb(login, preferredDb: preferredDb);
      return rawList.map(DbInfo.fromJson).toList();
    } on Failure {
      rethrow;
    } catch (e, st) {
      debugPrint('[AuthRepository.lookupDb] Unexpected: $e\n$st');
      throw Failure('Không thể tra cứu thông tin tài khoản. Vui lòng thử lại!');
    }
  }

  /// Thử xác thực với một Database ứng viên mà không làm thay đổi phiên hiện tại.
  Future<OdooSession?> verifyCredentialOnClient({
    required DbInfo db,
    required String login,
    required String password,
  }) async {
    return _client.verifyCredentialOnClient(
      targetBaseUrl: db.databaseUrl,
      dbName: db.databaseName,
      login: login,
      password: password,
    );
  }

  /// Kích hoạt phiên người dùng đã xác thực thành công trước đó (Pre-authenticated session).
  Future<AuthUser> activateVerifiedSession({
    required DbInfo db,
    required OdooSession session,
    required String login,
  }) async {
    await saveLastLoginEmail(login);
    await saveLastSelectedDb(db.databaseName);
    await _client.setSession(session);
    return await _toUser(session);
  }

  /// Bước 4 — Xác thực TRỰC TIẾP với Client DB URL.
  /// Password chỉ đến [db.databaseUrl], tuyệt đối không qua Master.
  Future<AuthUser> authenticateOnClient({
    required DbInfo db,
    required String login,
    required String password,
  }) async {
    try {
      await saveLastLoginEmail(login);
      await saveLastSelectedDb(db.databaseName);
      final session = await _client.authenticateOnClient(
        targetBaseUrl: db.databaseUrl,
        dbName: db.databaseName,
        login: login,
        password: password,
      );
      return await _toUser(session);
    } on Failure {
      rethrow;
    } on TimeoutException {
      debugPrint('🚨 [AuthRepository.authenticateOnClient] TIMEOUT');
      throw Failure(
          'Lỗi kết nối máy chủ (hết thời gian chờ). Vui lòng thử lại!');
    } catch (e, st) {
      debugPrint(
          '🚨 [AuthRepository.authenticateOnClient] UNEXPECTED: $e\n$st');
      final errStr = e.toString();
      if (errStr.contains('Failed to fetch') || errStr.contains('ClientException') || errStr.contains('SocketException')) {
        throw Failure('Không thể kết nối đến máy chủ (${db.databaseUrl}). Vui lòng kiểm tra lại kết nối mạng hoặc địa chỉ máy chủ.');
      }
      throw Failure('Đăng nhập thất bại: $errStr');
    }
  }

  // ---------------------------------------------------------------------------
  // Existing API — giữ nguyên để không phá vỡ các flow khác
  // ---------------------------------------------------------------------------

  Future<AuthUser?> currentUser() async {
    final session = await _client.restoreSession();
    if (session == null) return null;
    Map<String, dynamic>? profile;
    try {
      profile = await _client.currentUserProfile();
    } catch (e, st) {
      final errStr = e.toString().toLowerCase();
      final isAuthError = errStr.contains('401') ||
          errStr.contains('not signed in') ||
          errStr.contains('phiên đăng nhập đã hết hạn') ||
          errStr.contains('invalid_credentials');
      if (isAuthError) {
        debugPrint(
            '[AuthRepository.currentUser] Session invalid on backend: $e\n$st');
        await _client.logout();
        return null;
      }
      // Khắc phục trên Samsung S22: Khi mở máy từ Deep Sleep, modem WiFi/4G cần vài giây
      // để tái kết nối. Giữ nguyên session hợp lệ thay vì logout nhầm vì lỗi mạng.
      debugPrint(
          '[AuthRepository.currentUser] Network/connection hiccup, retaining session: $e');
    }
    return _toUser(session, profile: profile);
  }

  Future<AuthUser> signUp({
    required String email,
    required String password,
    required String displayName,
    required String phone,
    bool acceptTerms = true,
    String? confirmPassword,
    String? db,
    int? tenantId,
  }) async {
    try {
      final session = await _client.signUp(
        email: email,
        password: password,
        name: displayName,
        phone: phone,
        acceptTerms: acceptTerms,
        confirmPassword: confirmPassword,
        db: db,
      );
      await saveLastLoginEmail(email);
      if (session.db.isNotEmpty) {
        await saveLastSelectedDb(session.db);
      }
      return await _toUser(session);
    } on Failure {
      rethrow;
    } catch (e, st) {
      debugPrint('[AuthRepository.signUp] Error: $e\n$st');
      throw Failure('Đăng ký tài khoản không thành công: $e');
    }
  }

  static const _savedEmailKey = 'saved_login_email';
  static const _savedDbKey = 'saved_last_database';
  static const _biometricEnabledKey = 'biometric_auth_enabled';
  static const _biometricLoginKey = 'biometric_login_user';
  static const _biometricPasswordKey = 'biometric_login_secret';
  static const _biometricDbKey = 'biometric_login_database';

  /// [Feature 1.10]: Gửi yêu cầu đặt lại mật khẩu về email
  Future<String> requestPasswordReset(String login, {String? db, String? baseUrl}) async {
    try {
      return await _client.requestPasswordReset(login: login, db: db, baseUrl: baseUrl);
    } on Failure {
      rethrow;
    } catch (e, st) {
      debugPrint('[AuthRepository.requestPasswordReset] Error: $e\n$st');
      throw Failure('Không thể gửi yêu cầu đặt lại mật khẩu: $e');
    }
  }

  /// [Feature 1.11]: Xác thực mã OTP 2 lớp (TOTP)
  Future<AuthUser> verifyTotp({
    required String login,
    required String password,
    required String totpToken,
    String? db,
    String? targetBaseUrl,
  }) async {
    try {
      await saveLastLoginEmail(login);
      if (db != null && db.isNotEmpty) {
        await saveLastSelectedDb(db);
      }
      final session = await _client.verifyTotp(
        login: login,
        password: password,
        totpToken: totpToken,
        db: db,
        targetBaseUrl: targetBaseUrl,
      );
      return await _toUser(session);
    } on Failure {
      rethrow;
    } catch (e, st) {
      debugPrint('[AuthRepository.verifyTotp] Error: $e\n$st');
      throw Failure('Xác thực OTP thất bại: $e');
    }
  }

  /// [Feature 1.12]: Đăng nhập qua Google / Apple OAuth2 / Social Sign-In
  Future<AuthUser> signInWithOAuth({
    required String provider,
    required String accessToken,
    String? idToken,
    String? email,
    String? name,
    String? db,
    String? targetBaseUrl,
  }) async {
    try {
      if (email != null && email.isNotEmpty) {
        await saveLastLoginEmail(email);
      }
      if (db != null && db.isNotEmpty) {
        await saveLastSelectedDb(db);
      }
      final session = await _client.loginOAuth(
        provider: provider,
        accessToken: accessToken,
        idToken: idToken,
        email: email,
        name: name,
        db: db,
        targetBaseUrl: targetBaseUrl,
      );
      return await _toUser(session);
    } on Failure {
      rethrow;
    } catch (e, st) {
      debugPrint('[AuthRepository.signInWithOAuth] Error: $e\n$st');
      throw Failure('Đăng nhập $provider thất bại: $e');
    }
  }

  /// [Feature 1.13]: Quản lý thông tin xác thực Sinh trắc học an toàn
  Future<void> saveBiometricCredentials({
    required String login,
    required String password,
    required String db,
  }) async {
    try {
      await _storage.write(key: _biometricEnabledKey, value: 'true');
      await _storage.write(key: _biometricLoginKey, value: login.trim());
      await _storage.write(key: _biometricPasswordKey, value: password);
      await _storage.write(key: _biometricDbKey, value: db.trim());
    } catch (e, st) {
      debugPrint('[AuthRepository.saveBiometricCredentials] Error: $e\n$st');
    }
  }

  Future<bool> isBiometricEnabled() async {
    try {
      final val = await _storage.read(key: _biometricEnabledKey);
      return val == 'true';
    } catch (e) {
      return false;
    }
  }

  Future<Map<String, String>?> getBiometricCredentials() async {
    try {
      final isEnabled = await isBiometricEnabled();
      if (!isEnabled) return null;
      final login = await _storage.read(key: _biometricLoginKey);
      final password = await _storage.read(key: _biometricPasswordKey);
      final db = await _storage.read(key: _biometricDbKey);
      if (login != null && login.isNotEmpty && password != null && password.isNotEmpty) {
        return {
          'login': login,
          'password': password,
          'db': db ?? '',
        };
      }
    } catch (e, st) {
      debugPrint('[AuthRepository.getBiometricCredentials] Error: $e\n$st');
    }
    return null;
  }

  Future<void> clearBiometricCredentials() async {
    try {
      await _storage.delete(key: _biometricEnabledKey);
      await _storage.delete(key: _biometricLoginKey);
      await _storage.delete(key: _biometricPasswordKey);
      await _storage.delete(key: _biometricDbKey);
    } catch (e, st) {
      debugPrint('[AuthRepository.clearBiometricCredentials] Error: $e\n$st');
    }
  }

  Future<void> saveLastLoginEmail(String email) async {
    try {
      final trimmed = email.trim();
      if (trimmed.isNotEmpty) {
        await _storage.write(key: _savedEmailKey, value: trimmed);
      }
    } catch (e, st) {
      debugPrint('[AuthRepository.saveLastLoginEmail] Error: $e\n$st');
    }
  }

  Future<String?> getLastLoginEmail() async {
    try {
      return await _storage.read(key: _savedEmailKey);
    } catch (e, st) {
      debugPrint('[AuthRepository.getLastLoginEmail] Error: $e\n$st');
      return null;
    }
  }

  Future<void> saveLastSelectedDb(String dbName) async {
    try {
      final trimmed = dbName.trim();
      if (trimmed.isNotEmpty) {
        await _storage.write(key: _savedDbKey, value: trimmed);
      }
    } catch (e, st) {
      debugPrint('[AuthRepository.saveLastSelectedDb] Error: $e\n$st');
    }
  }

  Future<String?> getLastSelectedDb() async {
    try {
      return await _storage.read(key: _savedDbKey);
    } catch (e, st) {
      debugPrint('[AuthRepository.getLastSelectedDb] Error: $e\n$st');
      return null;
    }
  }

  Future<AuthUser> signIn({
    required String email,
    required String password,
    int? tenantId,
  }) async {
    try {
      await saveLastLoginEmail(email);
      final session = await _client.login(
        login: email,
        password: password,
        tenantId: tenantId,
      );
      return await _toUser(session);
    } on Failure {
      rethrow;
    } on TimeoutException {
      debugPrint('🚨 [AuthRepository.signIn] TIMEOUT');
      throw Failure(
          'Lỗi kết nối máy chủ (hết thời gian chờ). Vui lòng thử lại!');
    } catch (e, st) {
      debugPrint('🚨 [AuthRepository.signIn] UNEXPECTED EXCEPTION: $e\n$st');
      throw Failure('Login failed: ${e.toString()}');
    }
  }

  Future<void> clearLastSelectedDb() async {
    try {
      await _storage.delete(key: _savedDbKey);
    } catch (e, st) {
      debugPrint('[AuthRepository.clearLastSelectedDb] Error: $e\n$st');
    }
  }

  Future<void> signOut() async {
    await clearLastSelectedDb();
    await _client.logout();
  }

  Future<void> saveLocalAvatar(String uid, String avatarData, {String? db}) async {
    final key = (db != null && db.isNotEmpty)
        ? 'custom_avatar_${db}_$uid'
        : 'custom_avatar_${_client.session?.db ?? ""}_$uid';
    await _storage.write(key: key, value: avatarData);
  }

  Future<String?> getLocalAvatar(String uid, {String? db}) async {
    final key = (db != null && db.isNotEmpty)
        ? 'custom_avatar_${db}_$uid'
        : 'custom_avatar_${_client.session?.db ?? ""}_$uid';
    return await _storage.read(key: key);
  }

  Future<String> uploadAvatar(String base64Image) async {
    try {
      final res = await _client.post(
        '/api/v1/mobile/avatar/upload',
        body: <String, dynamic>{'avatar': base64Image},
      );
      if (res is Map && res['avatar_url'] != null) {
        return res['avatar_url'].toString();
      }
    } catch (e, st) {
      debugPrint('[AuthRepository.uploadAvatar] Error: $e\n$st');
    }
    return '';
  }

  Future<AuthUser> _toUser(OdooSession session, {Map<String, dynamic>? profile}) async {
    final hasVMobile = session.scope != 'odoo_web_session';
    profile ??= (hasVMobile ? await _currentUserProfile(session.uid) : null);
    final partnerId =
        (session.partnerId ?? _many2OneId(profile?['partner_id']))?.toString();
    final name = _stringOrNull(profile?['name']);
    final login = _stringOrNull(profile?['login']) ?? session.login;
    var email = _stringOrNull(profile?['email']);
    final companyName = _stringOrNull(profile?['company_name']);
    var function =
        _stringOrNull(profile?['job_title'] ?? profile?['function']);
    var phone = _stringOrNull(profile?['phone'] ?? profile?['mobile']);
    var mobile = _stringOrNull(profile?['mobile'] ?? profile?['phone']);
    final department = _stringOrNull(profile?['department']);
    final partnerCompanyName = _stringOrNull(profile?['partner_company_name']);

    if (hasVMobile &&
        partnerId != null &&
        ((function == null || function.isEmpty) ||
            (phone == null || phone.isEmpty) ||
            (email == null || email.isEmpty))) {
      try {
        final contactRes =
            await _client.get('/api/v1/mobile/contacts/$partnerId');
        if (contactRes is Map) {
          if (function == null || function.isEmpty) {
            function = _stringOrNull(contactRes['function']);
          }
          if (phone == null || phone.isEmpty) {
            phone = _stringOrNull(contactRes['phone'] ?? contactRes['mobile']);
          }
          if (mobile == null || mobile.isEmpty) {
            mobile = _stringOrNull(contactRes['mobile'] ?? contactRes['phone']);
          }
          if (email == null || email.isEmpty) {
            email = _stringOrNull(contactRes['email']);
          }
        }
      } catch (_) {}
    }

    final isPortal = profile?['is_portal'] == true ||
        profile?['share'] == true ||
        profile?['user_type'] == 'portal' ||
        session.scope == 'portal';

    final rawModules = profile?['installed_modules'];
    Map<String, dynamic> installedModules;
    if (rawModules is Map<String, dynamic>) {
      installedModules = rawModules;
    } else if (rawModules is Map) {
      installedModules = Map<String, dynamic>.from(rawModules);
    } else {
      // Nếu profile chưa có installed_modules, thử gọi discovery endpoint
      Map<String, dynamic>? discoveryModules;
      if (hasVMobile) {
        try {
          final discovery = await _client.getDiscovery();
          final dModules = discovery?['installed_modules'];
          if (dModules is Map<String, dynamic>) {
            discoveryModules = dModules;
          } else if (dModules is Map) {
            discoveryModules = Map<String, dynamic>.from(dModules);
          }
        } catch (_) {}
      }
      installedModules = discoveryModules ?? <String, dynamic>{
        'helpdesk': true,
        'mail': true,
        'project': true,
        'hr_attendance': !isPortal,
        'hr_timesheet': !isPortal,
      };
    }

    final metadata = <String, dynamic>{
      'display_name': name ?? login.split('@').first,
      'name': name ?? login.split('@').first,
      'db': session.db,
      'uid': session.uid.toString(),
      'has_v_mobile': hasVMobile,
      'is_portal': isPortal,
      'user_type': isPortal ? 'portal' : 'internal',
      'installed_modules': installedModules,
      if (profile?['vmobile_enabled'] != null)
        'vmobile_enabled': profile!['vmobile_enabled'] == true,
      if (profile?['is_admin'] == true ||
          profile?['is_superuser'] == true ||
          profile?['is_system'] == true)
        'is_admin': true,
      if (profile?['color_scheme'] != null || profile?['theme'] != null)
        'color_scheme': (profile?['color_scheme'] ?? profile?['theme']).toString(),
    };
    if (partnerId != null) metadata['partner_id'] = partnerId;
    if (companyName != null) metadata['company'] = companyName;
    if (function != null && function.isNotEmpty) {
      metadata['role'] = function;
      metadata['job_title'] = function;
      metadata['function'] = function;
    }
    if (phone != null && phone.isNotEmpty) metadata['phone'] = phone;
    if (mobile != null && mobile.isNotEmpty) metadata['mobile'] = mobile;
    if (email != null && email.isNotEmpty) metadata['email'] = email;
    metadata['login'] = login;
    if (department != null && department.isNotEmpty) metadata['department'] = department;
    if (partnerCompanyName != null && partnerCompanyName.isNotEmpty) {
      metadata['partner_company_name'] = partnerCompanyName;
    }

    // Xác định phân loại Database & Version
    final lowerDb = session.db.toLowerCase();
    final lowerUrl = session.baseUrl.toLowerCase();
    final is19 = lowerDb.contains('19') || lowerUrl.contains(':8079') || lowerUrl.contains('demo.vuahethong');
    final isCustomer = lowerDb.contains('client') || lowerDb.contains('customer');
    final dbTypeLabel = is19
        ? '🚀 Hệ thống v19 (Prod/Demo)'
        : (isCustomer ? '👥 Khách Hàng (Hệ thống v17)' : '🏢 Nội Bộ (Hệ thống v17)');

    // In Terminal Log trực quan để Sếp theo dõi Database đang hoạt động
    debugPrint('''
╔══════════════════════════════════════════════════════════════════╗
║ 🚀 [VCLOUD AUTH SUCCESS] ĐĂNG NHẬP THÀNH CÔNG                    ║
╠══════════════════════════════════════════════════════════════════╣
║ 👤 Tài khoản : $login (UID: ${session.uid})
║ 🗄️ Database  : ${session.db} [$dbTypeLabel]
║ 🏢 Công ty   : ${companyName ?? 'Mặc định'}
║ 🌐 Server URL: ${session.baseUrl}
║ 🔑 Auth Mode : ${session.scope != null && session.scope!.isNotEmpty ? session.scope : 'JWT/Session'}
╚══════════════════════════════════════════════════════════════════╝''');

    final localAvatar = await getLocalAvatar(session.uid.toString(), db: session.db);

    final isValidLocal = localAvatar != null &&
        localAvatar.trim().isNotEmpty &&
        localAvatar != 'false' &&
        localAvatar != 'null' &&
        (localAvatar.startsWith('data:image') ||
            localAvatar.startsWith('http://') ||
            localAvatar.startsWith('https://') ||
            localAvatar.startsWith('/'));

    // Ưu tiên:
    // 1. Avatar local người dùng tự tải lên
    // 2. avatar_url / avatar_128_url từ profile backend trả về (đối với DB có vmobile)
    // 3. Fallback theo chuẩn Mobile API /api/v1/mobile/avatar/res.users/$uid
    final serverAvatar = _stringOrNull(profile?['avatar_url'] ?? profile?['avatar_128_url'] ?? profile?['image_128_url']);

    var avatar = isValidLocal
        ? localAvatar
        : (serverAvatar != null && serverAvatar.isNotEmpty
            ? serverAvatar
            : (hasVMobile ? '/api/v1/mobile/avatar/res.users/${session.uid}' : ''));

    if (avatar.isNotEmpty &&
        !avatar.startsWith('data:image') &&
        !avatar.contains('access_token=') &&
        !avatar.contains('token=')) {
      final avatarUri = Uri.tryParse(avatar);
      final baseUri = Uri.tryParse(session.baseUrl);
      final isRelative = avatarUri != null && !avatarUri.hasScheme && avatarUri.host.isEmpty;
      final isSameOrigin = avatarUri != null &&
          baseUri != null &&
          avatarUri.hasScheme &&
          baseUri.hasScheme &&
          avatarUri.scheme.toLowerCase() == baseUri.scheme.toLowerCase() &&
          avatarUri.host.toLowerCase() == baseUri.host.toLowerCase() &&
          (avatarUri.hasPort ? avatarUri.port : (avatarUri.scheme.toLowerCase() == 'https' ? 443 : 80)) ==
              (baseUri.hasPort ? baseUri.port : (baseUri.scheme.toLowerCase() == 'https' ? 443 : 80));
      if (isRelative || isSameOrigin) {
        final sep = avatar.contains('?') ? '&' : '?';
        avatar = '$avatar${sep}access_token=${session.accessToken}';
      }
    }

    metadata['avatar_url'] = avatar;

    final resolvedEmail =
        (email != null && email.isNotEmpty) ? email : login;

    return AuthUser(
      id: session.uid.toString(),
      email: resolvedEmail,
      userMetadata: metadata,
    );
  }

  Future<Map<String, dynamic>?> _currentUserProfile(int uid) async {
    try {
      final res = await _client.currentUserProfile();
      if (res != null) return res;
    } catch (e, st) {
      debugPrint(
          '[AuthRepository._currentUserProfile] /auth/me failed: $e\n$st');
      try {
        await _client.refreshSession();
        final res = await _client.currentUserProfile();
        if (res != null) return res;
      } catch (e2, st2) {
        debugPrint(
            '[AuthRepository._currentUserProfile] refreshSession + retry failed: $e2\n$st2');
      }
    }
    try {
      final res = await _client.get(
        '/api/v1/res.users/$uid',
        query: const <String, Object?>{'fields': 'id,login,name,partner_id'},
      );
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (e, st) {
      debugPrint(
          '[AuthRepository._currentUserProfile] /api/v1/res.users/$uid failed: $e\n$st');
    }
    try {
      final res = await _client.get(
        '/api/v1/res.users',
        query: const <String, Object?>{'fields': 'id,login,name,partner_id'},
      );
      final users = (res as List? ?? const <dynamic>[])
          .whereType<Map>()
          .map((user) => Map<String, dynamic>.from(user));
      for (final user in users) {
        if (user['id']?.toString() == uid.toString()) return user;
      }
    } catch (e, st) {
      debugPrint(
          '[AuthRepository._currentUserProfile] /api/v1/res.users list failed: $e\n$st');
    }
    return null;
  }

  static String? _many2OneId(Object? value) {
    if (value == null || value == false) return null;
    if (value is List && value.isNotEmpty) return value.first.toString();
    if (value is Map && value['id'] != null) return value['id'].toString();
    final text = value.toString();
    return text.isEmpty ? null : text;
  }

  static String? _stringOrNull(Object? value) {
    if (value == null || value == false) return null;
    final text = value.toString();
    return text.isEmpty ? null : text;
  }
}
