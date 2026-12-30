import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// CloudBase 环境配置（支持编译期注入与应用内动态更换环境 ID）。
///
/// 安全模型：
/// - App 只持有 envId（等价公开标识，可内置或由用户在云服务账号页更换）；
/// - 所有云操作用终端用户的 access_token（匿名/手机号登录获得），
///   **不再有任何对象存储 AK/SK 出现在客户端**。
class CloudBaseConfig {
  CloudBaseConfig._();

  /// 默认环境 ID（可通过 `--dart-define=CHONGJI_ENV_ID=xxx` 覆盖）。
  static const String defaultEnvId = String.fromEnvironment(
    'CHONGJI_ENV_ID',
    defaultValue: 'chongji-sw-d8gaeo8f4362b6efc',
  );

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _kEnvId = 'chongji.cb.envId';

  static String? _customEnvId;
  static bool _loaded = false;

  /// 当前生效的环境 ID（优先使用用户在设置中保存的自定义环境 ID）。
  static String get envId => (_customEnvId != null && _customEnvId!.isNotEmpty)
      ? _customEnvId!
      : defaultEnvId;

  /// 是否使用了自定义覆盖的环境 ID。
  static bool get hasCustomEnvId =>
      _customEnvId != null && _customEnvId!.isNotEmpty;

  /// 是否已配置（引导设置页据此显示云服务入口）。
  static bool get configured => envId.isNotEmpty && envId != 'CHONGJI_ENV_ID';

  /// HTTP API 网关（国内站）。
  static String get gateway => 'https://$envId.api.tcloudbasegateway.com';

  /// 从用户输入（纯 envId 或完整网关 URL）提取合法的环境 ID；非法返回 null。
  static String? parseEnvId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final urlMatch = RegExp(
      r'https?://([a-zA-Z0-9][a-zA-Z0-9_-]{2,63})\.api\.tcloudbasegateway\.com',
      caseSensitive: false,
    ).firstMatch(trimmed);
    final candidate = urlMatch != null ? urlMatch.group(1)! : trimmed;
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{2,63}$').hasMatch(candidate)) {
      return null;
    }
    return candidate;
  }

  /// 冷启动读取持久化的自定义环境 ID（幂等）。
  static Future<void> loadSaved() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final saved = await _storage.read(key: _kEnvId);
      final parsed = saved == null ? null : parseEnvId(saved);
      if (parsed != null) {
        _customEnvId = parsed;
      }
    } catch (_) {}
  }

  /// 保存或重置环境 ID（传 null 或空串恢复内置默认环境）。
  static Future<void> saveCustomEnvId(String? nextEnvId) async {
    _loaded = true;
    if (nextEnvId == null || nextEnvId.trim().isEmpty) {
      _customEnvId = null;
      await _storage.delete(key: _kEnvId);
      return;
    }
    final parsed = parseEnvId(nextEnvId);
    if (parsed == null) {
      throw CbException('环境 ID 格式不正确（示例：chongji-xxxx）');
    }
    if (parsed == defaultEnvId) {
      _customEnvId = null;
      await _storage.delete(key: _kEnvId);
      return;
    }
    _customEnvId = parsed;
    await _storage.write(key: _kEnvId, value: parsed);
  }

  /// 仅供测试重置内存状态。
  static void debugSetCustomEnvId(String? value) {
    _loaded = true;
    _customEnvId = value;
  }
}

/// 统一错误（带错误码，便于按场景提示）。
class CbException implements Exception {
  CbException(this.message, {this.code});
  final String message;
  final String? code;

  /// 需要图形验证码（发短信触发风控时）。
  bool get captchaRequired => code == 'captcha_required';

  /// 云环境到期/欠费被隔离（402 ENV_ISOLATED）：整站不可用，
  /// **不是**登录态问题——UI 不能提示「请重新登录」。
  bool get envIsolated => code == CbClient.envIsolatedCode;

  /// 云环境不存在或隔离超期已销毁（404 INVALID_ENV）：需要更换环境 ID。
  bool get envInvalid => code == CbClient.envInvalidCode;

  /// 云环境整体不可用（隔离欠费或环境已销毁失效）。
  bool get serviceUnavailable => envIsolated || envInvalid;

  @override
  String toString() => message;
}

/// 设备 ID：首次随机生成，持久化（匿名登录与 CloudBase 设备语义对齐）。
class CbDeviceId {
  CbDeviceId._();
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _key = 'chongji.cb.deviceId';
  static String? _cached;

  static Future<String> get() async {
    if (_cached != null) return _cached!;
    var id = await _storage.read(key: _key);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id =
          'dev-${List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join()}';
      await _storage.write(key: _key, value: id);
    }
    _cached = id;
    return id;
  }
}

/// CloudBase HTTP API 极简客户端（App 侧只用 auth + nosql + storage 三块）。
///
/// Token 生命周期：access_token（2h）过期自动用 refresh_token 续，
/// 续期失败（refresh 失效）回调 [onSessionExpired] 让上层走重新登录。
class CbClient {
  CbClient({http.Client? inner}) : _inner = inner ?? http.Client();

  final http.Client _inner;

  /// 单请求超时：弱网/网关挂起时保证 UI 能恢复（20s 后报可读错误）。
  static const _timeout = Duration(seconds: 20);

  Future<http.Response> _hPost(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    try {
      return await _inner
          .post(uri, headers: headers, body: body)
          .timeout(
            _timeout,
            onTimeout: () => throw CbException('网络超时，请检查网络后重试'),
          );
    } catch (e) {
      return guardNet(e);
    }
  }

  Future<http.Response> _hGet(Uri uri, {Map<String, String>? headers}) async {
    try {
      return await _inner
          .get(uri, headers: headers)
          .timeout(
            _timeout,
            onTimeout: () => throw CbException('网络超时，请检查网络后重试'),
          );
    } catch (e) {
      return guardNet(e);
    }
  }

  Future<http.Response> _hPut(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    try {
      return await _inner
          .put(uri, headers: headers, body: body)
          .timeout(
            _timeout,
            onTimeout: () => throw CbException('网络超时，请检查网络后重试'),
          );
    } catch (e) {
      return guardNet(e);
    }
  }

  Future<http.Response> _hPatch(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    try {
      return await _inner
          .patch(uri, headers: headers, body: body)
          .timeout(
            _timeout,
            onTimeout: () => throw CbException('网络超时，请检查网络后重试'),
          );
    } catch (e) {
      return guardNet(e);
    }
  }

  Future<http.Response> _hDelete(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    try {
      return await _inner
          .delete(uri, headers: headers)
          .timeout(
            _timeout,
            onTimeout: () => throw CbException('网络超时，请检查网络后重试'),
          );
    } catch (e) {
      return guardNet(e);
    }
  }

  /// SocketException → 友好文案（无网/DNS 劫持/代理拦截统一提示）。
  static T guardNet<T>(Object e) {
    if (e is CbException) {
      throw e;
    }
    if (e is http.ClientException || '$e'.contains('SocketException')) {
      throw CbException('网络连接失败：请检查网络或关闭代理/VPN 后重试');
    }
    throw CbException('$e');
  }

