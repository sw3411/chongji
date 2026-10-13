import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chongji/core/cloud/cb_client.dart';
import 'package:chongji/core/cloud/cb_social.dart';

/// 社交层回归：好友寻址（手机号归一）/ feed 可见性 / 点赞幂等。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      }
      return null;
    },
  );

  test('手机号归一：带空格的 profile 手机号存成无空格', () async {
    final reqs = <http.Request>[];
    final client = CbClient(inner: MockClient((req) async {
      reqs.add(req);
      if (req.url.path.contains('signin/anonymously')) {
        return http.Response(jsonEncode(
            {'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}), 200);
      }
      if (req.url.path.contains('user/me')) {
        // CloudBase 返回带空格格式
        return http.Response(
            jsonEncode({'phone_number': '+86 13800138000', 'name': 'A'}), 200);
      }
      return http.Response('[]', 200);
    }));
    await client.signInAnonymously();
    await CbSocial(client).upsertMyProfile();
    final body = jsonDecode(reqs.last.body) as List;
    expect(body.first['phone'], '+8613800138000',
        reason: '存储必须无空格（与查询归一一致）');
  });

  test('findByPhone 的过滤参数归一无空格', () async {
    late Uri uri;
    final client = CbClient(inner: MockClient((req) async {
      if (req.url.path.contains('signin')) {
        return http.Response(jsonEncode(
            {'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}), 200);
      }
      uri = req.url;
      return http.Response('[]', 200);
    }));
    await client.signInAnonymously();
    await CbSocial(client).findByPhone('13800138000');
    expect(uri.query, contains('phone=eq.%2B8613800138000'));
    expect(uri.query, isNot(contains('%20')));
  });

  test('toggleLike：未赞→插 like 并计数+1', () async {
    final calls = <String>[];
    final client = CbClient(inner: MockClient((req) async {
      if (req.url.path.contains('signin')) {
        return http.Response(jsonEncode(
            {'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}), 200);
      }
      if (req.url.path.contains('moment_likes') && req.method == 'GET') {
        return http.Response('[]', 200); // 未赞
      }
      calls.add('${req.method} ${req.url.path.split('/').last}');
      return http.Response('', 204);
    }));
    await client.signInAnonymously();
    final liked = await CbSocial(client).toggleLike('pm-1', 3);
    expect(liked, isTrue);
    expect(calls, containsAll(['POST moment_likes', 'PATCH public_moments']));
  });
}
