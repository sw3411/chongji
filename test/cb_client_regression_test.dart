import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';

import 'package:chongji/core/cloud/cb_client.dart';

/// 回归测试：认证通道与 PostgREST 查询构建。
/// 锁死两类历史 bug：
/// 1. 登录死锁——认证接口误走鉴权通道（请求没出门就被 _ensureToken 拦截）
/// 2. pgQuery filter 解析——硬编码 code=eq. 前缀导致其他列的过滤变全表扫描
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Mock flutter_secure_storage 的平台通道（内存 map）。
  final store = <String, String>{};
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async {
          switch (call.method) {
            case 'read':
              return store[call.arguments['key']];
            case 'write':
              store[call.arguments['key']] = call.arguments['value'];
              return null;
            case 'delete':
              store.remove(call.arguments['key']);
              return null;
            case 'readAll':
              return store;
            case 'deleteAll':
              store.clear();
              return null;
            case 'containsKey':
              return store.containsKey(call.arguments['key']);
          }
          return null;
        },
      );
  group('认证通道（回归：登录死锁 bug）', () {
    test('匿名登录不要求已有 token（未登录状态可直接登录）', () async {
      late http.Request captured;
      final client = CbClient(
        inner: MockClient((req) async {
          captured = req;
          return http.Response(
            jsonEncode({
              'token_type': 'Bearer',
              'access_token': 'at-123',
              'refresh_token': 'rt-456',
              'expires_in': 7200,
              'sub': 'user-1',
            }),
            200,
          );
        }),
      );
      // 未登录状态下直接调匿名登录——修复前这里抛「未登录」。
      await client.signInAnonymously();
      expect(client.isLoggedIn, isTrue);
      expect(client.sub, 'user-1');
      // 请求不能带 Authorization 头（登录前无 token）。
      expect(
        captured.headers.containsKey('authorization'),
        isFalse,
        reason: '认证接口走了鉴权通道=登录死锁回归',
      );
      expect(captured.headers['x-device-id'], isNotNull);
    });

    test('发送验证码不要求已登录，并返回 verification_id', () async {
      late http.Request captured;
      final client = CbClient(
        inner: MockClient((req) async {
          captured = req;
          return http.Response(
            jsonEncode({'verification_id': 'vid-1', 'expires_in': 600}),
            200,
          );
        }),
      );
      final vid = await client.sendSmsCode('13800138000');
      expect(vid, 'vid-1');
      expect(captured.headers.containsKey('authorization'), isFalse);
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['phone_number'], '+86 13800138000');
      expect(body['target'], 'ANY');
    });

    test('频控 429 翻译为中文文案', () async {
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 's'}),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'code': 'RESOURCE_EXHAUSTED',
              'message':
                  'Your phone can receive up to 1 text message per minute.',
            }),
            429,
          );
        }),
      );
      await client.signInAnonymously();
      try {
        await client.sendSmsCode('13800138000');
        fail('应抛出');
      } on CbException catch (e) {
        expect(e.message, contains('1 分钟'));
        expect(e.message, isNot(contains('RESOURCE')));
      }
    });

    test('验证码过期标记 verification_stale', () async {
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('verification/verify')) {
            return http.Response(
              jsonEncode({
                'code': 'INVALID_ARGUMENT',
                'message': 'invalid: verification code expired',
              }),
              400,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      try {
        await client.signInWithPhoneCode('vid-old', '123456', '13800138000');
        fail('应抛出');
      } on CbException catch (e) {
        expect(e.code, 'verification_stale');
        expect(e.message, contains('过期'));
      }
    });

    test('signin 报 user not exist 时自动降级 signup 注册', () async {
      final paths = <String>[];
      String? lastBody;
      final client = CbClient(
        inner: MockClient((req) async {
          paths.add(req.url.path);
          if (req.url.path.contains('verify')) {
            return http.Response(
              jsonEncode({'verification_token': 'vt-9'}),
              200,
            );
          }
          if (req.url.path.contains('signin')) {
            lastBody = req.body;
            return http.Response(
              jsonEncode({
                'code': 'USER_NOT_EXIST',
                'message': 'user not exist',
              }),
              400,
            );
          }
          // signup
          lastBody = req.body;
          return http.Response(
            jsonEncode({
              'access_token': 'at-new',
              'refresh_token': 'r',
              'expires_in': 7200,
              'sub': 'new-user',
            }),
            200,
          );
        }),
      );
      await client.signInWithPhoneCode('vid-x', '123456', '13800138000');
      expect(client.isLoggedIn, isTrue);
      expect(client.sub, 'new-user');
      expect(paths.last, contains('signup'), reason: '应降级到 signup');
      expect(lastBody, contains('vt-9'));
      expect(
        lastBody,
        contains('13800138000'),
        reason: 'signup 必须带 phone_number（回归：号码不能为空）',
      );
    });

    test('验证码校验用 verification_id+code（不用手机号）', () async {
      late http.Request captured;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('verify')) {
            captured = req;
            return http.Response(
              jsonEncode({'verification_token': 'vt-ok'}),
              200,
            );
          }
          return http.Response(
            jsonEncode({'access_token': 't9', 'expires_in': 7200, 'sub': 'u9'}),
            200,
          );
        }),
      );
      await client.signInWithPhoneCode('vid-abc', '654321', '13800138000');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['verification_id'], 'vid-abc');
      expect(body['verification_code'], '654321');
      expect(
        body.containsKey('phone_number'),
        isFalse,
        reason: '修复前误传 phone_number 导致 400',
      );
    });

    test('验证码登录链路：verify → signin 均无 Authorization 头', () async {
      final reqs = <http.Request>[];
      final client = CbClient(
        inner: MockClient((req) async {
          reqs.add(req);
          if (req.url.path.contains('verification/verify')) {
            return http.Response(
              jsonEncode({'verification_token': 'vt-1'}),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'access_token': 'at-phone',
              'refresh_token': 'rt-phone',
              'expires_in': 7200,
              'sub': 'user-2',
            }),
            200,
          );
        }),
      );
      await client.signInWithPhoneCode('vid-any', '123456', '13800138000');
      expect(client.isLoggedIn, isTrue);
      expect(client.sub, 'user-2');
      // 全链路所有请求都不该带 Authorization（登录前）。
      for (final r in reqs) {
        expect(
          r.headers.containsKey('authorization'),
          isFalse,
          reason: '${r.url.path} 不应带 token',
        );
      }
    });

    test('业务接口（profile）带 Authorization', () async {
      late http.Request captured;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin/anonymously')) {
            return http.Response(
              jsonEncode({
                'access_token': 'at-x',
                'expires_in': 7200,
                'sub': 'u',
              }),
              200,
            );
          }
          captured = req;
          return http.Response(jsonEncode({'sub': 'u'}), 200);
        }),
      );
      await client.signInAnonymously();
      await client.profile();
      expect(captured.headers['authorization'], 'Bearer at-x');
    });
  });

  group('pgQuery filter 构建（回归：全表扫描 bug）', () {
    Future<String> buildQuery(String filter) async {
      late Uri uri;
      // 注入登录态（直接走内部状态太 hack——用 Mock 登录）。
      final auth = CbClient(
        inner: MockClient(
          (req) async => http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 's'}),
            200,
          ),
        ),
      );
      await auth.signInAnonymously();
      // 复用同一 inner？不行——直接给 client 登录。
      final client2 = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({'access_token': 't', 'expires_in': 7200}),
              200,
            );
          }
          uri = req.url;
          return http.Response('[]', 200);
        }),
      );
      await client2.signInAnonymously();
      await client2.pgQuery('family_pair_codes', filter, limit: 5);
      return uri.query;
    }

    test('pair_code 过滤正确落到查询参数（不再全表）', () async {
      final q = await buildQuery('pair_code=eq.482913');
      expect(
        q,
        contains('pair_code=eq.482913'),
        reason: '修复前 pair_code 被丢弃变全表扫描',
      );
    });

    test('多条件过滤（code+name）', () async {
      final q = await buildQuery('code=eq.CJ-XX&name=eq.img1.enc');
      expect(q, contains('code=eq.CJ-XX'));
      expect(q, contains('name=eq.img1.enc'));
    });

    test('空 filter 仍带 limit', () async {
      final q = await buildQuery('');
      expect(q, contains('limit=5'));
      expect(q, isNot(contains('pair_code')));
    });
  });

  group('pgUpdateWhere（回归：硬编码 code 列 bug）', () {
    test('按 id 更新 family_pair_codes（不再误按 code 列）', () async {
      late Uri uri;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({'access_token': 't', 'expires_in': 7200}),
              200,
            );
          }
          uri = req.url;
          return http.Response('', 204);
        }),
      );
      await client.signInAnonymously();
      await client.pgUpdateWhere('family_pair_codes', 'id=eq.abc-123', {
        'usedAt': '2026-10-09T10:00:00Z',
      });
      expect(
        uri.query,
        contains('id=eq.abc-123'),
        reason: '修复前按不存在的 code 列过滤，UPDATE 落空',
      );
      // 蛇形转换：usedAt → used_at
      // body 检查省略（MockClient 不易取 body），列名转换已有 _pgToDb 覆盖。
    });
  });

  group('pgQuery 参数编码（回归：select 双重编码 → 社交层全线 400）', () {
    Future<Uri> runQuery({
      String select = '*',
      String filter = '',
      int limit = 5,
      String? order,
    }) async {
      late Uri uri;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({'access_token': 't', 'expires_in': 7200}),
              200,
            );
          }
          uri = req.url;
          return http.Response('[]', 200);
        }),
      );
      await client.signInAnonymously();
      await client.pgQuery(
        'public_moments',
        filter,
        select: select,
        limit: limit,
        order: order,
      );
      return uri;
    }

    test('多列 select 只编码一次（%2C 而非 %252C）', () async {
      final uri = await runQuery(select: 'id,owner_sub,created_at');
      expect(
        uri.query,
        contains('select=id%2Cowner_sub%2Ccreated_at'),
        reason: '应只编码一次：逗号 → %2C',
      );
      expect(
        uri.query,
        isNot(contains('%252C')),
        reason: '修复前多编一层，服务端解出 id%2Cowner_sub 当列名 → HTTP 400',
      );
      expect(
        Uri.splitQueryString(uri.query)['select'],
        'id,owner_sub,created_at',
      );
    });

    test('默认 select=* 解码后仍是通配符', () async {
      final uri = await runQuery();
      expect(Uri.splitQueryString(uri.query)['select'], '*');
    });

    test('filter 与 order 仍只编码一次', () async {
      final uri = await runQuery(
        filter: 'visibility=eq.public',
        order: 'created_at.desc',
      );
      final q = Uri.splitQueryString(uri.query);
      expect(q['visibility'], 'eq.public');
      expect(q['order'], 'created_at.desc');
      expect(uri.query, isNot(contains('%2525')));
    });
  });

  group('pgDeleteByCode（回归：编码铁律唯一漏网分支）', () {
    test('删除条件同样走 _encQuery（空格→%20，加号→%2B）', () async {
      late Uri uri;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({'access_token': 't', 'expires_in': 7200}),
              200,
            );
          }
          uri = req.url;
          return http.Response('', 204);
        }),
      );
      await client.signInAnonymously();
      await client.pgDeleteByCode('families', 'CJ-AB CD+EF');
      expect(uri.query, 'code=eq.CJ-AB%20CD%2BEF');
    });
  });

  group('pgUpdateWhere 受影响行数（后续乐观锁的前置能力）', () {
    Future<int> updateWith(String? contentRange) async {
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({'access_token': 't', 'expires_in': 7200}),
              200,
            );
          }
          return http.Response(
            '',
            204,
            headers: {if (contentRange != null) 'content-range': contentRange},
          );
        }),
      );
      await client.signInAnonymously();
      return client.pgUpdateWhere('families', 'code=eq.CJ-1&version=eq.3', {
        'version': 4,
      });
    }

    test('解析 Content-Range 得到受影响行数', () async {
      expect(await updateWith('*/1'), 1);
      expect(await updateWith('*/0'), 0, reason: '0 行说明版本条件没命中（被别的设备先写了）');
    });

    test('服务端没给 Content-Range 时返回 -1（未知）', () async {
      expect(await updateWith(null), -1);
    });
  });

  group('pgQuery offset（分页能力）', () {
    test('offset>0 才拼进查询，0 时不出现', () async {
      Future<String> query({int offset = 0}) async {
        late Uri uri;
        final client = CbClient(
          inner: MockClient((req) async {
            if (req.url.path.contains('signin')) {
              return http.Response(
                jsonEncode({'access_token': 't', 'expires_in': 7200}),
                200,
              );
            }
            uri = req.url;
            return http.Response('[]', 200);
          }),
        );
        await client.signInAnonymously();
        await client.pgQuery('public_moments', '', limit: 20, offset: offset);
        return uri.query;
      }

      expect(await query(offset: 20), contains('offset=20'));
      expect(await query(), isNot(contains('offset=')));
    });
  });

  group('环境隔离 402 ENV_ISOLATED（回归：被判成「登录已过期」）', () {
    http.Response isolatedResp() => http.Response(
      jsonEncode({
        'code': 'ENV_ISOLATED',
        'message': 'Environment chongji-xxx is isolated.',
      }),
      402,
    );

    test('匿名登录撞隔离 → env_isolated 中文可执行文案', () async {
      final client = CbClient(inner: MockClient((req) async => isolatedResp()));
      try {
        await client.signInAnonymously();
        fail('应抛出');
      } on CbException catch (e) {
        expect(e.code, CbClient.envIsolatedCode);
        expect(e.envIsolated, isTrue);
        expect(e.message, contains('续费'));
        expect(e.message, isNot(contains('登录已过期')));
      }
      expect(client.isLoggedIn, isFalse);
    });

    test('已登录后查询撞隔离 → 不触发会话过期回调，也不清会话', () async {
      var expired = false;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            return http.Response(
              jsonEncode({
                'access_token': 't',
                'refresh_token': 'r',
                'expires_in': 7200,
                'sub': 'u',
              }),
              200,
            );
          }
          return isolatedResp();
        }),
      );
      client.onSessionExpired = () => expired = true;
      await client.signInAnonymously();
      try {
        await client.pgQuery('pets', '');
        fail('应抛出');
      } on CbException catch (e) {
        expect(e.envIsolated, isTrue);
      }
      expect(expired, isFalse, reason: '402 不是 401，不该把登录态判死');
      expect(client.isLoggedIn, isTrue);
    });

    test('token 过期且续期撞隔离 → 报环境问题而非「登录已过期」', () async {
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path.contains('signin')) {
            // expires_in=0 → 提前 5 分钟扣减后立刻视为过期
            return http.Response(
              jsonEncode({
                'access_token': 't',
                'refresh_token': 'r',
                'expires_in': 0,
                'sub': 'u',
              }),
              200,
            );
          }
          if (req.url.path.contains('/auth/v1/token')) return isolatedResp();
          return http.Response('[]', 200);
        }),
      );
      await client.signInAnonymously();
      try {
        await client.pgQuery('pets', '');
        fail('应抛出');
      } on CbException catch (e) {
        expect(e.envIsolated, isTrue);
        expect(e.message, contains('续费'));
      }
    });
  });

  group('手机号登录故障修复回归（INVALID_ENV / Auth v1 OAuth2 / is_user / 匿名转正 / 风控验证码）', () {
    tearDown(() {
      CloudBaseConfig.debugSetCustomEnvId(null);
    });

    test(
      '404 INVALID_ENV 识别为 env_invalid（serviceUnavailable）且支持动态切换环境 ID',
      () async {
        // 显式固定一个已销毁的旧环境，避免依赖 defaultEnvId 的取值。
        CloudBaseConfig.debugSetCustomEnvId('chongji-d7gfdrarq2e6f3220');
        final requestedHosts = <String>[];
        final client = CbClient(
          inner: MockClient((req) async {
            requestedHosts.add(req.url.host);
            if (req.url.host.startsWith('chongji-d7gfdrarq2e6f3220.')) {
              return http.Response(
                jsonEncode({'code': 'INVALID_ENV', 'message': 'Env invalid.'}),
                404,
              );
            }
            return http.Response(
              jsonEncode({
                'verification_id': 'vid-new-env',
                'expires_in': 600,
                'is_user': false,
              }),
              200,
            );
          }),
        );

        try {
          await client.sendSmsCode('13800138000');
          fail('旧失效环境应抛出 env_invalid');
        } on CbException catch (e) {
          expect(e.code, CbClient.envInvalidCode);
          expect(e.envInvalid, isTrue);
          expect(e.serviceUnavailable, isTrue);
          expect(e.message, contains('环境'));
        }

        // 支持粘贴完整网关 URL 或裸 envId 切换新环境。
        await client.switchEnvId(
          'https://chongji-fresh2027.api.tcloudbasegateway.com/auth/v1',
        );
        expect(CloudBaseConfig.envId, 'chongji-fresh2027');
        final vid = await client.sendSmsCode('+8613800138000');
        expect(vid, 'vid-new-env');
        expect(
          requestedHosts.last,
          'chongji-fresh2027.api.tcloudbasegateway.com',
        );
      },
    );

    test(
      'is_user=false 新手机号直达 /auth/v1/signup（避免先撞 signin 消耗单次 verification_token）',
      () async {
        final paths = <String>[];
        Map<String, dynamic>? signupBody;
        final client = CbClient(
          inner: MockClient((req) async {
            paths.add(req.url.path);
            if (req.url.path == '/auth/v1/verification') {
              return http.Response(
                jsonEncode({
                  'verification_id': 'vid-new-1',
                  'expires_in': 600,
                  'is_user': false,
                }),
                200,
              );
            }
            if (req.url.path == '/auth/v1/verification/verify') {
              return http.Response(
                jsonEncode({'verification_token': 'vt-once'}),
                200,
              );
            }
            if (req.url.path == '/auth/v1/signup') {
              signupBody = jsonDecode(req.body) as Map<String, dynamic>;
              // 返回无顶层 sub 的 JWT access_token，顺带验证 JWT sub 兜底解码。
              final jwtPayload = base64Url
                  .encode(utf8.encode(jsonEncode({'sub': 'jwt-user-88'})))
                  .replaceAll('=', '');
              return http.Response(
                jsonEncode({
                  'access_token': 'eyJhbGciOiJIUzI1NiJ9.$jwtPayload.sig',
                  'refresh_token': 'rt-88',
                  'expires_in': 7200,
                }),
                200,
              );
            }
            fail('未注册用户不应先请求 ${req.url.path}');
          }),
        );

        final vid = await client.sendSmsCode('+86139-1234-5678');
        await client.signInWithPhoneCode(vid, ' 654321 ', '0086 139 1234 5678');
        expect(paths, [
          '/auth/v1/verification',
          '/auth/v1/verification/verify',
          '/auth/v1/signup',
        ]);
        expect(signupBody?['phone_number'], '+86 13912345678');
        expect(signupBody?['verification_token'], 'vt-once');
        expect(client.sub, 'jwt-user-88');
      },
    );

    test(
      'Auth v1 OAuth2 错误结构（error/error_code/error_description）与 401 不误判登录过期',
      () async {
        var sessionExpiredCalled = false;
        final client = CbClient(
          inner: MockClient((req) async {
            if (req.url.path == '/auth/v1/verification/verify') {
              // 认证接口返回 401 + OAuth2 error 结构：不应误报「登录已过期」
              return http.Response(
                jsonEncode({
                  'error': 'invalid_code',
                  'error_code': 4001,
                  'error_description': 'verification code does not match',
                }),
                401,
              );
            }
            return http.Response('{}', 200);
          }),
        )..onSessionExpired = () => sessionExpiredCalled = true;

        try {
          await client.signInWithPhoneCode('vid-keep', '111111', '13800138000');
          fail('应抛出验证码错误');
        } on CbException catch (e) {
          expect(sessionExpiredCalled, isFalse);
          expect(e.message, contains('验证码不正确'));
          // 输错数字不应标为 verification_stale，以便用户保留原 vid 直接重输
          expect(e.code, isNot('verification_stale'));
        }
      },
    );

    test('匿名账号绑定新手机号时携带 anonymous_token 完成转正', () async {
      Map<String, dynamic>? signupBody;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path == '/auth/v1/signin/anonymously') {
            return http.Response(
              jsonEncode({
                'access_token': 'anon-at-1',
                'refresh_token': 'anon-rt-1',
                'expires_in': 7200,
                'sub': 'anon-sub-1',
              }),
              200,
            );
          }
          if (req.url.path == '/auth/v1/verification') {
            return http.Response(
              jsonEncode({
                'verification_id': 'vid-bind',
                'expires_in': 600,
                'is_user': false,
              }),
              200,
            );
          }
          if (req.url.path == '/auth/v1/verification/verify') {
            return http.Response(
              jsonEncode({'verification_token': 'vt-bind'}),
              200,
            );
          }
          if (req.url.path == '/auth/v1/signup') {
            signupBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'access_token': 'phone-at-1',
                'refresh_token': 'phone-rt-1',
                'expires_in': 7200,
                'sub': 'anon-sub-1',
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );

      await client.signInAnonymously();
      final vid = await client.sendSmsCode('13800138000');
      await client.signInWithPhoneCode(
        vid,
        '888888',
        '13800138000',
        upgradeAnonymous: true,
      );
      expect(signupBody?['anonymous_token'], 'anon-at-1');
      expect(client.sub, 'anon-sub-1');
    });

    test(
      '短信风控 captcha_required（OAuth2 error=captcha_required）拉取并透传 x-captcha-token',
      () async {
        String? sentCaptchaHeader;
        final client = CbClient(
          inner: MockClient((req) async {
            if (req.url.path == '/auth/v1/verification') {
              sentCaptchaHeader = req.headers['x-captcha-token'];
              if (sentCaptchaHeader == null) {
                return http.Response(
                  jsonEncode({
                    'error': 'captcha_required',
                    'error_code': 4028,
                    'error_description':
                        'Need to complete image verification code verification',
                  }),
                  400,
                );
              }
              return http.Response(
                jsonEncode({
                  'verification_id': 'vid-after-cap',
                  'expires_in': 600,
                }),
                200,
              );
            }
            if (req.url.path == '/auth/v1/captcha/data') {
              return http.Response(
                jsonEncode({
                  'data': 'data:image/gif;base64,R0lGODlhAQABAAAAACw=',
                  'type': 'image',
                  'token': 'cap-tok-1',
                  'expires_in': 300,
                }),
                200,
              );
            }
            if (req.url.path == '/auth/v1/captcha/data/verify') {
              final b = jsonDecode(req.body) as Map<String, dynamic>;
              expect(b['token'], 'cap-tok-1');
              expect(b['key'], 'AB12');
              return http.Response(
                jsonEncode({
                  'captcha_token': 'verified-cap-99',
                  'expires_in': 300,
                }),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        );

        try {
          await client.sendSmsCode('13800138000');
          fail('首次无图形验证码应抛 captcha_required');
        } on CbException catch (e) {
          expect(e.captchaRequired, isTrue);
        }

        final cap = await client.fetchImageCaptcha();
        expect(cap.token, 'cap-tok-1');
        final verified = await client.verifyImageCaptcha(
          token: cap.token,
          key: ' AB12 ',
        );
        final vid = await client.sendSmsCode(
          '13800138000',
          captchaToken: verified,
        );
        expect(vid, 'vid-after-cap');
        expect(sentCaptchaHeader, 'verified-cap-99');
      },
    );
  });

  group('邮箱验证码 / 用户名密码登录（短信通道下线后的替代方案）', () {
    http.Response tokenResp(String sub) => http.Response(
      jsonEncode({
        'access_token': 'at-$sub',
        'refresh_token': 'rt-$sub',
        'expires_in': 7200,
        'sub': sub,
      }),
      200,
    );

    test('normalizeEmail / normalizeUsername / checkNewPassword 规则', () {
      expect(CbClient.normalizeEmail('  Name.Tag@QQ.com '), 'name.tag@qq.com');
      for (final bad in ['', 'a@b', 'no-at.com', 'a@@b.com', 'a@b.c']) {
        expect(
          () => CbClient.normalizeEmail(bad),
          throwsA(
            isA<CbException>().having((e) => e.code, 'code', 'invalid_email'),
          ),
          reason: bad,
        );
      }
      expect(CbClient.normalizeUsername(' Mao_Dou-1 '), 'mao_dou-1');
      for (final bad in ['abc', '1abcdef', '_abcdef', 'abc def!', 'a' * 26]) {
        expect(
          () => CbClient.normalizeUsername(bad),
          throwsA(
            isA<CbException>().having(
              (e) => e.code,
              'code',
              'invalid_username',
            ),
          ),
          reason: bad,
        );
      }
      expect(CbClient.checkNewPassword('abc12345'), isNull);
      expect(CbClient.checkNewPassword('abc1234'), isNotNull); // 7 位
      expect(CbClient.checkNewPassword('abcdefgh'), isNotNull); // 无数字
      expect(CbClient.checkNewPassword('12345678'), isNotNull); // 无字母
    });

    test(
      '邮箱发码走 /auth/v1/verification（email 字段、无 Authorization），新用户直达 signup',
      () async {
        final paths = <String>[];
        Map<String, dynamic>? sendBody;
        Map<String, dynamic>? signupBody;
        final client = CbClient(
          inner: MockClient((req) async {
            paths.add(req.url.path);
            expect(req.headers.containsKey('authorization'), isFalse);
            switch (req.url.path) {
              case '/auth/v1/verification':
                sendBody = jsonDecode(req.body) as Map<String, dynamic>;
                return http.Response(
                  jsonEncode({'verification_id': 'vid-mail', 'is_user': false}),
                  200,
                );
              case '/auth/v1/verification/verify':
                return http.Response(
                  jsonEncode({'verification_token': 'vt-mail'}),
                  200,
                );
              case '/auth/v1/signup':
                signupBody = jsonDecode(req.body) as Map<String, dynamic>;
                return tokenResp('mail-user');
            }
            fail('不应请求 ${req.url.path}');
          }),
        );
        final vid = await client.sendEmailCode(' Pet@Foxmail.com ');
        expect(vid, 'vid-mail');
        expect(sendBody, {'target': 'ANY', 'email': 'pet@foxmail.com'});
        await client.signInWithEmailCode(vid, '123456', 'pet@foxmail.com');
        expect(paths, [
          '/auth/v1/verification',
          '/auth/v1/verification/verify',
          '/auth/v1/signup',
        ]);
        expect(signupBody, {
          'email': 'pet@foxmail.com',
          'verification_token': 'vt-mail',
        });
        expect(signupBody!.containsKey('phone_number'), isFalse);
        expect(client.sub, 'mail-user');
      },
    );

    test('匿名账号绑定邮箱携带 anonymous_token 完成转正', () async {
      Map<String, dynamic>? signupBody;
      final client = CbClient(
        inner: MockClient((req) async {
          switch (req.url.path) {
            case '/auth/v1/signin/anonymously':
              return tokenResp('anon-1');
            case '/auth/v1/verification':
              return http.Response(
                jsonEncode({'verification_id': 'vid-b', 'is_user': false}),
                200,
              );
            case '/auth/v1/verification/verify':
              return http.Response(
                jsonEncode({'verification_token': 'vt-b'}),
                200,
              );
            case '/auth/v1/signup':
              signupBody = jsonDecode(req.body) as Map<String, dynamic>;
              return tokenResp('anon-1');
          }
          return http.Response('{}', 200);
        }),
      );
      await client.signInAnonymously();
      final vid = await client.sendEmailCode('bind@qq.com');
      await client.signInWithEmailCode(
        vid,
        '888888',
        'bind@qq.com',
        upgradeAnonymous: true,
      );
      expect(signupBody?['anonymous_token'], 'at-anon-1');
      expect(signupBody?['email'], 'bind@qq.com');
      expect(client.sub, 'anon-1');
    });

    test('邮箱登录方式未开启（provider email not found）→ 中文引导，不误判为「账号未注册」', () async {
      final client = CbClient(
        inner: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'code': 'NOT_FOUND',
              'error': 'not_found',
              'error_code': 5,
              'error_description': 'provider email not found',
            }),
            404,
          ),
        ),
      );
      try {
        await client.sendEmailCode('x@qq.com');
        fail('应抛出未开启提示');
      } on CbException catch (e) {
        expect(e.message, contains('邮箱验证码登录'));
        expect(e.message, isNot(contains('尚未注册')));
      }
    });

    test(
      '用户名密码登录：body 为 username+password，无 Authorization；4043 → 用户名或密码错误',
      () async {
        Map<String, dynamic>? body;
        var ok = true;
        final client = CbClient(
          inner: MockClient((req) async {
            expect(req.url.path, '/auth/v1/signin');
            expect(req.headers.containsKey('authorization'), isFalse);
            body = jsonDecode(req.body) as Map<String, dynamic>;
            if (!ok) {
              return http.Response(
                jsonEncode({
                  'code': 'INVALID_USERNAME_OR_PASSWORD',
                  'error': 'invalid_username_or_password',
                  'error_code': 4043,
                  'error_description': 'Username or password incorrect.',
                }),
                400,
              );
            }
            return tokenResp('pwd-user');
          }),
        );
        await client.signInWithPassword('MaoDou_01', 'Secret123');
        expect(body, {'username': 'maodou_01', 'password': 'Secret123'});
        expect(client.isLoggedIn, isTrue);
        expect(client.sub, 'pwd-user');

        ok = false;
        try {
          await client.signInWithPassword('maodou_01', 'wrong');
          fail('应抛出密码错误');
        } on CbException catch (e) {
          expect(e.message, '用户名或密码错误');
        }
      },
    );

    test('用户名密码注册：匿名转正带 anonymous_token；用户名占用给出中文提示；弱密码不发请求', () async {
      final bodies = <Map<String, dynamic>>[];
      var taken = false;
      final client = CbClient(
        inner: MockClient((req) async {
          if (req.url.path == '/auth/v1/signin/anonymously') {
            return tokenResp('anon-9');
          }
          expect(req.url.path, '/auth/v1/signup');
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          if (taken) {
            return http.Response(
              jsonEncode({
                'error': 'already_exists',
                'error_description': 'user already exists',
              }),
              400,
            );
          }
          return tokenResp('anon-9');
        }),
      );
      await client.signInAnonymously();
      await client.signUpWithPassword(
        'maodou_01',
        'Secret123',
        upgradeAnonymous: true,
      );
      expect(bodies.single, {
        'username': 'maodou_01',
        'password': 'Secret123',
        'anonymous_token': 'at-anon-9',
      });
      expect(client.sub, 'anon-9');

      taken = true;
      try {
        await client.signUpWithPassword('maodou_01', 'Secret123');
        fail('应抛出用户名占用');
      } on CbException catch (e) {
        expect(e.message, contains('已被占用'));
      }

      final before = bodies.length;
      expect(
        () => client.signUpWithPassword('maodou_01', 'short1'),
        throwsA(
          isA<CbException>().having((e) => e.code, 'code', 'weak_password'),
        ),
      );
      expect(bodies.length, before, reason: '弱密码应在本地拦截');
    });

    test('服务端字段正则报错（INVALID_ARGUMENT）翻译为中文规则', () async {
      final client = CbClient(
        inner: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'code': 'INVALID_ARGUMENT',
              'error': 'invalid_argument',
              'error_code': 3,
              'error_description':
                  'invalid SignInRequest.Username: value does not match regex pattern',
            }),
            400,
          ),
        ),
      );
      try {
        await client.signInWithPassword('maodou_01', 'x');
        fail('应抛出');
      } on CbException catch (e) {
        expect(e.message, CbClient.usernameRuleText);
      }
    });
  });
}
