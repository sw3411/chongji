import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';
import 'dart:math';

import '../../app/image_store.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/cloud_space_repository.dart';
import '../../domain/models/cloud_space.dart';
import 'cb_client.dart';
import 'space_crypto.dart';
import 'space_sync.dart';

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
      'updatedAt': DateTime.now().toIso8601String(),
      'updatedBy': space.memberName,
      'ownerUid': _cb.sub,
      'members': [
        {
          'name': space.memberName,
          'role': 'manage',
          'uid': _cb.sub,
          'addedAt': DateTime.now().toIso8601String(),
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
      'createdAt': DateTime.now().toIso8601String(),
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
      lastSyncAt: DateTime.now(),
      createdAt: DateTime.now(),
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
    final fam = await _cb.pgGetByCode(familiesCol, inv.code);
    if (fam == null) throw CbException('家庭不存在或邀请码已失效');
    final ring = await _cb.pgGetByCode(keyringsCol, inv.code);
    if (ring == null) throw CbException('家庭密钥数据缺失');

    // 2) 解 dataKey（先密码后恢复码）。
    final wrapped = ring['wrapped'] as Map<String, dynamic>;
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

    // 3) 拉快照（families.dataEnc base64）落库。
    final b64 = fam['dataEnc'] as String?;
    if (b64 == null || b64.isEmpty) throw CbException('家庭数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, base64Decode(b64)));
    final petId = await applySnapshot(_db, snapshot);
    await saveDataKey(inv.code, dataKey);
    await _downloadImages(inv.code, dataKey, snapshot);

    // 4) 登记成员（服务端小步更新，非整篇替换）。
    await _registerMember(inv.code, memberName);

    await _spaces.upsert(CloudSpace(
      petId: petId,
      code: inv.code,
      endpoint: 'cloudbase',
      bucket: '',
      role: 'edit',
      memberName: memberName,
      deviceId: _cb.sub ?? '',
      lastVersion: fam['version'] as int? ?? 1,
      lastSyncAt: DateTime.now(),
      createdAt: DateTime.now(),
    ));
    return petId;
  }

  Future<void> _registerMember(String code, String name) async {
    final fam = await _cb.pgGetByCode(familiesCol, code);
    if (fam == null) return;
    final members =
        (fam['members'] as List<dynamic>? ?? const []).toList();
    final uid = _cb.sub ?? '';
    final exists = members.whereType<Map<String, dynamic>>().any(
        (m) => m['uid'] == uid);
    if (!exists) {
      members.add({
        'name': name,
        'role': 'edit',
        'uid': uid,
        'addedAt': DateTime.now().toIso8601String(),
      });
      // version 必须 +1：sync() 以 version 变化判定是否拉取——
      // 不 bump 的话主人端永远感知不到新成员加入。
      final ver = (fam['version'] as int? ?? 0) + 1;
      await _cb.pgUpdateByCode(familiesCol, code, {
        'members': members,
        'version': ver,
        'updatedAt': DateTime.now().toIso8601String(),
        'updatedBy': name,
      });
    }
  }

  // ---------- 同步 ----------

  /// 一键同步（拉取 → 有本地修改且可写则推送）。
  Future<SyncOutcome> sync(CloudSpace space) async {
    var pulled = false;
    final fam = await _cb.pgGetByCode(familiesCol, space.code);
    if (fam == null) throw CbException('家庭已被解散');
    final remoteVersion = fam['version'] as int? ?? 0;

    if (remoteVersion > space.lastVersion) {
      await _pull(space, fam);
      pulled = true;
    }
    final latest = await _spaces.getByPet(space.petId) ?? space;
    if (latest.canWrite &&
        await hasLocalChanges(
            _db, latest.petId, latest.lastSyncAt ?? DateTime(2000))) {
      // 推送前拉齐：上面的 pull 只在 remoteVersion > lastVersion 时执行；
      // 若此刻云端已被他人更新（sync 入口读的 remoteVersion 与 push 之间有窗口），
      // 直接推会覆盖别人的提交。重新读一次，有新版本则先合并再推。
      var pushBase = remoteVersion;
      if (!pulled && remoteVersion > latest.lastVersion) {
        final fam2 = await _cb.pgGetByCode(familiesCol, space.code);
        final rv2 = fam2?['version'] as int? ?? remoteVersion;
        if (rv2 > remoteVersion) {
          await _pull(space, fam2!);
          pushBase = rv2;
          pulled = true;
        }
      }
      await _push(space, remoteVersion: pushBase);
      return SyncOutcome.pushed;
    }
    return pulled ? SyncOutcome.pulled : SyncOutcome.upToDate;
  }

  Future<void> _pull(CloudSpace space, Map<String, dynamic> famDoc) async {
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失，请重新加入家庭');
    final b64 = famDoc['dataEnc'] as String?;
    if (b64 == null || b64.isEmpty) throw CbException('云端数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, base64Decode(b64)));
    await applySnapshot(_db, snapshot);
    await _downloadImages(space.code, dataKey, snapshot);

    // 成员角色以云端为准。
    var role = space.role;
    final uid = _cb.sub ?? space.deviceId;
    for (final m
        in (famDoc['members'] as List<dynamic>? ?? const [])) {
      if (m is Map<String, dynamic> && m['uid'] == uid) {
        role = m['role'] as String? ?? role;
      }
    }
    await _spaces.upsert(space.copyWith(
      role: role,
      lastVersion: famDoc['version'] as int? ?? space.lastVersion,
      lastSyncAt: DateTime.now(),
    ));
  }

  Future<void> _push(CloudSpace space, {required int remoteVersion}) async {
    if (!space.canWrite) throw CbException('只读成员不能推送');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失，请重新加入家庭');
    final snapshot =
        await collectSnapshot(_db, space.petId);
    // 图片先到（幂等 upsert）。
    await _uploadImages(space.code, dataKey, snapshot);
    // 数据 + 版本推进最后。
    final b64 = base64Encode(
        await SpaceCrypto.encryptJson(dataKey, snapshot.toJson()));
    await _cb.pgUpdateByCode(familiesCol, space.code, {
      'dataEnc': b64,
      'imageCount': snapshot.imageNames.length,
      'version': remoteVersion + 1,
      'updatedAt': DateTime.now().toIso8601String(),
      'updatedBy': space.memberName,
    });
    await _spaces.updateSynced(space.petId, remoteVersion + 1);
  }

  // ---------- 成员管理（主人） ----------

  Future<void> updateMembers(
      CloudSpace space, List<SpaceMember> members) async {
    if (!space.canManage) throw CbException('只有主人可以管理成员');
    final fam = await _cb.pgGetByCode(familiesCol, space.code);
    if (fam == null) throw CbException('家庭已被解散');
    await _cb.pgUpdateByCode(familiesCol, space.code, {
      'members': [
        for (final m in members)
          {
            'name': m.name,
            'role': m.role,
            'uid': m.deviceId,
            'addedAt': m.addedAt?.toIso8601String(),
          }
      ],
      'version': (fam['version'] as int? ?? 0) + 1,
      'updatedAt': DateTime.now().toIso8601String(),
      'updatedBy': space.memberName,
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
    await _spaces.delete(space.petId);
    await deleteDataKey(space.code);
  }

  // ---------- 内部 ----------

  Future<void> _uploadImages(
      String code, SecretKey dataKey, SpaceSnapshot snapshot) async {
    final dir = await ImageStore.imageDir();
    for (final name in snapshot.imageNames) {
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

  Future<void> _downloadImages(
      String code, SecretKey dataKey, SpaceSnapshot snapshot) async {
    final dir = await ImageStore.imageDir();
    for (final name in snapshot.imageNames) {
      final target = File('${dir.path}/$name');
      if (await target.exists()) continue;
      final rows = await _cb.pgQuery('family_images',
          'code=eq.$code&name=eq.$name', limit: 1);
      if (rows.isEmpty) continue;
      final b64 = rows.first['bytes'] as String?;
      if (b64 == null) continue;
      try {
        await target.writeAsBytes(
            await SpaceCrypto.decryptBytes(dataKey, base64Decode(b64)));
      } catch (_) {}
    }
  }


  // ---------- 家庭配对码（短码直连：6 位数字，10 分钟，一次性） ----------

  static const pairCodesCol = 'family_pair_codes';

  /// 主人生成配对码：短码本身包裹 dataKey（E2E 不变），存云端待家人领取。
  /// 返回 6 位数字短码。
  Future<String> generatePairCode(CloudSpace space) async {
    if (!space.canManage) throw CbException('只有主人可以邀请家人');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失，请重新加入家庭');
    final rnd = Random.secure();
    final pair = List.generate(6, (_) => rnd.nextInt(10)).join();
    await _cb.pgInsert(pairCodesCol, {
      'id': const Uuid().v4(),
      'familyCode': space.code,
      'pairCode': pair,
      'wrappedKey': await SpaceCrypto.wrapKey(dataKey, pair),
      'expiresAt':
          DateTime.now().add(const Duration(minutes: 10)).toIso8601String(),
    });
    return pair;
  }

  /// 家人凭 6 位配对码加入：领取包裹密钥 → 解锁 → 拉快照 → 登记。
  Future<String> joinByPairCode({
    required String pairCode,
    required String memberName,
  }) async {
    if (_cb.sub == null || _cb.sub!.isEmpty) {
      throw CbException('请先登录');
    }
    final code = pairCode.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      throw CbException('配对码是 6 位数字');
    }
    // 1) 领取未用且未过期的码。
    final rows = await _cb.pgQuery(pairCodesCol, 'pair_code=eq.$code',
        limit: 5);
    Map<String, dynamic>? hit;
    for (final r in rows) {
      final usedAt = r['usedAt'];
      final exp = DateTime.tryParse('${r['expiresAt']}');
      final isUsed = usedAt != null && '$usedAt'.isNotEmpty;
      if (!isUsed && exp != null && exp.isAfter(DateTime.now())) {
        hit = r;
        break;
      }
    }
    if (hit == null) {
      throw CbException('配对码无效或已过期，请向主人索取新码');
    }
    final rowId = '${hit['id']}';

    // 2) 立即标记已用（一次性：并发抢占后到者失败）。按主键 id 精确更新。
    await _cb.pgUpdateWhere(pairCodesCol, 'id=eq.$rowId', {
      'usedAt': DateTime.now().toIso8601String(),
    });

    // 3) 解 dataKey。
    final SecretKey dataKey;
    try {
      dataKey = await SpaceCrypto.unwrapKey(
          hit['wrappedKey'] as Map<String, dynamic>, code);
    } on SpaceAuthException {
      throw CbException('配对码无效，请向主人索取新码');
    }
    final famCode = '${hit['familyCode']}';

    // 4) 拉快照落库。
    final fam = await _cb.pgGetByCode(familiesCol, famCode);
    if (fam == null) throw CbException('家庭不存在或已解散');
    final b64 = fam['dataEnc'] as String?;
    if (b64 == null || b64.isEmpty) throw CbException('家庭数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, base64Decode(b64)));
    final petId = await applySnapshot(_db, snapshot);
    await saveDataKey(famCode, dataKey);
    await _downloadImages(famCode, dataKey, snapshot);

    // 5) 登记成员。
    await _registerMember(famCode, memberName);

    await _spaces.upsert(CloudSpace(
      petId: petId,
      code: famCode,
      endpoint: 'cloudbase',
      bucket: '',
      role: 'edit',
      memberName: memberName,
      deviceId: _cb.sub ?? '',
      lastVersion: fam['version'] as int? ?? 1,
      lastSyncAt: DateTime.now(),
      createdAt: DateTime.now(),
    ));
    return petId;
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