  String? _accessToken;
  String? _refreshToken;
  DateTime _expiry = DateTime.fromMillisecondsSinceEpoch(0);
  String? _sub; // 用户唯一 ID

  /// 发短信验证码时服务端返回的 `is_user` 提示（true=已注册，false=新用户）。
  final Map<String, bool> _verificationIsUser = {};

  /// 最近一次请求是否撞上云环境不可用（402 隔离 / 404 环境不存在或已销毁）。
  /// 用于区分「token 真过期」和「整个云环境不可用」——后者提示重登毫无意义。
  String? _envDownCode;

  static const envIsolatedCode = 'env_isolated';
  static const envInvalidCode = 'env_invalid';

  static const _envIsolatedMsg =
      '云服务环境已到期/欠费被隔离，暂时无法登录与同步。'
      '请到腾讯云开发控制台为该环境续费，或在本页更换新环境 ID；本机数据不受影响。';

  static String _envInvalidMsg() =>
      '当前云开发环境（${CloudBaseConfig.envId}）不存在或已到期回收，'
      '请在腾讯云开发控制台新建环境并在本页「环境配置」中填入新的环境 ID；本机数据不受影响。';

  /// 冷启动「恢复上次会话」的 Future（幂等缓存）。
  /// 必须在任何会发请求的入口前完成，否则恢复还没跑完就先匿名登录、
  /// 把已登录的账号顶掉（表现为"登录态时有时无"）。
  Future<void>? _restoring;

  /// 冷启动恢复会话（幂等）。main/provider 只负责点火，真正等在这里。
  Future<void> restoreOnce() => _restoring ??= restoreSession();

  /// 会话过期回调（登录页监听后引导重登）。
  void Function()? onSessionExpired;

  String? get sub => _sub;
  bool get isLoggedIn => _accessToken != null;

  /// 当前会话是否为正式账号（邮箱 / 用户名 / 手机号），null = 还不确定。
  /// 旧版没存标记，或把正式账号误存成 `anon`，恢复时都按「不确定」处理。
  /// 只有确定是匿名的会话，失效后才能静默重新匿名登录，
  /// 否则用户的家庭成员身份和动态会「换了个人」。
  bool? _formalSession;
  bool get isFormalSession => _formalSession == true;

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _kAccess = 'chongji.cb.access';
  static const _kRefresh = 'chongji.cb.refresh';
  static const _kExpiry = 'chongji.cb.expiry';
  static const _kSub = 'chongji.cb.sub';
  static const _kKind = 'chongji.cb.kind';

  // ---------- 会话持久化与环境切换 ----------

  Future<void> saveSession() async {
    if (_accessToken == null) return;
    await _storage.write(key: _kAccess, value: _accessToken);
    await _storage.write(key: _kRefresh, value: _refreshToken ?? '');
    await _storage.write(key: _kExpiry, value: _expiry.toIso8601String());
    await _storage.write(key: _kSub, value: _sub ?? '');
    await _storage.write(key: _kKind, value: switch (_formalSession) {
      true => 'formal',
      false => 'anonymous',
      null => '',
    });
  }

  Future<bool> restoreSession() async {
    await CloudBaseConfig.loadSaved();
    final a = await _storage.read(key: _kAccess);
    final r = await _storage.read(key: _kRefresh);
    final e = await _storage.read(key: _kExpiry);
    final s = await _storage.read(key: _kSub);
    if (a == null || a.isEmpty) return false;
    _formalSession = switch (await _storage.read(key: _kKind)) {
      'formal' || 'phone' => true,
      'anonymous' => false,
      _ => null,
    };
    _accessToken = a;
    _refreshToken = r;
    _sub = (s == null || s.isEmpty) ? _extractJwtSub(a) : s;
    _expiry = e != null
        ? DateTime.tryParse(e) ?? DateTime.now()
        : DateTime.now();
    return true;
  }

  Future<void> clearSession() async {
    _accessToken = null;
    _refreshToken = null;
    _sub = null;
    _formalSession = null;
    _expiry = DateTime.fromMillisecondsSinceEpoch(0);
    await _storage.delete(key: _kAccess);
    await _storage.delete(key: _kRefresh);
    await _storage.delete(key: _kExpiry);
    await _storage.delete(key: _kSub);
    await _storage.delete(key: _kKind);
  }

  /// 动态切换 CloudBase 环境 ID；若环境发生变更则自动清理旧环境的登录令牌。
  Future<void> switchEnvId(String? nextEnvId) async {
    await CloudBaseConfig.loadSaved();
    final prev = CloudBaseConfig.envId;
    await CloudBaseConfig.saveCustomEnvId(nextEnvId);
    _envDownCode = null;
    _verificationIsUser.clear();
    if (CloudBaseConfig.envId != prev) {
      await clearSession();
    }
  }

  void _applyTokenResponse(Map<String, dynamic> json) {
    _envDownCode = null;
    final tokenObj = json['session'] is Map<String, dynamic>
        ? json['session'] as Map<String, dynamic>
        : json;
    _accessToken = tokenObj['access_token'] as String? ?? _accessToken;
    _refreshToken = tokenObj['refresh_token'] as String? ?? _refreshToken;
    String? nextSub = tokenObj['sub'] as String? ?? json['sub'] as String?;
    if ((nextSub == null || nextSub.isEmpty) && json['user'] is Map) {
      final u = json['user'] as Map;
      nextSub = (u['sub'] ?? u['id'])?.toString();
    }
    nextSub ??= _extractJwtSub(_accessToken);
    if (nextSub != null && nextSub.isNotEmpty) {
      _sub = nextSub;
    }
    final expiresIn = tokenObj['expires_in'] ?? json['expires_in'];
    final secs = expiresIn is int
        ? expiresIn
        : int.tryParse('$expiresIn') ?? 7200;
    // 提前 5 分钟视为过期，避免边界请求 401。
    _expiry = DateTime.now().add(Duration(seconds: max(0, secs - 300)));
  }

