import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';
import 'dart:math';

import '../utils/image_dir.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/cloud_space_repository.dart';
import '../../domain/models/cloud_space.dart';
import 'cb_client.dart';
import 'space_crypto.dart';
import 'space_sync.dart';

/// 云端时间列是 timestamptz：必须带时区写入，否则会被当成 UTC、差 8 小时。
String _nowUtc() => DateTime.now().toUtc().toIso8601String();

/// CloudBase 云端家庭同步引擎（复用 E2E 加密模型，无任何 AK/SK）。
///
/// 云端布局（PG bytea 方案：密文全部入库，云端依旧零知识）：
/// - 表 `families`：code/petId/petName/version/members（明文元数据，
///   服务端可校验邀请码）+ data_enc（快照密文 base64）
/// - 表 `family_keyrings`：wrapped（密码/恢复码包裹的 dataKey）
/// - 表 `family_images`：(code,name) → bytes（图片密文 base64）
///
/// 与 TOS 版的核心差异：
/// 1. 无 AK/SK——上传/下载走登录用户的临时 COS 凭证
/// 2. 家庭元数据（members/版本）放 NoSQL 集合，可并发小步更新，
///    不再整个 manifest 加密重传（减少 LWW 冲突面）
/// 3. 快照与图片仍是 E2E 密文，云端零知识
class CbSpaceSync {
  CbSpaceSync(this._db, this._spaces, this._cb);

  final AppDatabase _db;
  final CloudSpaceRepository _spaces;
  final CbClient _cb;

  static const familiesCol = 'families';
  static const keyringsCol = 'family_keyrings';

  // ---------- dataKey（沿用 TOS 版的钥匙串封装） ----------

  static Future<void> saveDataKey(String code, SecretKey key) =>
      SpaceSync.saveDataKey(code, key);
  static Future<SecretKey?> loadDataKey(String code) =>
      SpaceSync.loadDataKey(code);
  static Future<void> deleteDataKey(String code) =>
      SpaceSync.deleteDataKey(code);

  static String dataSnapshotId(String code) => 'data-$code';
  static String imageObjectId(String code, String name) =>
      'spaces/$code/img/$name.enc';

  // ---------- 创建家庭 ----------

  /// 创建家庭（manage 角色）。返回恢复码（仅此一次展示）。
  Future<String> createFamily({
    required CloudSpace space,
    required String passphrase,
    required dynamic pet,
  }) async {
    if (await _spaces.getByPet(space.petId) != null) {
      throw CbException('这只宠物已开启家庭同步');
    }
    if (_cb.sub == null || _cb.sub!.isEmpty) {
      throw CbException('请先登录');
    }
    final code = SpaceCrypto.generateCode();
    final dataKey = await SpaceCrypto.randomDataKey();
    final recovery = SpaceCrypto.generateRecoveryCode();

    final startedAt = DateTime.now();
    // 2) 快照密文（E2E：本机加密后 base64 入库）。
    final snapshot = await collectSnapshot(_db, space.petId);
    final enc = await SpaceCrypto.encryptJson(dataKey, snapshot.toJson());
    final b64 = base64Encode(enc);

    // 3) 元数据 + 密文一体写入（服务端可校验存在性）。
    await _cb.pgInsert(familiesCol, {
      'code': code,
      'petId': space.petId,
      'petName': (pet as dynamic).name as String? ?? '',
      'version': 1,
      'updatedAt': _nowUtc(),
      'updatedBy': space.memberName,
      'ownerUid': _cb.sub,
      'members': [
        {
          'name': space.memberName,
          'role': 'manage',
          'uid': _cb.sub,
          'addedAt': _nowUtc(),
        }
      ],
      'dataEnc': b64,
      'imageCount': snapshot.imageNames.length,
    });

    // 3) keyring（密文 dataKey 双包裹；必须在 families 之后——FK 约束）。
    
    final keyringBody = {
      'pass': await SpaceCrypto.wrapKey(dataKey, passphrase),
      'recovery': await SpaceCrypto.wrapKey(dataKey, recovery),
    };
    await _cb.pgInsert(keyringsCol, {
      'code': code,
      'wrapped': keyringBody,
      'ownerUid': _cb.sub,
      'createdAt': _nowUtc(),
    });

    // 4) 图片密文逐张入库。
    await _uploadImages(code, dataKey, snapshot);

    await saveDataKey(code, dataKey);
    await _spaces.upsert(CloudSpace(
      petId: space.petId,
      code: code,
      endpoint: 'cloudbase', // 标记后端类型
      bucket: '',
      role: 'manage',
      memberName: space.memberName,
      deviceId: _cb.sub ?? '',
      lastVersion: 1,
      lastSyncAt: syncWatermark(startedAt),
      createdAt: startedAt,
    ));
    return recovery;
  }

