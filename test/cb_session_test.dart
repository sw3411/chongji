import 'dart:convert';

import 'package:chongji/core/cloud/cb_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 登录身份保护：手机号会话失效时不能静默换成匿名账号。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> store;

  setUp(() {
    store = {
      'chongji.cb.access': 'old',
      'chongji.cb.refresh': 'r1',
      'chongji.cb.expiry': DateTime(2020).toIso8601String(),
      'chongji.cb.sub': 'me',
      'chongji.cb.kind': 'phone',
      'chongji.cb.deviceId': 'dev-1',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        final key = '${call.arguments['key']}';
        if (call.method == 'write') store[key] = '${call.arguments['value']}';
        if (call.method == 'delete') store.remove(key);
        return call.method == 'read' ? store[key] : null;
      },
    );
  });

  (CbClient, List<String>) client(http.Response Function() onRefresh) {
    final paths = <String>[];
    return (
      CbClient(inner: MockClient((req) async {
        paths.add(req.url.path);
        if (req.url.path.endsWith('/auth/v1/token')) return onRefresh();
        return http.Response(
            jsonEncode({'access_token': 'x', 'expires_in': 7200, 'sub': 'anon'}),
            200);
      })),
      paths
    );
  }

  test('断网续期失败：报网络错误，保留身份，不匿名登录', () async {
    final (cb, paths) = client(() => throw http.ClientException('offline'));
    await expectLater(cb.ensureSession(), throwsA(isA<CbException>()));
    expect(cb.sub, 'me');
    expect(paths.any((p) => p.contains('anonymously')), isFalse);
  });

  test('手机号会话被拒绝续期：提示重新登录，不换成匿名账号', () async {
    final (cb, paths) = client(() => http.Response('{}', 400));
    await expectLater(cb.ensureSession(),
        throwsA(isA<CbException>().having((e) => e.code, 'code', 'unauthorized')));
    expect(cb.sub, 'me');
    expect(paths.any((p) => p.contains('anonymously')), isFalse);
  });

  for (final kind in [null, 'anon']) {
    test('旧版会话（标记 $kind）性质不明：不静默换成匿名账号', () async {
      store.remove('chongji.cb.kind');
      if (kind != null) store['chongji.cb.kind'] = kind;
      final (cb, paths) = client(() => http.Response('{}', 400));
      await expectLater(cb.ensureSession(), throwsA(isA<CbException>()));
      expect(cb.sub, 'me');
      expect(paths.any((p) => p.contains('anonymously')), isFalse);
    });
  }

  test('用户名密码登录后按正式账号保存', () async {
    final (cb, _) = client(() => http.Response('{}', 400));
    await cb.signInWithPassword('doudou1', 'abc12345');
    expect(cb.isFormalSession, isTrue);
    expect(store['chongji.cb.kind'], 'formal');
  });

  test('匿名会话被拒绝续期：重新匿名登录', () async {
    store['chongji.cb.kind'] = 'anonymous';
    final (cb, _) = client(() => http.Response('{}', 400));
    await cb.ensureSession();
    expect(cb.sub, 'anon');
  });

  test('并发请求只续期一次', () async {
    final (cb, paths) = client(() => http.Response(
        jsonEncode({'access_token': 'new', 'refresh_token': 'r2', 'expires_in': 7200}),
        200));
    await Future.wait([cb.ensureSession(), cb.ensureSession(), cb.ensureSession()]);
    expect(paths.where((p) => p.endsWith('/auth/v1/token')), hasLength(1));
  });
}
