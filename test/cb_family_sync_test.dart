import 'dart:convert';
import 'dart:io';

import 'package:chongji/core/cloud/cb_client.dart';
import 'package:chongji/core/cloud/cb_social.dart';
import 'package:chongji/core/cloud/cb_space_sync.dart';
import 'package:chongji/core/cloud/space_sync.dart';
import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/data/repositories/cloud_space_repository.dart';
import 'package:chongji/data/repositories/health_record_repository.dart';
import 'package:chongji/data/repositories/moment_repository.dart';
import 'package:chongji/domain/models/cloud_space.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/health_record.dart';
import 'package:chongji/domain/models/moment.dart';
import 'package:chongji/domain/models/pet.dart';
import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_postgrest.dart';

/// 真实 PostgREST 地址（验证加固 SQL 用，见 cloudbase/README.md）；
/// 不设则跑内存版云端。
final _realUrl = Platform.environment['CHONGJI_PGRST_URL'];

/// 真实库是否已执行加固脚本（设为 0 可验证旧权限下的兼容路径）。
final _hardened =
    _realUrl != null && Platform.environment['CHONGJI_HARDENED'] != '0';

/// 一台「手机」：独立的数据库和登录身份。
class Phone {
  Phone(FakeCloud cloud, this.uid)
      : db = AppDatabase(NativeDatabase.memory()),
        client = CbClient(
          inner: MockClient((req) => _realUrl == null
              ? cloud.handle(req, uid)
              : _forward(req, uid)),
        ) {
    spaces = CloudSpaceRepository(db);
    sync = CbSpaceSync(db, spaces, client);
    records = HealthRecordRepository(db);
    moments = MomentRepository(db);
  }

  final String uid;
  final AppDatabase db;
  final CbClient client;
  late final CloudSpaceRepository spaces;
  late final CbSpaceSync sync;
  late final HealthRecordRepository records;
  late final MomentRepository moments;

  /// 新手机：不读共用存储里别人的会话，直接登录。
  Future<void> signIn(Map<String, String> store) async {
    store.removeWhere((k, _) => k.startsWith('chongji.cb.'));
    await client.restoreOnce();
    await client.signInAnonymously();
  }

  Future<CloudSpace> get space async => (await spaces.getByPet('pet-1'))!;
  Future<SyncOutcome> doSync() async => sync.sync(await space);

  /// 写一条指定修改时间的体重记录（模拟过去某刻的离线修改）。
  Future<void> writeWeight(String id, double kg, DateTime at) =>
      db.into(db.healthRecords).insertOnConflictUpdate(
            AppDatabase.toHealthRecordsCompanion(HealthRecord(
              id: id,
              petId: 'pet-1',
              type: HealthRecordType.weight,
              date: at,
              value: kg,
              createdAt: at,
              updatedAt: at,
            )),
          );

  Future<Set<String>> recordIds() async =>
      (await records.getByPet('pet-1')).map((r) => r.id).toSet();
}