  // ---------- 加入家庭 ----------

  /// 凭邀请码加入（邀请串格式与 TOS 版一致：CJINV1-…，
  /// 但 e=cloudbase、b=envId），服务端校验家庭存在性。
  Future<String> joinFamily({
    required String invite,
    required String memberName,
  }) async {
    final inv = parseInvitePublic(invite);
    if (inv == null || inv.endpoint != 'cloudbase') {
      throw CbException('邀请码不正确，请完整复制后再试');
    }
    if (_cb.sub == null || _cb.sub!.isEmpty) {
      throw CbException('请先登录');
    }

    // 1) 服务端校验：家庭存在 + keyring 存在。
    final fam = await _lookupFamily(inv.code);
    if (fam == null) throw CbException('家庭不存在或邀请码已失效');
    final wrapped = fam['wrapped'] as Map<String, dynamic>?;
    if (wrapped == null) throw CbException('家庭密钥数据缺失');

    // 2) 解 dataKey（先密码后恢复码）。
    SecretKey dataKey;
    try {
      dataKey = await SpaceCrypto.unwrapKey(
          wrapped['pass'] as Map<String, dynamic>, inv.passphrase);
    } on SpaceAuthException {
      try {
        dataKey = await SpaceCrypto.unwrapKey(
            wrapped['recovery'] as Map<String, dynamic>, inv.passphrase);
      } on SpaceAuthException {
        throw CbException('家庭密码不正确，请联系主人重新生成邀请码');
      }
    }

    return _finishJoin(
      code: inv.code,
      dataKey: dataKey,
      fam: fam,
      memberName: memberName,
    );
  }

  /// 凭家庭暗号取家庭数据（含 wrapped 密钥包）；不存在返回 null。
  ///
  /// 权限加固后非成员不能直接读表，只能走函数按暗号精确取一行；
  /// 云端还没执行加固脚本时退回直接读表。
  Future<Map<String, dynamic>?> _lookupFamily(String code) async {
    try {
      final rows = await _cb.pgRpc('chongji_family_lookup', {'p_code': code});
      return rows.isEmpty ? null : rows.first;
    } on CbException catch (e) {
      if (e.code != CbClient.rpcMissingCode) rethrow;
    }
    final fam = await _cb.pgGetByCode(familiesCol, code);
    if (fam == null) return null;
    final ring = await _cb.pgGetByCode(keyringsCol, code);
    return {...fam, 'wrapped': ring?['wrapped']};
  }

