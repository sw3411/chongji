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
    final client = CbClient(
      inner: MockClient((req) async {
        reqs.add(req);
        if (req.url.path.contains('signin/anonymously')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        if (req.url.path.contains('user/me')) {
          // CloudBase 返回带空格格式
          return http.Response(
            jsonEncode({'phone_number': '+86 13800138000', 'name': 'A'}),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    await client.signInAnonymously();
    await CbSocial(client).upsertMyProfile();
    final body = jsonDecode(reqs.last.body) as List;
    expect(body.first['phone'], '+8613800138000', reason: '存储必须无空格（与查询归一一致）');
  });

  test('findByPhone 的过滤参数归一无空格', () async {
    late Uri uri;
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        // 云端未执行加固脚本时没有该函数，退回直接查表。
        if (req.url.path.contains('/rpc/')) return http.Response('{}', 404);
        uri = req.url;
        return http.Response('[]', 200);
      }),
    );
    await client.signInAnonymously();
    await CbSocial(client).findByPhone('13800138000');
    expect(uri.query, contains('phone=eq.%2B8613800138000'));
    expect(uri.query, isNot(contains('%20')));
  });

  test('toggleLike：未赞→插 like 并计数+1', () async {
    final calls = <String>[];
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        if (req.url.path.contains('moment_likes') && req.method == 'GET') {
          return http.Response('[]', 200); // 未赞
        }
        calls.add('${req.method} ${req.url.path.split('/').last}');
        return http.Response('', 204);
      }),
    );
    await client.signInAnonymously();
    final liked = await CbSocial(client).toggleLike('pm-1', 3);
    expect(liked, isTrue);
    expect(calls, containsAll(['POST moment_likes', 'PATCH public_moments']));
  });

  test('toggleLike：取消赞只删自己那条 like（回归：误删他人赞）', () async {
    final deletes = <Uri>[];
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        if (req.url.path.contains('moment_likes') && req.method == 'GET') {
          return http.Response(
            jsonEncode([
              {'liker_sub': 'u1'},
            ]),
            200,
          ); // 已赞
        }
        if (req.method == 'DELETE') deletes.add(req.url);
        return http.Response('', 204);
      }),
    );
    await client.signInAnonymously();
    final liked = await CbSocial(client).toggleLike('pm-1', 3);
    expect(liked, isFalse);
    expect(deletes, isNotEmpty);
    final q = Uri.splitQueryString(deletes.first.query);
    expect(q['moment_id'], 'eq.pm-1');
    expect(
      q['liker_sub'],
      'eq.u1',
      reason: 'moment_likes 主键是 (moment_id, liker_sub)，缺 liker_sub 会清掉所有人赞',
    );
  });

  test('feed(friends) 把作者与可见范围下推到服务端过滤', () async {
    final queries = <Uri>[];
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        queries.add(req.url);
        return http.Response('[]', 200);
      }),
    );
    await client.signInAnonymously();
    await CbSocial(client).feed('friends', limit: 30);
    final q = Uri.splitQueryString(queries.last.query);
    expect(q['visibility'], 'in.(friends,public)');
    expect(
      q['owner_sub'],
      startsWith('in.('),
      reason: '旧实现全量拉取后本地过滤，无关行会吃掉 limit 配额',
    );
    expect(q['owner_sub'], contains('u1'));
  });

  test('deleteMoment：非本人动态拒绝删除（回归：误清他人评论/赞）', () async {
    final deletes = <Uri>[];
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        if (req.url.path.contains('public_moments') && req.method == 'GET') {
          return http.Response(
            jsonEncode([
              {'owner_sub': 'u2'},
            ]),
            200,
          ); // 别人的动态
        }
        if (req.method == 'DELETE') deletes.add(req.url);
        return http.Response('', 204);
      }),
    );
    await client.signInAnonymously();
    await expectLater(
      () => CbSocial(client).deleteMoment('pm-9'),
      throwsA(isA<CbException>()),
    );
    expect(deletes, isEmpty, reason: '归属校验失败时不应发出任何级联删除请求');
  });

  test('pendingRequests 只 select 真实存在的列（回归：requester_name 400）', () async {
    late Uri uri;
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        uri = req.url;
        return http.Response('[]', 200);
      }),
    );
    await client.signInAnonymously();
    await CbSocial(client).pendingRequests();
    final q = Uri.splitQueryString(uri.query);
    expect(
      q['select'],
      isNot(contains('requester_name')),
      reason: 'friendships 建表没有 requester_name，select 它 PostgREST 直接 400',
    );
    expect(q['select'], contains('requester_sub'));
  });

  test('updateMoment：PATCH 必须带 owner_sub 条件（回归：只按 id 无法判断归属）', () async {
    http.Request? patch;
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        if (req.method == 'PATCH') patch = req;
        return http.Response('', 204);
      }),
    );
    await client.signInAnonymously();
    final social = CbSocial(client);
    await social.updateMoment('pm-7', text: '新文案', visibility: 'public');
    expect(patch, isNotNull, reason: 'updateMoment 应该发出 PATCH');
    expect(patch!.url.path, endsWith('/public_moments'));
    final q = Uri.splitQueryString(patch!.url.query);
    expect(q['id'], 'eq.pm-7');
    expect(
      q['owner_sub'],
      'eq.u1',
      reason: 'PATCH 对 0 行也返回 204，只按 id 更新无法确认改的是不是自己的动态',
    );
    final body = jsonDecode(patch!.body) as Map<String, dynamic>;
    expect(body['text'], '新文案');
    expect(body['visibility'], 'public');
    expect(
      body.containsKey('petName'),
      isFalse,
      reason: '未传的字段不应出现在 PATCH body 里（避免把宠物名清空）',
    );
  });

  test('feed 与 momentsOf 将 limit / offset 透传进 pgQuery', () async {
    final queries = <Uri>[];
    final client = CbClient(
      inner: MockClient((req) async {
        if (req.url.path.contains('signin')) {
          return http.Response(
            jsonEncode({'access_token': 't', 'expires_in': 7200, 'sub': 'u1'}),
            200,
          );
        }
        queries.add(req.url);
        return http.Response('[]', 200);
      }),
    );
    await client.signInAnonymously();
    final social = CbSocial(client);

    await social.feed('public', limit: 20, offset: 40);
    await social.momentsOf('u2', limit: 15, offset: 15);

    // momentsOf 先查好友关系，再按关系限定可见范围。
    expect(queries.length, 3);
    final qFeed = Uri.splitQueryString(queries[0].query);
    expect(qFeed['limit'], '20');
    expect(qFeed['offset'], '40');
    final qMoments = Uri.splitQueryString(queries[2].query);
    expect(qMoments['limit'], '15');
    expect(qMoments['offset'], '15');
    expect(qMoments['owner_sub'], 'eq.u2');
    expect(qMoments['visibility'], 'eq.public',
        reason: '不是好友时不能拿到「朋友」可见的动态');
  });
}
