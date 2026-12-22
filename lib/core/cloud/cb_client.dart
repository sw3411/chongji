import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// CloudBase 环境配置（App 内置常量；envId 由部署时填入）。
///
/// 安全模型：
/// - App 只持有 envId（等价公开标识，可内置）；
/// - 所有云操作用终端用户的 access_token（匿名/手机号登录获得），
///   **不再有任何对象存储 AK/SK 出现在客户端**。
class CloudBaseConfig {
  CloudBaseConfig._();

  /// 环境 ID（chongji 环境，上海地域）。
  static const String envId = 'chongji-d7gfdrarq2e6f3220';

  /// 是否已配置（引导设置页据此显示云服务入口）。
  static bool get configured => envId != 'CHONGJI_ENV_ID';

  /// HTTP API 网关（国内站）。
  static String get gateway => 'https://$envId.api.tcloudbasegateway.com';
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
  }) => _inner
      .post(uri, headers: headers, body: body)
      .timeout(_timeout, onTimeout: () => throw CbException('网络超时，请检查网络后重试'));

  Future<http.Response> _hGet(Uri uri, {Map<String, String>? headers}) => _inner
      .get(uri, headers: headers)
      .timeout(_timeout, onTimeout: () => throw CbException('网络超时，请检查网络后重试'));

  Future<http.Response> _hPut(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) => _inner
      .put(uri, headers: headers, body: body)
      .timeout(_timeout, onTimeout: () => throw CbException('网络超时，请检查网络后重试'));

  Future<http.Response> _hPatch(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) => _inner
      .patch(uri, headers: headers, body: body)
      .timeout(_timeout, onTimeout: () => throw CbException('网络超时，请检查网络后重试'));

  Future<http.Response> _hDelete(Uri uri, {Map<String, String>? headers}) =>
      _inner
          .delete(uri, headers: headers)
          .timeout(
            _timeout,
            onTimeout: () => throw CbException('网络超时，请检查网络后重试'),
          );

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

  /// 最近一次请求是否撞上「环境被隔离」（402 ENV_ISOLATED）。
  /// 用于区分「token 真过期」和「整个云环境不可用」——后者提示重登毫无意义。
  bool _envIsolated = false;

  static const envIsolatedCode = 'env_isolated';
  static const _envIsolatedMsg =
      '云服务环境已到期/欠费被隔离，暂时无法登录与同步。'
      '请到腾讯云开发控制台为该环境续费，恢复后重试；本机数据不受影响。';

  /// 冷启动「恢复上次会话」的 Future（幂等缓存）。
  /// 必须在任何会发请求的入口前完成，否则恢复还没跑完就先匿名登录、
  /// 把手机号身份顶掉（表现为"登录态时有时无"）。
  Future<void>? _restoring;

  /// 冷启动恢复会话（幂等）。main/provider 只负责点火，真正等在这里。
  Future<void> restoreOnce() => _restoring ??= restoreSession();

  /// 会话过期回调（登录页监听后引导重登）。
  void Function()? onSessionExpired;

  String? get sub => _sub;
  bool get isLoggedIn => _accessToken != null;

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _kAccess = 'chongji.cb.access';
  static const _kRefresh = 'chongji.cb.refresh';
  static const _kExpiry = 'chongji.cb.expiry';
  static const _kSub = 'chongji.cb.sub';

  // ---------- 会话持久化 ----------

  Future<void> saveSession() async {
    if (_accessToken == null) return;
    await _storage.write(key: _kAccess, value: _accessToken);
    await _storage.write(key: _kRefresh, value: _refreshToken ?? '');
    await _storage.write(key: _kExpiry, value: _expiry.toIso8601String());
    await _storage.write(key: _kSub, value: _sub ?? '');
  }

  Future<bool> restoreSession() async {
    final a = await _storage.read(key: _kAccess);
    final r = await _storage.read(key: _kRefresh);
    final e = await _storage.read(key: _kExpiry);
    final s = await _storage.read(key: _kSub);
    if (a == null || a.isEmpty) return false;
    _accessToken = a;
    _refreshToken = r;
    _sub = s;
    _expiry = e != null
        ? DateTime.tryParse(e) ?? DateTime.now()
        : DateTime.now();
    return true;
  }

  Future<void> clearSession() async {
    _accessToken = null;
    _refreshToken = null;
    _sub = null;
    _expiry = DateTime.fromMillisecondsSinceEpoch(0);
    await _storage.delete(key: _kAccess);
    await _storage.delete(key: _kRefresh);
    await _storage.delete(key: _kExpiry);
    await _storage.delete(key: _kSub);
  }

  void _applyTokenResponse(Map<String, dynamic> json) {
    _accessToken = json['access_token'] as String?;
    _refreshToken = json['refresh_token'] as String? ?? _refreshToken;
    _sub = json['sub'] as String? ?? _sub;
    final expiresIn = json['expires_in'];
    final secs = expiresIn is int
        ? expiresIn
        : int.tryParse('$expiresIn') ?? 7200;
    // 提前 5 分钟视为过期，避免边界请求 401。
    _expiry = DateTime.now().add(Duration(seconds: max(0, secs - 300)));
  }

  // ---------- 认证 ----------

  /// 匿名登录（设备一号一用户）。
  /// 注意：认证类接口（登录/验证码）本身无 token，走 [_postAnon] 裸通道，
  /// 不能用 [_post]（它会先 _ensureToken → 未登录时死锁）。
  Future<void> signInAnonymously() async {
    final resp = await _postAnon(
      '/auth/v1/signin/anonymously',
      headers: {'x-device-id': await CbDeviceId.get()},
    );
    _applyTokenResponse(resp);
    await saveSession();
  }

  /// 确保会话可用：未登录→匿名登录；token 过期→先试 refresh，失败→重匿名。
  /// （匿名身份无需保留——设备号稳定，且过期 token 会让后续 REST 全 401。）
  Future<void> ensureSession() async {
    await restoreOnce(); // 先等冷启动恢复，别把已登录身份匿名化
    if (_accessToken != null && DateTime.now().isBefore(_expiry)) return;
    if (await _refresh()) return;
    await signInAnonymously();
  }

  /// 发送短信验证码（登录/注册一体；target=ANY 不要求账号已存在）。
  ///
  /// 返回 `verification_id`——校验验证码时必须回传（服务端据此定位本次
  /// 验证会话），UI 层需暂存到提交时。
  Future<String> sendSmsCode(String phone) async {
    final resp = await _postAnon(
      '/auth/v1/verification',
      body: {
        'target': 'ANY',
        'phone_number': phone.startsWith('+') ? phone : '+86 $phone',
      },
    );
    final id = resp['verification_id'] as String?;
    if (id == null || id.isEmpty) {
      throw CbException(resp['message'] as String? ?? '验证码发送失败');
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
        body: {'verification_id': verificationId, 'verification_code': code},
      );
      final t = resp['verification_token'] as String?;
      if (t == null || t.isEmpty) throw CbException('验证码校验失败');
      return t;
    } on CbException catch (e) {
      // 标记「需要重新发码」：过期/不匹配都意味着旧 vid 作废。
      final needNew = e.message.contains('过期') || e.message.contains('不正确');
      if (needNew) throw CbException(e.message, code: 'verification_stale');
      rethrow;
    }
  }

  /// 手机号验证码登录；用户不存在时自动注册（signup）再登录。
  ///
  /// [phone] 是 11 位裸号（signup 必填；signin 可不带但一并校验格式）。
  Future<void> signInWithPhoneCode(
    String verificationId,
    String code,
    String phone,
  ) async {
    final phoneArg = phone.startsWith('+') ? phone : '+86 $phone';
    final vt = await _verifyCode(verificationId, code);
    try {
      final resp = await _postAnon(
        '/auth/v1/signin',
        body: {'verification_token': vt},
      );
      _applyTokenResponse(resp);
      await saveSession();
    } on CbException catch (e) {
      // signin 只认已注册用户；首次手机号使用需走 signup（注册+登录一体）。
      final notExist =
          (e.code ?? '').contains('not exist') ||
          e.message.contains('not exist') ||
          e.message.contains('用户不存在') ||
          e.message.contains('账号不存在');
      if (!notExist) rethrow;
      try {
        // signup 必须带 phone_number（服务端校验：email or phone can not be empty）。
        final resp = await _postAnon(
          '/auth/v1/signup',
          body: {'phone_number': phoneArg, 'verification_token': vt},
        );
        _applyTokenResponse(resp);
        await saveSession();
      } on CbException catch (e2) {
        // 竞态兜底：signup 说已注册 → 回 signin 再试一次。
        if (e2.message.contains('已注册') || e2.message.contains('already')) {
          final resp = await _postAnon(
            '/auth/v1/signin',
            body: {'verification_token': vt},
          );
          _applyTokenResponse(resp);
          await saveSession();
        } else {
          rethrow;
        }
      }
    }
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
    return await _get('/auth/v1/user/me');
  }

  // ---------- 请求基建 ----------

  Future<String> _ensureToken() async {
    if (_accessToken == null) throw CbException('未登录');
    if (DateTime.now().isBefore(_expiry)) return _accessToken!;
    final ok = await _refresh();
    if (!ok) {
      // 环境隔离导致的续期失败：如实报环境问题，别误导用户重登。
      if (_envIsolated) _throwEnvIsolated();
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录');
    }
    return _accessToken!;
  }

  Future<bool> _refresh() async {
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
      if (_isIsolated(resp)) {
        _envIsolated = true;
        return false;
      }
      if (resp.statusCode != 200) return false;
      _envIsolated = false;
      _applyTokenResponse(jsonDecode(resp.body) as Map<String, dynamic>);
      await saveSession();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 402 / ENV_ISOLATED：环境到期或欠费（见 CloudBase 错误码文档）。
  static bool _isIsolated(http.Response resp) =>
      resp.statusCode == 402 || resp.body.contains('ENV_ISOLATED');

  Never _throwEnvIsolated() {
    _envIsolated = true;
    throw CbException(_envIsolatedMsg, code: envIsolatedCode);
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

  /// 匿名通道：认证类接口（登录/发验证码/校验）专用——无 Authorization 头。
  /// 这些接口在拿到 token 之前调用，天然不能携带 token。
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
    return _decode(resp, path: path);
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

  Map<String, dynamic> _decode(http.Response resp, {String? path}) {
    // 402 环境隔离优先判定：它可能发生在任何接口（含登录）。
    if (_isIsolated(resp)) _throwEnvIsolated();
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }    if (_isIsolated(resp)) _throwEnvIsolated();
    if (resp.statusCode == 401) {
      onSessionExpired?.call();
      throw CbException('登录已过期，请重新登录', code: 'unauthorized');
    }
    Map<String, dynamic> json;
    try {
      json =
          jsonDecode(resp.body.isEmpty ? '{}' : resp.body)
              as Map<String, dynamic>;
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
      final code = json['code'] as String?;
      final raw =
          (json['message'] ?? json['error_description'] ?? '') as String;
      throw CbException(
        _friendlyMsg(code, raw, status: resp.statusCode),
        code: code,
      );
    }
    return json;
  }

  /// 认证/短信类服务端错误 → 用户可读文案（覆盖频控/风控/验证码过期）。
  static String _friendlyMsg(String? code, String raw, {int? status}) {
    final lower = raw.toLowerCase();
    if (status == 429 || code == 'RESOURCE_EXHAUSTED') {
      if (lower.contains('per minute')) return '发送太频繁，请 1 分钟后再试';
      if (lower.contains('dailylimit') || lower.contains('daily')) {
        return '今日短信已达上限，请明天再试';
      }
      return '操作太频繁，请稍后再试';
    }
    if (code == 'captcha_required' || lower.contains('captcha')) {
      return '触发了短信风控，请稍后再试';
    }
    if (lower.contains('verification code does not match')) {
      return '验证码不正确，请检查后重输';
    }
    if (lower.contains('malformed jwt') || lower.contains('expired')) {
      return '验证码已过期，请重新获取';
    }
    if (lower.contains('not exist')) return '账号不存在';
    if (lower.contains('already')) return '该手机号已注册，可直接登录';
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
    if (_isIsolated(resp)) _throwEnvIsolated();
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
    if (_isIsolated(resp)) _throwEnvIsolated();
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
    if (_isIsolated(resp)) _throwEnvIsolated();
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
      headers: {
        'Authorization': 'Bearer $token',
        'Prefer': 'count=exact',
      },
    );
    if (_isIsolated(resp)) _throwEnvIsolated();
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
      headers: {
        'Authorization': 'Bearer $token',
        'Prefer': 'count=exact',
      },
    );
    if (_isIsolated(resp)) _throwEnvIsolated();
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
      out[key] = (v is String && v.startsWith(r'\x')) ? _pgByteaToB64(v) : v;
    });
    return out;
  }

  /// `\x5a6d...` → base64 字符串（hex 解码即原始字节=写入时的 base64 文本）。
  static String _pgByteaToB64(String hex) {
    final h = hex.substring(2); // 去掉 \x 前缀
    final bytes = <int>[];
    for (var i = 0; i + 1 < h.length; i += 2) {
      bytes.add(int.parse(h.substring(i, i + 2), radix: 16));
    }
    return utf8.decode(bytes);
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