  /// 两种加入方式的共同收尾：登记成员 → 快照落库 → 下载图片 → 绑定。
  Future<String> _finishJoin({
    required String code,
    required SecretKey dataKey,
    required Map<String, dynamic> fam,
    required String memberName,
  }) async {
    final startedAt = DateTime.now();
    final b64 = fam['dataEnc'] as String?;
    if (b64 == null || b64.isEmpty) throw CbException('家庭数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, base64Decode(b64)));
    // 先登记：加固后只有成员才能读图片。
    await _registerMember(code, memberName);
    final petId = await applySnapshot(_db, snapshot);
    await saveDataKey(code, dataKey);
    await _spaces.upsert(CloudSpace(
      petId: petId,
      code: code,
      endpoint: 'cloudbase',
      bucket: '',
      role: 'edit',
      memberName: memberName,
      deviceId: _cb.sub ?? '',
      lastVersion: fam['version'] as int? ?? 1,
      lastSyncAt: syncWatermark(startedAt),
      createdAt: startedAt,
    ));
    // 图片最后下：中断也不影响加入，之后同步会补齐。
    try {
      await _downloadImages(code, dataKey, snapshot.imageNames);
    } catch (_) {}
    return petId;
  }

  Future<void> _registerMember(String code, String name) async {
    try {
      await _cb.pgRpc('chongji_family_join', {'p_code': code, 'p_name': name});
      return;
    } on CbException catch (e) {
      if (e.code != CbClient.rpcMissingCode) rethrow;
    }
    final uid = _cb.sub ?? '';
    await _updateFamily(code, name, (fam) {
      final members = (fam['members'] as List<dynamic>? ?? const []).toList();
      if (members.whereType<Map<String, dynamic>>().any((m) => m['uid'] == uid)) {
        return null;
      }
      return {
        'members': [
          ...members,
          {'name': name, 'role': 'edit', 'uid': uid, 'addedAt': _nowUtc()},
        ],
      };
    });
  }

  static const _maxAttempts = 5;
  static const _busyMessage = '家人正在同时更新，请稍后再试';

  /// 读家庭元数据（不含快照密文，密文可能有几 MB）。
  Future<Map<String, dynamic>?> _familyMeta(String code) async {
    final rows = await _cb.pgQuery(familiesCol, 'code=eq.$code',
        select: 'code,version,members', limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// 乐观锁更新家庭行：只有 version 没变才写入，被别人抢先则重读重试。
  /// version 必须 +1：sync() 以它判定是否拉取，不加主人端就感知不到变化。
  Future<void> _updateFamily(
    String code,
    String by,
    Map<String, dynamic>? Function(Map<String, dynamic> fam) build,
  ) async {
    for (var i = 0; i < _maxAttempts; i++) {
      final fam = await _familyMeta(code);
      if (fam == null) throw CbException('家庭已被解散');
      final fields = build(fam);
      if (fields == null) return;
      final version = fam['version'] as int? ?? 0;
      if (await _casFamily(code, version, {...fields, 'updatedBy': by})) return;
    }
    throw CbException(_busyMessage);
  }

  Future<bool> _casFamily(
          String code, int version, Map<String, dynamic> fields) =>
      _cb.pgCompareAndSet(
        familiesCol,
        'code=eq.$code&version=eq.$version',
        {...fields, 'version': version + 1, 'updatedAt': _nowUtc()},
        returning: 'version',
      );

  // ---------- 同步 ----------

  /// 同一家庭的同步排队执行：启动、回前台、保存后都会触发，
  /// 并发跑会互相抢版本号。
  static final Map<String, Future<void>> _queue = {};

  Future<SyncOutcome> sync(CloudSpace space) {
    final prev = _queue[space.code] ?? Future<void>.value();
    final run = prev.then((_) => _sync(space));
    late final Future<void> tail;
    tail = run.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_queue[space.code], tail)) _queue.remove(space.code);
    });
    _queue[space.code] = tail;
    return run;
  }

  Future<SyncOutcome> _sync(CloudSpace requested) async {
    // 排队期间绑定可能已更新，或用户已退出家庭。
    final bound = await _spaces.getByPet(requested.petId);
    if (bound == null) return SyncOutcome.upToDate;
    var space = bound;
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失，请重新加入家庭');

    var pulled = false;
    var rejoined = false;
    for (var i = 0; i < _maxAttempts; i++) {
      final startedAt = DateTime.now();
      var fam = await _familyMeta(space.code);
      if (fam == null && !rejoined) {
        // 加固后看不到这一行，也可能是本机登录身份变了：凭暗号重新登记。
        rejoined = true;
        if (await _lookupFamily(space.code) != null) {
          await _registerMember(space.code, space.memberName);
          fam = await _familyMeta(space.code);
        }
      }
      if (fam == null) throw CbException('家庭已被解散');
      final adopted = await _adoptIdentity(fam, space);
      if (adopted != null) {
        space = adopted;
        fam = await _familyMeta(space.code);
        if (fam == null) throw CbException('家庭已被解散');
      }
      final remoteVersion = fam['version'] as int? ?? 0;

      // 必须在拉取之前判断离线修改（拉取会推进水位线）。
      var needPush = await hasLocalChanges(
          _db, space.petId, space.lastSyncAt ?? DateTime(2000));
      if (remoteVersion > space.lastVersion) {
        final (version, snapshot) = await _fetchSnapshot(space.code, dataKey);
        // 读密文时又有人推了新版本：以密文所在的版本为准，成员表重读。
        if (version != remoteVersion) continue;
        await applySnapshot(_db, snapshot);
        needPush = needPush || await localAheadOf(_db, snapshot);
        pulled = true;
        space = space.copyWith(
          role: _roleIn(fam, space),
          lastVersion: version,
          // 还有没推的内容时不推进水位线：万一推送失败，下次仍能发现。
          lastSyncAt: needPush ? null : syncWatermark(startedAt),
        );
        await _spaces.upsert(space);
        await _downloadImages(space.code, dataKey, snapshot.imageNames);
      }

      if (!needPush || !space.canWrite) {
        if (!pulled) await _fillMissingImages(space, dataKey);
        return pulled ? SyncOutcome.pulled : SyncOutcome.upToDate;
      }

      final snapshot = await collectSnapshot(_db, space.petId);
      // 图片先到，数据和版本最后推进。
      await _uploadImages(space.code, dataKey, snapshot);
      final b64 = base64Encode(
          await SpaceCrypto.encryptJson(dataKey, snapshot.toJson()));
      final won = await _casFamily(space.code, remoteVersion, {
        'dataEnc': b64,
        'imageCount': snapshot.imageNames.length,
        'updatedBy': space.memberName,
      });
      if (!won) continue; // 家人抢先推送：重新拉取合并后再推
      await _spaces.upsert(space.copyWith(
        lastVersion: remoteVersion + 1,
        lastSyncAt: syncWatermark(startedAt),
      ));
      return SyncOutcome.pushed;
    }
    throw CbException(_busyMessage);
  }

  /// 本机换了登录账号（如手机号换邮箱）：把成员表里的旧身份换成新身份，
  /// 角色不变，不用重新加入家庭。没换账号返回 null。
  Future<CloudSpace?> _adoptIdentity(
      Map<String, dynamic> fam, CloudSpace space) async {
    final uid = _cb.sub ?? '';
    final old = space.deviceId;
    if (uid.isEmpty || old.isEmpty || uid == old) return null;
    List<Map<String, dynamic>> membersOf(Map<String, dynamic> f) =>
        (f['members'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    bool has(List<Map<String, dynamic>> ms, String id) =>
        ms.any((m) => m['uid'] == id);

    await _updateFamily(space.code, space.memberName, (latest) {
      final members = membersOf(latest);
      if (has(members, uid) || !has(members, old)) return null;
      return {
        if (space.canManage) 'ownerUid': uid,
        'members': [
          for (final m in members) m['uid'] == old ? {...m, 'uid': uid} : m,
        ],
      };
    });
    final next = space.copyWith(deviceId: uid);
    await _spaces.upsert(next);
    return next;
  }

  Future<(int, SpaceSnapshot)> _fetchSnapshot(
      String code, SecretKey dataKey) async {
    final rows = await _cb.pgQuery(familiesCol, 'code=eq.$code',
        select: 'version,data_enc', limit: 1);
    final b64 = rows.isEmpty ? null : rows.first['dataEnc'] as String?;
    if (b64 == null || b64.isEmpty) throw CbException('云端数据不存在');
    return (
      rows.first['version'] as int? ?? 0,
      SpaceSnapshot.fromJson(
          await SpaceCrypto.decryptJson(dataKey, base64Decode(b64))),
    );
  }

  /// 成员角色以云端为准。
  String _roleIn(Map<String, dynamic> fam, CloudSpace space) {
    final uid = _cb.sub ?? space.deviceId;
    for (final m in fam['members'] as List<dynamic>? ?? const []) {
      if (m is Map<String, dynamic> && m['uid'] == uid) {
        return m['role'] as String? ?? space.role;
      }
    }
    return space.role;
  }

  // ---------- 成员管理（主人） ----------

  Future<void> updateMembers(
      CloudSpace space, List<SpaceMember> members) async {
    if (!space.canManage) throw CbException('只有主人可以管理成员');
    await _updateFamily(space.code, space.memberName, (_) => {
          'members': [
            for (final m in members)
              {
                'name': m.name,
                'role': m.role,
                'uid': m.deviceId,
                'addedAt': m.addedAt?.toUtc().toIso8601String(),
              }
          ],
        });
  }

  /// 改家庭密码：重新包裹 dataKey（数据不重加密）。返回新恢复码。
  Future<String> changePassphrase(
      CloudSpace space, String newPass) async {
    if (!space.canManage) throw CbException('只有主人可以改密码');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失');
    final recovery = SpaceCrypto.generateRecoveryCode();
    final ring = await _cb.pgGetByCode(keyringsCol, space.code);
    if (ring == null) throw CbException('密钥数据缺失');
    await _cb.pgUpdateByCode(keyringsCol, space.code, {
      'wrapped': {
        'pass': await SpaceCrypto.wrapKey(dataKey, newPass),
        'recovery': await SpaceCrypto.wrapKey(dataKey, recovery),
      },
    });
    return recovery;
  }

  /// 解散/退出。
  Future<void> leaveSpace(CloudSpace space) async {
    // 等正在跑的同步收尾，免得它把刚删的绑定又写回来。
    await (_queue[space.code] ?? Future<void>.value())
        .timeout(const Duration(seconds: 5), onTimeout: () {});
    await _spaces.delete(space.petId);
    await deleteDataKey(space.code);
  }

  // ---------- 内部 ----------

  /// 只上传云端还没有的图片（文件名是 uuid，内容不会变）。
  Future<void> _uploadImages(
      String code, SecretKey dataKey, SpaceSnapshot snapshot) async {
    if (snapshot.imageNames.isEmpty) return;
    final remote = await _remoteImageNames(code);
    final dir = await resolveAppImageDir();
    for (final name in snapshot.imageNames) {
      if (remote.contains(name)) continue;
      final local = File('${dir.path}/$name');
      if (!await local.exists()) continue;
      final b64 = base64Encode(await SpaceCrypto.encryptBytes(
          dataKey, await local.readAsBytes()));
      await _cb.pgInsert('family_images', {
        'code': code,
        'name': name,
        'bytes': b64,
      });
    }
  }

  Future<Set<String>> _remoteImageNames(String code) async {
    const page = 500;
    final out = <String>{};
    while (true) {
      final rows = await _cb.pgQuery('family_images', 'code=eq.$code',
          select: 'name', order: 'name.asc', limit: page, offset: out.length);
      final before = out.length;
      out.addAll(rows.map((r) => '${r['name']}'));
      // 不按「不足一页」判断结束：服务端可能把每页上限压得更低。
      if (out.length == before) return out;
    }
  }

  Future<void> _downloadImages(
      String code, SecretKey dataKey, List<String> names) async {
    final dir = await resolveAppImageDir();
    for (final name in names) {
      final target = File('${dir.path}/$name');
      if (await target.exists()) continue;
      final rows = await _cb.pgQuery('family_images',
          'code=eq.$code&name=eq.$name', select: 'bytes', limit: 1);
      final b64 = rows.isEmpty ? null : rows.first['bytes'] as String?;
      if (b64 == null) continue;
      try {
        // 先写临时文件再改名：中途被杀不会留下打不开的半张图。
        final tmp = File('${target.path}.part');
        await tmp.writeAsBytes(
            await SpaceCrypto.decryptBytes(dataKey, base64Decode(b64)));
        await tmp.rename(target.path);
      } catch (_) {}
    }
  }

  static final Set<String> _imagesChecked = {};

  /// 补下之前因断网漏掉的图片（每次启动每个家庭只查一遍）。
  Future<void> _fillMissingImages(CloudSpace space, SecretKey dataKey) async {
    if (!_imagesChecked.add(space.code)) return;
    try {
      final snapshot = await collectSnapshot(_db, space.petId);
      await _downloadImages(space.code, dataKey, snapshot.imageNames);
    } catch (_) {
      _imagesChecked.remove(space.code);
    }
  }

  // ---------- 家庭配对码（10 分钟，一次性） ----------
  //
  // 形如 `123456-ABCD-EFGH`：前 6 位数字只用来在云端找到这一行，
  // 完整的码才是解开 dataKey 的口令，后 8 位从不上传。
  // 旧版把 6 位码明文和它包裹的密钥存在同一行，读到该行就能解开家庭数据。

  static const pairCodesCol = 'family_pair_codes';
  static const pairCodeLifetime = Duration(minutes: 10);
  static const _pairAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// 归一用户输入（忽略大小写、空格和横线）；不是配对码返回 null。
  static String? normalizePairCode(String input) {
    final t = input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    return RegExp('^[0-9]{6}[$_pairAlphabet]{8}\$').hasMatch(t) ? t : null;
  }

  static String _randomPairCode() {
    final rnd = Random.secure();
    return List.generate(6, (_) => rnd.nextInt(10)).join() +
        List.generate(
            8, (_) => _pairAlphabet[rnd.nextInt(_pairAlphabet.length)]).join();
  }

  static String _formatPairCode(String c) =>
      '${c.substring(0, 6)}-${c.substring(6, 10)}-${c.substring(10)}';

  /// 主人生成配对码。
  Future<String> generatePairCode(CloudSpace space) async {
    if (!space.canManage) throw CbException('只有主人可以邀请家人');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失，请重新加入家庭');
    // 旧码作废：只保留最新一个，也清掉旧版留下的明文配对码。
    await _cb.pgDeleteWhere(pairCodesCol, 'family_code=eq.${space.code}');
    final pair = _randomPairCode();
    final expiresAt = DateTime.now().toUtc().add(pairCodeLifetime);
    await _cb.pgInsert(pairCodesCol, {
      'id': const Uuid().v4(),
      'familyCode': space.code,
      'pairCode': pair.substring(0, 6),
      'wrappedKey': {
        ...await SpaceCrypto.wrapKey(dataKey, pair),
        // 家庭暗号用 dataKey 加密携带：领取前不暴露是哪个家庭。
        'fc': base64Encode(
            await SpaceCrypto.encryptJson(dataKey, {'code': space.code})),
      },
      'expiresAt': expiresAt.toIso8601String(),
    });
    return _formatPairCode(pair);
  }

  Future<List<Map<String, dynamic>>> _lookupPair(String locator) async {
    try {
      return await _cb.pgRpc('chongji_pair_lookup', {'p_locator': locator});
    } on CbException catch (e) {
      if (e.code != CbClient.rpcMissingCode) rethrow;
    }
    return _cb.pgQuery(
      pairCodesCol,
      'pair_code=eq.$locator&used_at=is.null',
      select: 'id,wrapped_key,expires_at',
      order: 'created_at.desc',
      limit: 5,
    );
  }

  /// 领取一次性配对码：删掉那一行，删不到说明别人已经用掉了。
  Future<bool> _consumePair(String id) async {
    try {
      final rows = await _cb.pgRpc('chongji_pair_consume', {'p_id': id});
      return rows.isNotEmpty;
    } on CbException catch (e) {
      if (e.code != CbClient.rpcMissingCode) rethrow;
    }
    return _cb.pgCompareAndSet(
      pairCodesCol,
      'id=eq.$id&used_at=is.null',
      {'usedAt': _nowUtc()},
      returning: 'id',
    );
  }

  /// 家人凭配对码加入：找到密钥包 → 解锁 → 领取 → 拉快照 → 登记。
  Future<String> joinByPairCode({
    required String pairCode,
    required String memberName,
  }) async {
    if (_cb.sub == null || _cb.sub!.isEmpty) {
      throw CbException('请先登录');
    }
    final code = normalizePairCode(pairCode);
    if (code == null) {
      throw CbException('配对码格式不对，应形如 123456-ABCD-EFGH（6 位旧码请主人升级后重新生成）');
    }
    final now = DateTime.now();
    for (final row in await _lookupPair(code.substring(0, 6))) {
      final exp = DateTime.tryParse('${row['expiresAt']}');
      if (exp == null || !exp.isAfter(now)) continue;
      final wrapped = row['wrappedKey'];
      if (wrapped is! Map<String, dynamic> || wrapped['fc'] is! String) continue;
      final SecretKey dataKey;
      try {
        dataKey = await SpaceCrypto.unwrapKey(wrapped, code);
      } on SpaceAuthException {
        continue; // 前 6 位撞车或后 8 位输错
      }
      final famCode = '${(await SpaceCrypto.decryptJson(
        dataKey,
        base64Decode(wrapped['fc'] as String),
      ))['code']}';
      if (!await _consumePair('${row['id']}')) {
        throw CbException('配对码已被使用，请向主人索取新码');
      }
      final fam = await _lookupFamily(famCode);
      if (fam == null) throw CbException('家庭不存在或已解散');
      return _finishJoin(
        code: famCode,
        dataKey: dataKey,
        fam: fam,
        memberName: memberName,
      );
    }
    throw CbException('配对码不正确或已过期，请核对或向主人索取新码');
  }

  // ---------- 轻量复用（直接引用 space_sync 顶层纯函数） ----------

  Future<SpaceSnapshot> collectSnapshotLocal(String petId) =>
      collectSnapshot(_db, petId);

  Future<bool> hasLocalChangesFor(String petId, DateTime since) =>
      hasLocalChanges(_db, petId, since);

  Future<String> applySnapshotTo(SpaceSnapshot s) => applySnapshot(_db, s);
}

/// 解析邀请码（复用 space_sync.parseInvite）。
({String endpoint, String bucket, String code, String passphrase})?
    parseInvitePublic(String text) => parseInvite(text);
