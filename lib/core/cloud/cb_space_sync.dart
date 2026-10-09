import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../../app/image_store.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/cloud_space_repository.dart';
import '../../domain/models/cloud_space.dart';
import 'cb_client.dart';
import 'space_crypto.dart';
import 'space_sync.dart';

/// CloudBase 云端家庭同步引擎（复用 E2E 加密模型，无任何 AK/SK）。
///
/// 云端布局（与 TOS 版同构，但鉴权=登录用户、校验=服务端）：
/// - 集合 `families`：每宠物一篇（明文元数据：code/petId/petName/
///   version/updatedAt/updatedBy/members）——服务端可校验邀请码有效性
/// - 集合 `family_keyrings`：{code, wrapped}（明文 keyring，内含密文 dataKey）
/// - 存储对象 `spaces/{code}/data.enc`：宠物快照（dataKey 加密）
/// - 存储对象 `spaces/{code}/img/{name}.enc`：图片（dataKey 加密）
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

    // 1) keyring（密文 dataKey 双包裹：密码 + 恢复码）。
    final keyringBody = {
      'pass': await SpaceCrypto.wrapKey(dataKey, passphrase),
      'recovery': await SpaceCrypto.wrapKey(dataKey, recovery),
    };
    await _cb.addDoc(keyringsCol, {
      'code': code,
      'wrapped': keyringBody,
      'ownerId': _cb.sub,
      'createdAt': DateTime.now().toIso8601String(),
    });

    // 2) 元数据（服务端可校验的存在性证明）。
    await _cb.addDoc(familiesCol, {
      'code': code,
      'petId': space.petId,
      'petName': (pet as dynamic).name as String? ?? '',
      'version': 1,
      'updatedAt': DateTime.now().toIso8601String(),
      'updatedBy': space.memberName,
      'ownerId': _cb.sub,
      'members': [
        {
          'name': space.memberName,
          'role': 'manage',
          'uid': _cb.sub,
          'addedAt': DateTime.now().toIso8601String(),
        }
      ],
    });

    // 3) 快照 + 图片（E2E 密文）。
    final snapshot = await collectSnapshot(_db, space.petId);
    await _pushSnapshot(code, dataKey, 1, space.memberName, snapshot);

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
    final fams = await _cb.query(familiesCol, {'code': inv.code}, limit: 1);
    if (fams.isEmpty) throw CbException('家庭不存在或邀请码已失效');
    final rings =
        await _cb.query(keyringsCol, {'code': inv.code}, limit: 1);
    if (rings.isEmpty) throw CbException('家庭密钥数据缺失');

    // 2) 解 dataKey（先密码后恢复码）。
    final wrapped = rings.first['wrapped'] as Map<String, dynamic>;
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

    // 3) 拉快照落库。
    final snapBytes =
        await _cb.downloadBytes('spaces/${inv.code}/data.enc');
    if (snapBytes == null) throw CbException('家庭数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, snapBytes));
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
      lastVersion: fams.first['version'] as int? ?? 1,
      lastSyncAt: DateTime.now(),
      createdAt: DateTime.now(),
    ));
    return petId;
  }

  Future<void> _registerMember(String code, String name) async {
    final fams = await _cb.query(familiesCol, {'code': code}, limit: 1);
    if (fams.isEmpty) return;
    final docId = (fams.first['_id'] as dynamic).toString();
    final members =
        (fams.first['members'] as List<dynamic>? ?? const []).toList();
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
      await _cb.setDoc(familiesCol, docId, {
        'members': members,
        'updatedAt': DateTime.now().toIso8601String(),
        'updatedBy': name,
      });
    }
  }

  // ---------- 同步 ----------

  /// 一键同步（拉取 → 有本地修改且可写则推送）。
  Future<SyncOutcome> sync(CloudSpace space) async {
    var pulled = false;
    final fams = await _cb.query(familiesCol, {'code': space.code}, limit: 1);
    if (fams.isEmpty) throw CbException('家庭已被解散');
    final remoteVersion = fams.first['version'] as int? ?? 0;

    if (remoteVersion > space.lastVersion) {
      await _pull(space, fams.first);
      pulled = true;
    }
    final latest = await _spaces.getByPet(space.petId) ?? space;
    if (latest.canWrite &&
        await hasLocalChanges(
            _db, latest.petId, latest.lastSyncAt ?? DateTime(2000))) {
      await _push(space, remoteVersion: remoteVersion);
      return SyncOutcome.pushed;
    }
    return pulled ? SyncOutcome.pulled : SyncOutcome.upToDate;
  }

  Future<void> _pull(CloudSpace space, Map<String, dynamic> famDoc) async {
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机密钥丢失，请重新加入家庭');
    final snapBytes =
        await _cb.downloadBytes('spaces/${space.code}/data.enc');
    if (snapBytes == null) throw CbException('云端数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, snapBytes));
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
    final fams = await _cb.query(familiesCol, {'code': space.code}, limit: 1);
    if (fams.isEmpty) throw CbException('家庭已被解散');
    await _pushSnapshot(space.code, dataKey, remoteVersion + 1,
        space.memberName, snapshot,
        docId: (fams.first['_id'] as dynamic).toString());
    await _spaces.updateSynced(space.petId, remoteVersion + 1);
  }

  // ---------- 成员管理（主人） ----------

  Future<void> updateMembers(
      CloudSpace space, List<SpaceMember> members) async {
    if (!space.canManage) throw CbException('只有主人可以管理成员');
    final fams = await _cb.query(familiesCol, {'code': space.code}, limit: 1);
    if (fams.isEmpty) throw CbException('家庭已被解散');
    final docId = (fams.first['_id'] as dynamic).toString();
    await _cb.setDoc(familiesCol, docId, {
      'members': [
        for (final m in members)
          {
            'name': m.name,
            'role': m.role,
            'uid': m.deviceId,
            'addedAt': m.addedAt?.toIso8601String(),
          }
      ],
      'version': (fams.first['version'] as int? ?? 0) + 1,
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
    final rings =
        await _cb.query(keyringsCol, {'code': space.code}, limit: 1);
    if (rings.isEmpty) throw CbException('密钥数据缺失');
    await _cb.replaceDoc(keyringsCol,
        (rings.first['_id'] as dynamic).toString(), {
      'code': space.code,
      'wrapped': {
        'pass': await SpaceCrypto.wrapKey(dataKey, newPass),
        'recovery': await SpaceCrypto.wrapKey(dataKey, recovery),
      },
      'ownerId': rings.first['ownerId'] ?? '',
    });
    return recovery;
  }

  /// 解散/退出。
  Future<void> leaveSpace(CloudSpace space) async {
    await _spaces.delete(space.petId);
    await deleteDataKey(space.code);
  }

  // ---------- 内部 ----------

  Future<void> _pushSnapshot(
    String code,
    SecretKey dataKey,
    int version,
    String updatedBy,
    SpaceSnapshot snapshot, {
    String? docId,
  }) async {
    // 1) 先传图片（幂等：云端存在即跳过由 ETag 语义近似——重传成本可接受）。
    final dir = await ImageStore.imageDir();
    for (final name in snapshot.imageNames) {
      final local = File('${dir.path}/$name');
      if (!await local.exists()) continue;
      final obj = imageObjectId(code, name);
      if (await _cb.downloadUrl(obj) != null) continue;
      await _cb.uploadBytes(
          obj, await SpaceCrypto.encryptBytes(dataKey, await local.readAsBytes()));
    }
    // 2) 快照密文。
    await _cb.uploadBytes(
        'spaces/$code/data.enc',
        await SpaceCrypto.encryptJson(dataKey, snapshot.toJson()));
    // 3) 版本推进（最后）。
    if (docId != null) {
      await _cb.setDoc(familiesCol, docId, {
        'version': version,
        'updatedAt': DateTime.now().toIso8601String(),
        'updatedBy': updatedBy,
      });
    }
  }

  Future<void> _downloadImages(
      String code, SecretKey dataKey, SpaceSnapshot snapshot) async {
    final dir = await ImageStore.imageDir();
    for (final name in snapshot.imageNames) {
      final target = File('${dir.path}/$name');
      if (await target.exists()) continue;
      final bytes = await _cb.downloadBytes(imageObjectId(code, name));
      if (bytes == null) continue;
      try {
        await target
            .writeAsBytes(await SpaceCrypto.decryptBytes(dataKey, bytes));
      } catch (_) {}
    }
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