  static String? _extractJwtSub(String? jwt) {
    if (jwt == null || jwt.isEmpty) return null;
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      var payload = parts[1];
      payload += '=' * ((4 - payload.length % 4) % 4);
      final map = jsonDecode(utf8.decode(base64Url.decode(payload)));
      if (map is Map &&
          map['sub'] is String &&
          (map['sub'] as String).isNotEmpty) {
        return map['sub'] as String;
      }
    } catch (_) {}
    return null;
  }

  /// 清洗并校验中国大陆手机号，统一格式化为 CloudBase Auth v1 要求的 `+86 13800138000`。
  static String normalizeCnPhone(String raw) {
    var cleaned = raw.trim().replaceAll(RegExp(r'[\s\-()]'), '');
    if (cleaned.startsWith('+86')) {
      cleaned = cleaned.substring(3);
    } else if (cleaned.startsWith('0086')) {
      cleaned = cleaned.substring(4);
    } else if (cleaned.length == 13 && cleaned.startsWith('861')) {
      cleaned = cleaned.substring(2);
    }
    if (!RegExp(r'^1[3-9]\d{9}$').hasMatch(cleaned)) {
      throw CbException('请输入有效的 11 位中国大陆手机号', code: 'invalid_phone_number');
    }
    return '+86 $cleaned';
  }

  static final _emailRe = RegExp(
    r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?)*\.[A-Za-z]{2,}$',
  );

  /// 清洗并校验邮箱：去首尾空白（含全角空格）、统一小写；非法抛 `invalid_email`。
  static String normalizeEmail(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\s\u3000]'), '').toLowerCase();
    if (cleaned.length > 254 || !_emailRe.hasMatch(cleaned)) {
      throw CbException('请输入有效的邮箱地址', code: 'invalid_email');
    }
    return cleaned;
  }

  static final _usernameRe = RegExp(r'^[a-z][0-9a-z_-]{5,24}$');

  /// 用户名规则（与服务端 SignUpRequest.Username 正则一致）：6–25 位、小写字母开头、仅小写字母/数字/_/-。
  static const usernameRuleText = '用户名需 6–25 位，小写字母开头，只能包含小写字母、数字、_ 或 -';

  /// 注册密码规则（客户端比服务端 4–60 位更严，避免弱口令）。
  static const passwordRuleText = '密码需 8–60 位，且同时包含字母和数字';

  /// 清洗并校验用户名：去空白、转小写；非法抛 `invalid_username`。
  static String normalizeUsername(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\s\u3000]'), '').toLowerCase();
    if (!_usernameRe.hasMatch(cleaned)) {
      throw CbException(usernameRuleText, code: 'invalid_username');
    }
    return cleaned;
  }

  /// 注册密码强度校验：返回错误文案，合规返回 null。
  static String? checkNewPassword(String pwd) {
    if (pwd.length < 8 || pwd.length > 60) return passwordRuleText;
    if (!RegExp(r'[A-Za-z]').hasMatch(pwd) || !RegExp(r'\d').hasMatch(pwd)) {
      return passwordRuleText;
    }
    return null;
  }

  /// 匿名登录（设备一号一用户）。
  /// 注意：认证类接口（登录/验证码）本身无 token，走 [_postAnon] 裸通道，
  /// 不能用 [_post]（它会先 _ensureToken → 未登录时死锁）。
  Future<void> signInAnonymously() async {
    await CloudBaseConfig.loadSaved();
    final resp = await _postAnon(
      '/auth/v1/signin/anonymously',
      headers: {'x-device-id': await CbDeviceId.get()},
    );
    _applyTokenResponse(resp);
    _formalSession = false;
    await saveSession();
  }

  /// 确保会话可用：未登录→匿名登录；token 过期→先试 refresh。
  ///
  /// 续期没成功要分清原因：断网/服务端临时故障只报错，保留原身份；
  /// 服务端明确拒绝时，匿名会话重新匿名登录（设备号稳定），
  /// 正式账号要求用户重新登录，不静默换成匿名身份。
  Future<void> ensureSession() async {
    await restoreOnce(); // 先等冷启动恢复，别把已登录身份匿名化
    if (_accessToken != null && DateTime.now().isBefore(_expiry)) return;
    if (await _refresh()) return;
    if (_envDownCode != null) _throwKnownEnvDown(_envDownCode!);
    if (_accessToken != null) {
      if (_refreshUnavailable) throw CbException('网络不稳定，暂时无法连接云服务，请稍后重试');
      if (_formalSession != false) {
        onSessionExpired?.call();
        throw CbException('登录已过期，请重新登录', code: 'unauthorized');
      }
    }
    await signInAnonymously();
  }

  /// 获取图形验证码（供发短信触发 `captcha_required` 风控时由用户手动输入校验）。
  /// 返回 RFC 2397 `data:image/...;base64,...` 图片串与配套 `token`。
  Future<({String imageDataUri, String token})> fetchImageCaptcha() async {
    await CloudBaseConfig.loadSaved();
    final resp = await _postAnon(
      '/auth/v1/captcha/data',
      headers: {'x-device-id': await CbDeviceId.get()},
    );
    final data = resp['data'] as String?;
    final token = resp['token'] as String?;
    if (data == null || data.isEmpty || token == null || token.isEmpty) {
      throw CbException('获取图形验证码失败，请稍后重试');
    }
    return (imageDataUri: data, token: token);
  }

  /// 校验用户手动输入的图形验证码，换取 `x-captcha-token`。
  Future<String> verifyImageCaptcha({
    required String token,
    required String key,
  }) async {
    await CloudBaseConfig.loadSaved();
    final trimmed = key.trim();
    if (trimmed.isEmpty) throw CbException('请输入图片中的验证码');
    final resp = await _postAnon(
      '/auth/v1/captcha/data/verify',
      headers: {'x-device-id': await CbDeviceId.get()},
      body: {'token': token, 'key': trimmed},
    );
    final ct = resp['captcha_token'] as String?;
    if (ct == null || ct.isEmpty) {
      throw CbException('图形验证码校验失败，请重试');
    }
    return ct;
  }

  /// 发送短信验证码（登录/注册一体；target=ANY 不要求账号已存在）。
  ///
  /// 返回 `verification_id`——校验验证码时必须回传（服务端据此定位本次
  /// 验证会话），同时缓存服务端返回的 `is_user` 以便后续直达 signin 或 signup。
  ///
  /// ⚠️ 2026-11 起云开发自带短信包与默认签名已下线：未配置自定义短信服务商的环境
  /// 仍会返回 verification_id，但短信实际不会下发。默认登录方式已改为邮箱验证码。
  Future<String> sendSmsCode(String phone, {String? captchaToken}) async {
    await CloudBaseConfig.loadSaved();
    return _sendVerification({
      'phone_number': normalizeCnPhone(phone),
    }, captchaToken: captchaToken);
  }

  /// 发送邮箱验证码（登录/注册一体；需在控制台开启「邮箱验证码登录」并配置发件 SMTP）。
  Future<String> sendEmailCode(String email, {String? captchaToken}) async {
    await CloudBaseConfig.loadSaved();
    return _sendVerification({
      'email': normalizeEmail(email),
    }, captchaToken: captchaToken);
  }

  /// 发码公共实现：[identity] 为 `{'phone_number': ...}` 或 `{'email': ...}`。
  Future<String> _sendVerification(
    Map<String, String> identity, {
    String? captchaToken,
  }) async {
    final resp = await _postAnon(
      '/auth/v1/verification',
      headers: {
        'x-device-id': await CbDeviceId.get(),
        if (captchaToken != null && captchaToken.isNotEmpty)
          'x-captcha-token': captchaToken,
      },
      body: {'target': 'ANY', ...identity},
    );
    final id = resp['verification_id'] as String?;
    if (id == null || id.isEmpty) {
      throw CbException(
        (resp['message'] ?? resp['error_description'] ?? '验证码发送失败').toString(),
      );
    }
    if (resp['is_user'] is bool) {
      _verificationIsUser[id] = resp['is_user'] as bool;
    } else {
      _verificationIsUser.remove(id);
    }
    return id;
  }

  /// 校验验证码 → verification_token。
  ///
  /// 参数是 [verificationId]（发码接口返回）+ 用户输入的 [code]——
  /// 服务端按 id 定位验证会话，不认手机号。
  Future<String> _verifyCode(String verificationId, String code) async {
    try {
      final resp = await _postAnon(
        '/auth/v1/verification/verify',
        body: {
          'verification_id': verificationId,
          'verification_code': code.trim(),
        },
      );
      final t = resp['verification_token'] as String?;
      if (t == null || t.isEmpty) throw CbException('验证码校验失败');
      return t;
    } on CbException catch (e) {
      // 仅在验证码真过期/会话失效时标记 verification_stale（引导重新发码）；
      // 单纯输错一位数字保留 verificationId，允许用户在 10 分钟有效期内立刻重输。
      final c = (e.code ?? '').toLowerCase();
      final stale =
          c == 'phone_code_notfound_or_expired' ||
          c == 'code_expired' ||
          e.message.contains('过期') ||
          e.message.contains('失效');
      if (stale) {
        _verificationIsUser.remove(verificationId);
        throw CbException(e.message, code: 'verification_stale');
      }
      rethrow;
    }
  }

  static bool _isUserNotFoundError(CbException e) {
    final c = (e.code ?? '').toLowerCase();
    final m = e.message.toLowerCase();
    // 「登录方式未开启」(provider xxx not found) 不是用户不存在，不能降级去注册。
    if (m.contains('provider') || e.message.contains('尚未开启')) return false;
    return c.contains('user_not_found') ||
        c.contains('not_found') ||
        c.contains('not_exist') ||
        c.contains('not exist') ||
        m.contains('not exist') ||
        m.contains('not found') ||
        e.message.contains('用户不存在') ||
        e.message.contains('账号不存在') ||
        e.message.contains('尚未注册') ||
        e.message.contains('未注册');
  }

  static bool _isUserAlreadyExistsError(CbException e) {
    final c = (e.code ?? '').toLowerCase();
    final m = e.message.toLowerCase();
    return c.contains('already_exists') ||
        c.contains('phone_already_exists') ||
        c.contains('already') ||
        m.contains('already') ||
        e.message.contains('已注册') ||
        e.message.contains('已被注册') ||
        e.message.contains('已存在');
  }

  /// 手机号验证码登录 / 注册 / 匿名转正一体。
  ///
  /// - 若发码阶段服务端明确返回 `is_user == false`，优先直连 `/auth/v1/signup`，
  ///   避免先撞一次 `/auth/v1/signin` 失败导致单次 `verification_token` 失效；
  /// - 若当前处于本机匿名登录态（[upgradeAnonymous] 为 true），注册时附带
  ///   `anonymous_token` 以保留原匿名账号 `sub`（家庭成员归属不断链）。
  Future<void> signInWithPhoneCode(
    String verificationId,
    String code,
    String phone, {
    bool upgradeAnonymous = false,
  }) async {
    await CloudBaseConfig.loadSaved();
    await _signInWithVerification(verificationId, code, {
      'phone_number': normalizeCnPhone(phone),
    }, upgradeAnonymous: upgradeAnonymous);
  }

  /// 邮箱验证码登录 / 注册 / 匿名转正一体（流程与手机号完全一致，仅注册体换成 `email`）。
  Future<void> signInWithEmailCode(
    String verificationId,
    String code,
    String email, {
    bool upgradeAnonymous = false,
  }) async {
    await CloudBaseConfig.loadSaved();
    await _signInWithVerification(verificationId, code, {
      'email': normalizeEmail(email),
    }, upgradeAnonymous: upgradeAnonymous);
  }

  /// 验证码登录公共实现：[identity] 为 `{'phone_number': ...}` 或 `{'email': ...}`。
  Future<void> _signInWithVerification(
    String verificationId,
    String code,
    Map<String, String> identity, {
    required bool upgradeAnonymous,
  }) async {
    final isUserHint = _verificationIsUser[verificationId];
    final vt = await _verifyCode(verificationId, code);
    _verificationIsUser.remove(verificationId);

    final anonToken =
        (upgradeAnonymous &&
            _accessToken != null &&
            _accessToken!.isNotEmpty &&
            DateTime.now().isBefore(_expiry))
        ? _accessToken
        : null;

    Future<Map<String, dynamic>> doSignIn() =>
        _postAnon('/auth/v1/signin', body: {'verification_token': vt});

    Future<Map<String, dynamic>> doSignUp() async {
      if (anonToken != null) {
        try {
          return await _postAnon(
            '/auth/v1/signup',
            body: {
              ...identity,
              'verification_token': vt,
              'anonymous_token': anonToken,
            },
          );
        } on CbException catch (e) {
          // 若是账号已注册，交由外层回退 signin；若是 anonymous_token 不被接受则去参重试。
          if (_isUserAlreadyExistsError(e)) rethrow;
        }
      }
      return _postAnon(
        '/auth/v1/signup',
        body: {...identity, 'verification_token': vt},
      );
    }

    if (isUserHint == false) {
      try {
        final resp = await doSignUp();
        _applyTokenResponse(resp);
        _formalSession = true;
        await saveSession();
        return;
      } on CbException catch (e) {
        if (!_isUserAlreadyExistsError(e)) rethrow;
        final resp = await doSignIn();
        _applyTokenResponse(resp);
        _formalSession = true;
        await saveSession();
        return;
      }
    }

    try {
      final resp = await doSignIn();
      _applyTokenResponse(resp);
      _formalSession = true;
      await saveSession();
    } on CbException catch (e) {
      if (!_isUserNotFoundError(e)) rethrow;
      try {
        final resp = await doSignUp();
        _applyTokenResponse(resp);
        _formalSession = true;
        await saveSession();
      } on CbException catch (e2) {
        if (_isUserAlreadyExistsError(e2)) {
          final resp = await doSignIn();
          _applyTokenResponse(resp);
          _formalSession = true;
          await saveSession();
        } else {
          rethrow;
        }
      }
    }
  }

  // ---------- 用户名密码 ----------

  /// 用户名密码登录（`POST /auth/v1/signin {username, password}`）。
  /// 只校验非空，不套注册强度规则——历史账号的密码可能不满足新规则。
  Future<void> signInWithPassword(String username, String password) async {
    await CloudBaseConfig.loadSaved();
    final u = normalizeUsername(username);
    if (password.isEmpty) throw CbException('请输入密码', code: 'empty_password');
    final resp = await _postAnon(
      '/auth/v1/signin',
      headers: {'x-device-id': await CbDeviceId.get()},
      body: {'username': u, 'password': password},
    );
    _applyTokenResponse(resp);
    _formalSession = true;
    await saveSession();
  }

  /// 用户名密码注册（`POST /auth/v1/signup {username, password}`）。
  ///
  /// [upgradeAnonymous] 为 true 且当前匿名会话有效时附带 `anonymous_token`，
  /// 保留原匿名 `sub`（家庭成员归属不断链）；服务端不接受该参数时去参重试。
  Future<void> signUpWithPassword(
    String username,
    String password, {
    bool upgradeAnonymous = false,
  }) async {
    await CloudBaseConfig.loadSaved();
    final u = normalizeUsername(username);
    final pwdErr = checkNewPassword(password);
    if (pwdErr != null) throw CbException(pwdErr, code: 'weak_password');
    final anonToken =
        (upgradeAnonymous &&
            _accessToken != null &&
            _accessToken!.isNotEmpty &&
            DateTime.now().isBefore(_expiry))
        ? _accessToken
        : null;
    final headers = {'x-device-id': await CbDeviceId.get()};
    final body = {'username': u, 'password': password};

    Map<String, dynamic> resp;
    try {
      if (anonToken != null) {
        try {
          resp = await _postAnon(
            '/auth/v1/signup',
            headers: headers,
            body: {...body, 'anonymous_token': anonToken},
          );
        } on CbException catch (e) {
          if (_isUserAlreadyExistsError(e)) rethrow;
          resp = await _postAnon(
            '/auth/v1/signup',
            headers: headers,
            body: body,
          );
        }
      } else {
        resp = await _postAnon('/auth/v1/signup', headers: headers, body: body);
      }
    } on CbException catch (e) {
      if (_isUserAlreadyExistsError(e)) {
        throw CbException('用户名「$u」已被占用，请换一个或直接登录', code: e.code);
      }
      rethrow;
    }
    _applyTokenResponse(resp);
    _formalSession = true;
    await saveSession();
  }

  /// 登出。
  Future<void> signOut() async {
    if (_accessToken == null) return;
    try {
      await _post('/auth/v1/user/signout');
    } catch (_) {} // 登出失败也清本地
    await clearSession();
  }

  /// 账号信息（含 phone_number，无则匿名）。
  Future<Map<String, dynamic>> profile() async {
    await restoreOnce();
    final me = await _get('/auth/v1/user/me');
    // 顺带认定会话性质：补上旧版没存或存错的标记。
    final formal = ['username', 'email', 'phone_number'].any((k) {
      final v = me[k];
      return v is String && v.trim().isNotEmpty;
    });
    if (formal || me['is_anonymous'] == true) {
      final next = me['is_anonymous'] != true;
      if (_formalSession != next) {
        _formalSession = next;
        await saveSession();
      }
    }
    return me;
  }

  // ---------- 请求基建 ----------

  Future<String> _ensureToken() async {
    await restoreOnce();
    if (_accessToken == null) throw CbException('未登录');
    if (DateTime.now().isBefore(_expiry)) return _accessToken!;
    final ok = await _refresh();
    if (!ok) {
      // 环境隔离或环境失效导致的续期失败：如实报环境问题，别误导用户重登。
      if (_envDownCode != null) _throwKnownEnvDown(_envDownCode!);
      if (_refreshUnavailable) throw CbException('网络不稳定，暂时无法连接云服务，请稍后重试');
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    return _accessToken!;
  }

  /// 最近一次续期失败是否只是网络/服务端临时故障（凭证本身未被拒绝）。
  bool _refreshUnavailable = false;
  Future<bool>? _refreshing;

  /// 续期（单飞）：refresh_token 可能一次性有效，并发续期会互相作废。
  Future<bool> _refresh() =>
      _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<bool> _doRefresh() async {
    _refreshUnavailable = false;
    final r = _refreshToken;
    if (r == null || r.isEmpty) return false;
    try {
      final resp = await _hPost(
        Uri.parse('${CloudBaseConfig.gateway}/auth/v1/token'),
        headers: {
          'Content-Type': 'application/json',
          'x-device-id': await CbDeviceId.get(),
        },
        body: jsonEncode({'grant_type': 'refresh_token', 'refresh_token': r}),
      );
      final envErr = _detectEnvDownCode(resp);
      if (envErr != null) {
        _envDownCode = envErr;
        return false;
      }
      if (resp.statusCode != 200) {
        _refreshUnavailable =
            resp.statusCode >= 500 || resp.statusCode == 429;
        return false;
      }
      _envDownCode = null;
      _applyTokenResponse(jsonDecode(resp.body) as Map<String, dynamic>);
      await saveSession();
      return true;
    } catch (_) {
      _refreshUnavailable = true;
      return false;
    }
  }

  /// 检测云环境级故障：
  /// - `402` / `ENV_ISOLATED` / `SERVICE_CHARGE_OVERDUE` / `ENV_SUSPENDED` → 欠费或到期隔离
  /// - `INVALID_ENV` / `INVALID_ENV_STATUS` / `ENV_ABNORMAL` → 环境不存在或隔离超期已被销毁
  static String? _detectEnvDownCode(http.Response resp) {
    final body = resp.body;
    if (resp.statusCode == 402 ||
        body.contains('ENV_ISOLATED') ||
        body.contains('SERVICE_CHARGE_OVERDUE') ||
        body.contains('ENV_SUSPENDED')) {
      return envIsolatedCode;
    }
    if (body.contains('"INVALID_ENV"') ||
        body.contains('"INVALID_ENV_STATUS"') ||
        body.contains('"ENV_ABNORMAL"')) {
      return envInvalidCode;
    }
    return null;
  }

  Never _throwKnownEnvDown(String downCode) {
    _envDownCode = downCode;
    if (downCode == envInvalidCode) {
      throw CbException(_envInvalidMsg(), code: envInvalidCode);
    }
    throw CbException(_envIsolatedMsg, code: envIsolatedCode);
  }

  void _checkEnvStatus(http.Response resp) {
    final down = _detectEnvDownCode(resp);
    if (down != null) _throwKnownEnvDown(down);
  }

  Future<Map<String, dynamic>> _post(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    final token = await _ensureToken();
    final resp = await _hPost(
      Uri.parse('${CloudBaseConfig.gateway}$path'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        if (headers != null) ...headers,
      },
      body: body == null ? '{}' : jsonEncode(body),
    );
    return _decode(resp, path: path);
  }

  /// 匿名通道：认证类接口（登录/发验证码/校验/图形验证码）专用——无 Authorization 头。
  /// 这些接口在拿到 token 之前调用，天然不能携带 token，且 401 代表认证参数失败而非会话过期。
  Future<Map<String, dynamic>> _postAnon(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    final resp = await _hPost(
      Uri.parse('${CloudBaseConfig.gateway}$path'),
      headers: {
        'Content-Type': 'application/json',
        if (headers != null) ...headers,
      },
      body: body == null ? '{}' : jsonEncode(body),
    );
    return _decode(resp, path: path, isAuthFlow: true);
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String>? headers,
  }) async {
    final token = await _ensureToken();
    final resp = await _hGet(
      Uri.parse('${CloudBaseConfig.gateway}$path'),
      headers: {
        'Authorization': 'Bearer $token',
        if (headers != null) ...headers,
      },
    );
    return _decode(resp, path: path);
  }

  Map<String, dynamic> _decode(
    http.Response resp, {
    String? path,
    bool isAuthFlow = false,
  }) {
    // 环境级故障（402 隔离 / 404 INVALID_ENV）优先判定：可能发生在任何接口（含登录）。
    _checkEnvStatus(resp);
    if (!isAuthFlow && resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(resp.body.isEmpty ? '{}' : resp.body);
      json = decoded is Map<String, dynamic>
          ? decoded
          : <String, dynamic>{'message': '$decoded'};
    } catch (_) {
      // 非 JSON body（网关 404 页面/代理拦截页）：带上路径与状态码便于定位。
      final preview = resp.body.length > 60
          ? '${resp.body.substring(0, 60)}…'
          : resp.body;
      throw CbException(
        '服务异常（${resp.statusCode}${path == null ? '' : ' · $path'}）'
        '${preview.isEmpty ? '' : '：$preview'}',
      );
    }
    if (resp.statusCode >= 400) {
      // 兼容网关错误结构 {code, message} 与 Auth v1 OAuth2 错误结构 {error, error_code, error_description}。
      final rawCode = json['code'] ?? json['error'];
      String? code = rawCode?.toString();
      final errNum = json['error_code'];
      if ((code == null || code.isEmpty) && errNum != null) {
        code = '$errNum';
      }
      final rawMsg =
          (json['message'] ?? json['error_description'] ?? json['error'] ?? '')
              .toString();
      if (errNum == 4028 || (code ?? '').toLowerCase() == 'captcha_required') {
        code = 'captcha_required';
      }
      throw CbException(
        _friendlyMsg(code, rawMsg, status: resp.statusCode, errorCode: errNum),
        code: code,
      );
    }
    return json;
  }

  /// 认证/短信类服务端错误 → 用户可读文案（覆盖网关/Auth v1 全量错误码）。
  static String _friendlyMsg(
    String? code,
    String raw, {
    int? status,
    Object? errorCode,
  }) {
    final c = (code ?? '').toLowerCase();
    final lower = raw.toLowerCase();
    if (c == 'invalid_env' ||
        c == 'invalid_env_status' ||
        c == 'env_abnormal') {
      return _envInvalidMsg();
    }
    if (c == 'env_isolated' ||
        c == 'service_charge_overdue' ||
        c == 'env_suspended') {
      return _envIsolatedMsg;
    }
    // 登录方式未在控制台开启：服务端返回 404 `provider email not found` 一类。
    if (lower.contains('provider') &&
        (lower.contains('not found') || lower.contains('disabled'))) {
      if (lower.contains('email')) {
        return '云环境尚未开启「邮箱验证码登录」，请在腾讯云开发控制台 → 身份认证 → 登录方式中开启并配置发件邮箱';
      }
      if (lower.contains('phone') || lower.contains('sms')) {
        return '云环境尚未开启「手机号短信登录」，请在腾讯云开发控制台 → 身份认证 → 登录方式中开启';
      }
      return '云环境尚未开启该登录方式，请在腾讯云开发控制台 → 身份认证 → 登录方式中开启';
    }
    if (c == 'invalid_username_or_password' ||
        errorCode == 4043 ||
        lower.contains('username or password')) {
      return '用户名或密码错误';
    }
    // 服务端 protobuf 字段校验（INVALID_ARGUMENT + 英文正则描述）→ 中文规则提示。
    if (lower.contains('signuprequest.username') ||
        lower.contains('signinrequest.username')) {
      return usernameRuleText;
    }
    if (lower.contains('request.password')) {
      return '密码长度需在 4–60 位之间';
    }
    if (lower.contains('request.email')) {
      return '邮箱格式不正确，请检查后重输';
    }
    if (lower.contains('request.phonenumber')) {
      return '手机号格式不正确，请输入 11 位中国大陆手机号';
    }
    if (lower.contains('password') &&
        (lower.contains('weak') || lower.contains('strength'))) {
      return '密码强度不足：$passwordRuleText';
    }
    if (status == 429 ||
        c == 'resource_exhausted' ||
        c == 'rate_limit_exceeded' ||
        c == 'phone_code_send_limit_exceed' ||
        errorCode == 4029) {
      if (lower.contains('per minute') || lower.contains('60')) {
        return '发送太频繁，请 1 分钟后再试';
      }
      if (lower.contains('dailylimit') || lower.contains('daily')) {
        return '今日短信已达上限，请明天再试';
      }
      return '验证码发送过于频繁，请稍后再试';
    }
    if (c == 'captcha_required' ||
        errorCode == 4028 ||
        lower.contains('image verification') ||
        lower.contains('captcha_required')) {
      return '需要完成图形验证码校验';
    }
    if (c == 'invalid_captcha' ||
        c == 'captcha_expired' ||
        c == 'captcha_used' ||
        c == 'captcha_invalid') {
      return '图形验证码错误或已过期，请刷新后重输';
    }
    if (c == 'invalid_phone_number' ||
        lower.contains('phone number format') ||
        lower.contains('+86 prefix')) {
      return '手机号格式不正确，请输入 11 位中国大陆手机号';
    }
    if (c == 'invalid_email' ||
        lower.contains('invalid email') ||
        lower.contains('email format')) {
      return '邮箱格式不正确，请检查后重输';
    }
    if (c == 'login_manner_unregisted' ||
        c == 'provider_disabled' ||
        lower.contains('phone number login is disabled') ||
        lower.contains('login is disabled')) {
      return '云环境尚未开启「手机号短信登录」，请在腾讯云开发控制台 → 身份认证 → 登录方式中开启';
    }
    if (c == 'phone_code_not_matched' ||
        c == 'invalid_code' ||
        lower.contains('verification code does not match') ||
        lower.contains('code not match') ||
        lower.contains('invalid verification code')) {
      return '短信验证码不正确，请检查后重输';
    }
    if (c == 'phone_code_notfound_or_expired' ||
        c == 'code_expired' ||
        lower.contains('malformed jwt') ||
        lower.contains('expired')) {
      return '验证码已过期，请重新获取';
    }
    if (c == 'user_not_found' ||
        c == 'not_found' ||
        c == 'user_not_exist' ||
        errorCode == 4004 ||
        lower.contains('not exist') ||
        lower.contains('user not found')) {
      return '该账号尚未注册';
    }
    if (c == 'already_exists' ||
        c == 'phone_already_exists' ||
        lower.contains('already')) {
      return '该账号已注册，可直接登录';
    }
    if (c == 'user_blocked' || lower.contains('blocked')) {
      return '该账号已被停用，请联系管理员';
    }
    return raw.isEmpty ? '请求失败（$status）' : raw;
  }

  // ---------- PostgreSQL（PostgREST 风格 REST） ----------

  /// 按条件查表（PostgREST 过滤语法：`col=eq.value`，多条件用 & 连接）。
  ///
  /// filter 是完整的查询串（如 `pair_code=eq.123456&used_at=is.null`），
  /// 原样透传为 query 参数——不再假定列名，避免拼错导致全表扫描。
  Future<List<Map<String, dynamic>>> pgQuery(
    String table,
    String filter, {
    String select = '*',
    int limit = 20,
    int offset = 0,
    String? order,
  }) async {
    final token = await _ensureToken();
    // 统一严格编码（见 _encQuery）：select/order/filter 全走同一路径。
    //
    // ⚠️ 回归教训：这里曾经写成 `select=${Uri.encodeQueryComponent(select)}`，
    // 而整个串又会进 _encQuery 编第二次——`id,owner_sub` 变成 `id%252Cowner_sub`，
    // PostgREST 解一次码拿到 `id%2Cowner_sub` 当列名，直接 400
    // "failed to parse select parameter"。凡显式传 select 的查询（社交层全部读路径）
    // 全挂，而家庭链路因为用默认 '*' 恰好没暴露。**只编码一次**，不要预编码。
    final q = _encQuery(
      'select=$select'
      '&limit=$limit'
      '${offset > 0 ? '&offset=$offset' : ''}'
      '${filter.isEmpty ? '' : '&$filter'}'
      '${(order == null || order.isEmpty) ? '' : '&order=$order'}',
    );
    final uri = Uri.parse('${CloudBaseConfig.gateway}/v1/rdb/rest/$table?$q');
    final resp = await _hGet(uri, headers: {'Authorization': 'Bearer $token'});
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode >= 400) {
      // 带上服务端 message（此前只会得到"查询失败（400）"，没法定位）。
      final msg = _tryMessage(resp.body) ?? '查询失败（${resp.statusCode}）';
      throw CbException(msg);
    }
    final list = jsonDecode(resp.body.isEmpty ? '[]' : resp.body);
    return (list is List ? list : const [])
        .whereType<Map<String, dynamic>>()
        .map(_pgFromDb)
        .toList();
  }

  /// 按 code 取单行；不存在返回 null。
  Future<Map<String, dynamic>?> pgGetByCode(String table, String code) async {
    final rows = await pgQuery(table, 'code=eq.$code', limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// 插入（或 upsert 合并冲突）。body 键为 PG 蛇形列名。
  Future<void> pgInsert(
    String table,
    Map<String, dynamic> row, {
    bool mergeOnConflict = true,
  }) async {
    final token = await _ensureToken();
    final resp = await _hPost(
      Uri.parse('${CloudBaseConfig.gateway}/v1/rdb/rest/$table'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        'Prefer': mergeOnConflict
            ? 'resolution=merge-duplicates'
            : 'resolution=ignore-duplicates',
      },
      body: jsonEncode([_pgToDb(row)]),
    );
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode >= 400) {
      final msg = _tryMessage(resp.body) ?? '写入失败（${resp.statusCode}）';
      throw CbException(msg);
    }
  }

  /// 按 where 条件更新列（如 `code=eq.xxx` 或 `id=eq.yyy`）。
  ///
  /// 返回受影响行数（服务端 `Content-Range` 的 total；拿不到时 -1）。
  /// 调用方可据此做乐观锁（0 行 = 条件不匹配，被别人改过）。
  Future<int> pgUpdateWhere(
    String table,
    String where,
    Map<String, dynamic> fields,
  ) async {
    final token = await _ensureToken();
    // 统一严格编码（同 pgQuery）。
    final resp = await _hPatch(
      Uri.parse(
        '${CloudBaseConfig.gateway}/v1/rdb/rest/$table?${_encQuery(where)}',
      ),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        'Prefer': 'count=exact',
      },
      body: jsonEncode(_pgToDb(fields)),
    );
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode >= 400) {
      final msg = _tryMessage(resp.body) ?? '更新失败（${resp.statusCode}）';
      throw CbException(msg);
    }
    return _affectedRows(resp);
  }

  /// 带条件更新，并确认是否真的改到了行（乐观锁用）。
  ///
  /// 让服务端回传被更新的行：空数组 = 条件不匹配（已被别人改过）。
  /// 服务端没有回传行时退回 `Content-Range` 判断，仍未知则视为成功。
  Future<bool> pgCompareAndSet(
    String table,
    String where,
    Map<String, dynamic> fields, {
    required String returning,
  }) async {
    final token = await _ensureToken();
    final resp = await _hPatch(
      Uri.parse(
        '${CloudBaseConfig.gateway}/v1/rdb/rest/$table'
        '?${_encQuery('$where&select=$returning')}',
      ),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        'Prefer': 'return=representation,count=exact',
      },
      body: jsonEncode(_pgToDb(fields)),
    );
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode >= 400) {
      throw CbException(
        _tryMessage(resp.body) ?? '更新失败（${resp.statusCode}）',
      );
    }
    try {
      final rows = jsonDecode(resp.body);
      if (rows is List) return rows.isNotEmpty;
    } catch (_) {}
    return _affectedRows(resp) != 0;
  }

  static const rpcMissingCode = 'rpc_missing';

  /// 调用数据库函数（`/rpc/<name>`），返回行列表。
  ///
  /// 云端尚未执行权限加固脚本时函数不存在，抛 [rpcMissingCode]，
  /// 调用方据此退回直接读写表的旧路径。
  Future<List<Map<String, dynamic>>> pgRpc(
    String name,
    Map<String, dynamic> args,
  ) async {
    final token = await _ensureToken();
    final resp = await _hPost(
      Uri.parse('${CloudBaseConfig.gateway}/v1/rdb/rest/rpc/$name'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(args),
    );
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode == 404) {
      throw CbException('云端未安装函数 $name', code: rpcMissingCode);
    }
    if (resp.statusCode >= 400) {
      throw CbException(
        _tryMessage(resp.body) ?? '请求失败（${resp.statusCode}）',
      );
    }
    final data = resp.body.isEmpty ? null : jsonDecode(resp.body);
    return (data is List ? data : [data])
        .whereType<Map<String, dynamic>>()
        .map(_pgFromDb)
        .toList();
  }

  /// 按 code 列更新（families/keyrings 等以 code 为主键的表）。
  Future<int> pgUpdateByCode(
    String table,
    String code,
    Map<String, dynamic> fields,
  ) => pgUpdateWhere(table, 'code=eq.$code', fields);

  /// 按 where 条件删除（如 `moment_id=eq.xxx&liker_sub=eq.yyy`）。
  /// 返回受影响行数（-1 = 服务端没给）。
  Future<int> pgDeleteWhere(String table, String where) async {
    final token = await _ensureToken();
    // 统一严格编码（同 pgQuery）。
    final resp = await _hDelete(
      Uri.parse(
        '${CloudBaseConfig.gateway}/v1/rdb/rest/$table?${_encQuery(where)}',
      ),
      headers: {'Authorization': 'Bearer $token', 'Prefer': 'count=exact'},
    );
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode >= 400) {
      final msg = _tryMessage(resp.body) ?? '删除失败（${resp.statusCode}）';
      throw CbException(msg);
    }
    return _affectedRows(resp);
  }

  /// 按 code 删除行。
  Future<int> pgDeleteByCode(String table, String code) async {
    final token = await _ensureToken();
    // 统一走 _encQuery（此前用 Uri.replace(queryParameters:) 是这条铁律的
    // 唯一漏网分支，遇空格/加号会与其它 CRUD 行为不一致）。
    final resp = await _hDelete(
      Uri.parse(
        '${CloudBaseConfig.gateway}/v1/rdb/rest/$table'
        '?${_encQuery('code=eq.$code')}',
      ),
      headers: {'Authorization': 'Bearer $token', 'Prefer': 'count=exact'},
    );
    _checkEnvStatus(resp);
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    if (resp.statusCode >= 400) {
      final msg = _tryMessage(resp.body) ?? '删除失败（${resp.statusCode}）';
      throw CbException(msg);
    }
    return _affectedRows(resp);
  }

  /// 解析 `Content-Range: 0-2/5` 或 `*/0` 的 total；拿不到返回 -1。
  static int _affectedRows(http.Response resp) {
    final cr = resp.headers['content-range'];
    if (cr == null || cr.isEmpty) return -1;
    final slash = cr.lastIndexOf('/');
    if (slash < 0) return -1;
    return int.tryParse(cr.substring(slash + 1)) ?? -1;
  }

  /// where 过滤串 → 严格编码 query（空格=%20、加号=%2B；实测规则见 enc 注释）。
  /// pgQuery/pgUpdateWhere/pgDeleteWhere 三处共用，杜绝编码路径分叉。
  static String _encQuery(String where) {
    String enc(String v) => Uri.encodeQueryComponent(v).replaceAll('+', '%20');
    final parts = <String>[];
    for (final seg in where.split('&')) {
      if (seg.isEmpty) continue;
      final eq = seg.indexOf('=');
      if (eq <= 0) {
        parts.add(enc(seg));
      } else {
        parts.add('${seg.substring(0, eq)}=${enc(seg.substring(eq + 1))}');
      }
    }
    return parts.join('&');
  }

  /// PG 行 → App 键（蛇形 → 驼峰；members JSONB 已是 JSON）。
  /// bytea 列（PostgREST 返回 `\xhex` 字符串）转为 base64 字符串——
  /// 与写入时（base64 入库）形成闭环，App 层拿到即可直接 base64Decode。
  static Map<String, dynamic> _pgFromDb(Map<String, dynamic> row) {
    final out = <String, dynamic>{};
    row.forEach((k, v) {
      final key = k
          .split('_')
          .asMap()
          .map(
            (i, part) => MapEntry(
              i,
              i == 0 ? part : '${part[0].toUpperCase()}${part.substring(1)}',
            ),
          )
          .values
          .join();
      // 只转换真正的 bytea 列：用户写的正文也可能以「\x」开头。
      out[key] = (_byteaCols.contains(k) && v is String && v.startsWith(r'\x'))
          ? _pgByteaToB64(v)
          : v;
    });
    return out;
  }

  /// `\x5a6d...` → base64 字符串（hex 解码即原始字节=写入时的 base64 文本）。
  static const _byteaCols = {'bytes', 'data_enc'};

  static String _pgByteaToB64(String hex) {
    int nibble(int c) => c <= 0x39 ? c - 0x30 : (c | 0x20) - 0x57;
    final out = Uint8List((hex.length - 2) ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = nibble(hex.codeUnitAt(2 + i * 2)) << 4 |
          nibble(hex.codeUnitAt(3 + i * 2));
    }
    return ascii.decode(out);
  }

  /// App 键 → PG 行（驼峰 → 蛇形）。
  static Map<String, dynamic> _pgToDb(Map<String, dynamic> app) {
    final out = <String, dynamic>{};
    app.forEach((k, v) {
      final key = k.replaceAllMapped(
        RegExp(r'[A-Z]'),
        (m) => '_${m.group(0)!.toLowerCase()}',
      );
      out[key] = v;
    });
    return out;
  }

  static String? _tryMessage(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map<String, dynamic>) return j['message'] as String?;
    } catch (_) {}
    return null;
  }

  // ---------- 云存储（E2E 密文直传） ----------

  /// 上传字节到 objectId（先取上传信息再 PUT；字节已是密文，云端零知识）。
  Future<void> uploadBytes(String objectId, Uint8List bytes) async {
    final token = await _ensureToken();
    // 1) 取上传信息。
    final infoResp = await _hPost(
      Uri.parse(
        '${CloudBaseConfig.gateway}/v1/storages/get-objects-upload-info',
      ),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode([
        {'objectId': objectId},
      ]),
    );
    final arr = _decode(infoResp);
    final list =
        (arr as dynamic)['data'] as List<dynamic>? ??
        arr['list'] as List<dynamic>? ??
        const [];
    if (list.isEmpty) throw CbException('获取上传凭证失败');
    final info = list.first as Map<String, dynamic>;
    if (info['code'] != null) {
      throw CbException(info['message'] as String? ?? '获取上传凭证失败');
    }
    // 2) PUT 直传 COS。
    final putResp = await _hPut(
      Uri.parse(info['uploadUrl'] as String),
      headers: {
        'Authorization': info['authorization'] as String,
        'x-cos-security-token': info['token'] as String,
        'x-cos-meta-fileid': info['cloudObjectMeta'] as String,
        'Content-Type': 'application/octet-stream',
      },
      body: bytes,
    );
    if (putResp.statusCode >= 300) {
      throw CbException('文件上传失败（${putResp.statusCode}）');
    }
  }

  /// 取临时下载 URL。
  Future<String?> downloadUrl(String objectId) async {
    final token = await _ensureToken();
    final resp = await _hPost(
      Uri.parse(
        '${CloudBaseConfig.gateway}/v1/storages/get-objects-download-info',
      ),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode([
        {'objectId': objectId},
      ]),
    );
    final arr = _decode(resp);
    final list =
        (arr as dynamic)['data'] as List<dynamic>? ??
        arr['list'] as List<dynamic>? ??
        const [];
    if (list.isEmpty) return null;
    final info = list.first as Map<String, dynamic>;
    if (info['code'] != null) return null;
    return info['downloadUrl'] as String?;
  }

  /// 下载字节（密文）。
  Future<Uint8List?> downloadBytes(String objectId) async {
    final url = await downloadUrl(objectId);
    if (url == null) return null;
    final resp = await _hGet(Uri.parse(url));
    if (resp.statusCode == 404) return null;
    if (resp.statusCode != 200) throw CbException('文件下载失败');
    return resp.bodyBytes;
  }
}