/// 把请求转给本机 PostgREST：登录就地应答，JWT 用测试密钥签。
Future<http.Response> _forward(http.Request req, String uid) async {
  if (req.url.path.contains('/signin/anonymously')) {
    return http.Response(
        jsonEncode({'access_token': uid, 'expires_in': 7200, 'sub': uid}), 200);
  }
  String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  final head = '${b64(utf8.encode('{"alg":"HS256","typ":"JWT"}'))}.'
      '${b64(utf8.encode(jsonEncode({'role': 'authenticated', 'sub': uid})))}';
  final mac = await Hmac.sha256().calculateMac(utf8.encode(head),
      secretKey: SecretKey(utf8.encode('0123456789abcdef0123456789abcdef')));
  final path = req.url.path.replaceFirst('/v1/rdb/rest', '');
  final out = http.Request(
      req.method, Uri.parse('$_realUrl$path?${req.url.query}'))
    ..headers.addAll(req.headers)
    ..headers['Authorization'] = 'Bearer $head.${b64(mac.bytes)}'
    ..bodyBytes = req.bodyBytes;
  return HttpOverrides.runWithHttpOverrides(() async {
    final client = http.Client();
    try {
      return await http.Response.fromStream(await client.send(out));
    } finally {
      client.close();
    }
  }, _RealHttp());
}

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final store = <String, String>{};
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory docs;
  late FakeCloud cloud;
  late Phone owner;
  late Phone family;
  var run = 0;

  setUp(() async {
    store.clear();
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        final key = call.arguments['key'];
        switch (call.method) {
          case 'read':
            return store[key];
          case 'write':
            store['$key'] = '${call.arguments['value']}';
          case 'delete':
            store.remove(key);
        }
        return null;
      },
    );
    docs = await Directory.systemTemp.createTemp('chongji-test');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => docs.path,
    );
    cloud = FakeCloud();
    final id = '${DateTime.now().microsecondsSinceEpoch}-${run++}';
    owner = Phone(cloud, 'owner-$id');
    family = Phone(cloud, 'family-$id');
    // 两台手机在测试里共用一份安全存储：登录前清掉对方的会话，
    // 否则后恢复的会读到对方的身份。
    await owner.signIn(store);
    await family.signIn(store);

    final pet = Pet(
      id: 'pet-1',
      name: '九月',
      species: PetSpecies.cat,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );
    await owner.db
        .into(owner.db.pets)
        .insert(AppDatabase.toPetsCompanion(pet));
    await owner.sync.createFamily(
      space: CloudSpace(
        petId: 'pet-1',
        code: '',
        endpoint: 'cloudbase',
        bucket: '',
        role: 'manage',
        memberName: '主人',
        createdAt: DateTime.now(),
      ),
      passphrase: 'secret-pass',
      pet: pet,
    );
  });

  tearDown(() async {
    await owner.db.close();
    await family.db.close();
    await docs.delete(recursive: true);
  });

  Future<void> join() async {
    final code = await owner.sync.generatePairCode(await owner.space);
    await family.sync.joinByPairCode(pairCode: code, memberName: '家人');
    await owner.doSync(); // 主人拉到新成员
  }

  test('配对码：云端只存前 6 位，用一次即失效', () async {
    final code = await owner.sync.generatePairCode(await owner.space);
    expect(code, matches(RegExp(r'^\d{6}-[A-Z0-9]{4}-[A-Z0-9]{4}$')));
    if (_realUrl == null) {
      final sent = cloud.requests.map((r) => r.body).join();
      expect(sent, contains(code.substring(0, 6)));
      expect(sent, isNot(contains(code.substring(7, 11))));
      expect(sent, isNot(contains(code.replaceAll('-', ''))));
    }

    final wrong = '${code.substring(0, 12)}${code.endsWith('AA') ? 'BB' : 'AA'}'
        .padRight(16, 'A')
        .substring(0, 16);
    await expectLater(
      family.sync.joinByPairCode(pairCode: wrong, memberName: '家人'),
      throwsA(isA<CbException>()),
    );
    // 输错不作废；小写、去掉横线也能用。
    await family.sync.joinByPairCode(
        pairCode: code.replaceAll('-', '').toLowerCase(), memberName: '家人');
    expect((await family.space).role, 'edit');
    await expectLater(
      family.sync.joinByPairCode(pairCode: code, memberName: '家人'),
      throwsA(isA<CbException>()),
    );
  });

  test('凭完整邀请码加入（密码与恢复码路径）', () async {
    final invite = buildInvite(
      endpoint: 'cloudbase',
      bucket: 'env',
      code: (await owner.space).code,
      passphrase: 'secret-pass',
    );
    await family.sync.joinFamily(invite: invite, memberName: '家人');
    expect((await family.space).code, (await owner.space).code);
  });

  test('离线修改在家人先推送后仍会推上去，且不会被删', () async {
    await join();
    final t0 = DateTime.now();
    // 家人离线记了一条，时间早于主人随后推送的记录。
    await family.writeWeight('offline', 4.1, t0.add(const Duration(seconds: 2)));
    await owner.writeWeight('later', 4.2, t0.add(const Duration(seconds: 9)));
    expect(await owner.doSync(), SyncOutcome.pushed);

    expect(await family.doSync(), SyncOutcome.pushed);
    expect(await family.recordIds(), {'offline', 'later'});
    await owner.doSync();
    expect(await owner.recordIds(), {'offline', 'later'});
  });

  test('旧版误标为已同步而滞留的记录会被补推', () async {
    await join();
    // updatedAt 早于 lastSyncAt：时间水位线发现不了。
    await family.writeWeight('stuck', 4.0, DateTime(2026, 6, 1));
    await owner.writeWeight('new', 4.2,
        DateTime.now().add(const Duration(seconds: 5)));
    await owner.doSync();
    expect(await family.doSync(), SyncOutcome.pushed);
    await owner.doSync();
    expect(await owner.recordIds(), containsAll(['stuck', 'new']));
  });

  test('删除会同步给家人', () async {
    await owner.writeWeight('r1', 4, DateTime(2026, 6, 1));
    await owner.db.customStatement(
        "UPDATE cloud_spaces SET last_sync_at = 0"); // 视为未推送
    await owner.doSync();
    await join();
    expect(await family.recordIds(), {'r1'});
    await owner.records.delete('r1');
    await owner.doSync();
    await family.doSync();
    expect(await family.recordIds(), isEmpty);
  });

  test('推送时被抢先：合并后重试，不覆盖对方', () async {
    await join();
    final soon = DateTime.now().add(const Duration(seconds: 5));
    await owner.writeWeight('from-owner', 4.1, soon);
    await family.writeWeight('from-family', 4.2, soon);
    // 两台手机同时同步。
    await Future.wait([owner.doSync(), family.doSync()]);
    await owner.doSync();
    await family.doSync();
    await owner.doSync();
    expect(await owner.recordIds(), {'from-owner', 'from-family'});
    expect(await family.recordIds(), {'from-owner', 'from-family'});
  });

  test('版本号被抢先提交时条件更新失败并重试', () async {
    await owner.writeWeight('x', 4.1,
        DateTime.now().add(const Duration(seconds: 5)));
    var stolen = false;
    cloud.beforePatch = () {
      if (stolen) return;
      stolen = true;
      cloud.tables['families']!.single['version'] = 2;
    };
    expect(await owner.doSync(), SyncOutcome.pushed);
    expect(cloud.tables['families']!.single['version'], 3);
  }, skip: _realUrl != null);

  test('「仅自己」的时刻不给家人；从家庭改为仅自己后家人侧消失', () async {
    Moment m(String id, String visibility) => Moment(
          id: id,
          petId: 'pet-1',
          type: MomentType.custom,
          date: DateTime(2026, 6, 1),
          title: '标题-$id',
          visibility: visibility,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
    await owner.moments.upsert(m('shared', 'family'));
    await owner.moments.upsert(m('secret', 'private'));
    await owner.doSync();
    await join();
    Future<List<String>> seen(Phone p) async =>
        (await p.moments.getAll()).map((x) => x.id).toList()..sort();
    expect(await seen(family), ['shared']);

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await owner.moments.upsert(m('shared', 'private'));
    await owner.doSync();
    await family.doSync();
    expect(await seen(family), isEmpty);

    // 家人再推一次，也不能反过来删掉主人自己的那份。
    await family.writeWeight('w', 4,
        DateTime.now().add(const Duration(seconds: 5)));
    await family.doSync();
    await owner.doSync();
    expect(await seen(owner), ['secret', 'shared']);
  });

  test('主人换登录账号：成员表换成新身份，仍是主人，照常同步', () async {
    await join();
    final next = Phone(cloud, '${owner.uid}-email');
    addTearDown(next.db.close);
    await next.signIn(store);
    final snap = await collectSnapshot(owner.db, 'pet-1');
    await applySnapshotIn(next.db, snap, docs.path);
    await next.spaces.upsert(await owner.space);
    await next.writeWeight(
        'after', 4, DateTime.now().add(const Duration(seconds: 5)));
    expect(await next.doSync(), SyncOutcome.pushed);

    final space = await next.space;
    expect(space.deviceId, next.uid);
    expect(space.role, 'manage');
    final fam = (await next.client
            .pgQuery('families', 'code=eq.${space.code}', limit: 1))
        .single;
    expect(fam['ownerUid'], next.uid);
    expect((fam['members'] as List).map((m) => m['uid']),
        unorderedEquals([next.uid, family.uid]));

    await family.doSync();
    expect(await family.recordIds(), contains('after'));
  }, skip: _hardened ? '加固后旧身份的行不可见，走重新登记' : false);

  test('图片只上传一次', () async {
    final dir = Directory('${docs.path}/images')..createSync();
    File('${dir.path}/a.jpg').writeAsBytesSync([1, 2, 3]);
    await owner.moments.upsert(Moment(
      id: 'm',
      petId: 'pet-1',
      type: MomentType.custom,
      date: DateTime(2026, 6, 1),
      title: 't',
      imagePaths: ['${dir.path}/a.jpg'],
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ));
    await owner.doSync();
    await owner.writeWeight('w', 4,
        DateTime.now().add(const Duration(seconds: 5)));
    expect(await owner.doSync(), SyncOutcome.pushed);
    final uploads = cloud.requests.where(
        (r) => r.method == 'POST' && r.url.path.endsWith('family_images'));
    expect(uploads, hasLength(1));
  }, skip: _realUrl != null);

  group('加固后的权限（真实 PostgREST）', () {
    late Phone stranger;
    setUp(() async {
      stranger = Phone(cloud, 'stranger-${DateTime.now().microsecondsSinceEpoch}');
      await stranger.signIn(store);
    });
    tearDown(() => stranger.db.close());

    test('陌生人读不到也改不了家庭数据', () async {
      await join();
      final code = (await owner.space).code;
      final cb = stranger.client;
      for (final t in ['families', 'family_keyrings', 'family_images', 'family_pair_codes']) {
        expect(await cb.pgQuery(t, ''), isEmpty, reason: t);
      }
      expect(
        await cb.pgCompareAndSet('families', 'code=eq.$code', {'version': 99},
            returning: 'version'),
        isFalse,
      );
      expect(await owner.doSync(), SyncOutcome.upToDate);
    });

    test('普通成员不能改成员表；主人可以设只读，只读成员不能写', () async {
      await join();
      final code = (await owner.space).code;
      await expectLater(
        family.client.pgCompareAndSet('families', 'code=eq.$code',
            {'members': <Object>[]}, returning: 'version'),
        throwsA(isA<CbException>()),
      );
      await owner.sync.updateMembers(await owner.space, [
        SpaceMember(name: '主人', role: 'manage', deviceId: owner.uid),
        SpaceMember(name: '家人', role: 'view', deviceId: family.uid),
      ]);
      await family.doSync();
      expect((await family.space).role, 'view');
      expect(
        await family.client.pgCompareAndSet(
            'families', 'code=eq.$code', {'version': 99}, returning: 'version'),
        isFalse,
      );
    });

    test('社交：手机号不可见，动态按关系可见，计数正确', () async {
      final a = CbSocial(owner.client);
      final b = CbSocial(family.client);
      final phone = '+86138${owner.uid.hashCode.abs().toString().padLeft(8, '0').substring(0, 8)}';
      Future<void> user(Phone p, String name, String? phone) =>
          p.client.pgInsert('users', {'sub': p.uid, 'name': name, 'phone': phone});
      await user(owner, '阿一', phone);
      await user(family, '', null);
      await user(stranger, '', null); // 两个没手机号的用户不冲突

      expect(await b.findByPhone(phone), {'sub': owner.uid, 'name': '阿一'});
      expect(await family.client.pgQuery('users', 'phone=eq.$phone'), isEmpty);
      expect(await b.nameOf(owner.uid), '阿一');

      Future<void> post(String id, String visibility) =>
          owner.client.pgInsert('public_moments', {
            'id': '$id-${owner.uid}',
            'ownerSub': owner.uid,
            'text': id,
            'visibility': visibility,
          });
      await post('f', 'friends');
      await post('p', 'public');
      expect((await b.momentsOf(owner.uid)).map((r) => r['text']), ['p']);
      expect(await family.client.pgQuery('public_moments', 'id=eq.f-${owner.uid}'), isEmpty);

      final fs = 'fs-${family.uid}';
      await family.client.pgInsert('friendships', {
        'id': fs, 'requesterSub': family.uid, 'addresseeSub': owner.uid, 'status': 'pending',
      });
      await b.handleRequest(fs, true); // 申请人不能自己通过
      expect(await b.friends(), isEmpty);
      expect(await a.pendingRequests(), hasLength(1));
      await a.handleRequest(fs, true);
      expect((await b.friends()).single['name'], '阿一');
      expect((await b.momentsOf(owner.uid)).map((r) => r['text']).toSet(), {'f', 'p'});

      final id = 'f-${owner.uid}';
      expect(await b.toggleLike(id, 0), isTrue);
      await b.addComment(id, '可爱');
      final row = (await a.momentsOf(owner.uid)).firstWhere((r) => r['id'] == id);
      expect((row['likeCount'], row['commentCount']), (1, 1));
      expect(await a.interactions(), hasLength(2));
      await expectLater(CbSocial(stranger.client).addComment(id, 'x'),
          throwsA(isA<CbException>()));
      await a.deleteMoment(id);
      expect(await family.client.pgQuery('moment_comments', 'moment_id=eq.$id'), isEmpty);
    });

    test('登录身份变了，凭本机暗号自动重新登记', () async {
      await join();
      final next = Phone(cloud, '${family.uid}-new');
      addTearDown(next.db.close);
      await next.signIn(store);
      final snap = await collectSnapshot(family.db, 'pet-1');
      await applySnapshotIn(next.db, snap, docs.path);
      await next.spaces.upsert(await family.space);
      await next.writeWeight('after', 4,
          DateTime.now().add(const Duration(seconds: 5)));
      expect(await next.doSync(), SyncOutcome.pushed);
    });
  }, skip: _hardened ? false : '需要已加固的 CHONGJI_PGRST_URL');
}
