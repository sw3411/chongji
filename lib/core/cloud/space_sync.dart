import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators, ComparableExpr;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import '../utils/image_dir.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/cloud_space_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/models/cloud_space.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import 'space_crypto.dart';
import 'tos_client.dart';

/// 一键同步结果：无变化 / 仅拉取 / 已推送。
enum SyncOutcome { upToDate, pulled, pushed }

/// 空间成员（角色由客户端遵循 + manifest 审计兜底）。
/// 家庭模型：deviceId 是成员身份主键（本机稳定标识），name 仅展示。
class SpaceMember {
  SpaceMember({
    required this.name,
    required this.role,
    this.deviceId = '',
    this.addedAt,
  });

  final String name;

  /// manage=主人 / edit=成员 / view=只读
  final String role;
  final String deviceId;
  final DateTime? addedAt;

  factory SpaceMember.fromJson(Map<String, dynamic> json) => SpaceMember(
        name: json['name'] as String,
        role: json['role'] as String? ?? 'view',
        deviceId: json['deviceId'] as String? ?? '',
        addedAt: json['addedAt'] == null
            ? null
            : DateTime.parse(json['addedAt'] as String),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'role': role,
        if (deviceId.isNotEmpty) 'deviceId': deviceId,
        'addedAt': addedAt?.toIso8601String(),
      };

  String get roleLabel => switch (role) {
        'manage' => '主人',
        'edit' => '成员',
        _ => '只读',
      };
}

/// 成员表合并（deviceId 优先匹配、无 deviceId 旧记录按 name 兜底）：
/// 加入者把自己登记进去；已在表内且无变化则原样返回。
List<SpaceMember> mergeMember(
  List<SpaceMember> members,
  SpaceMember self,
) {
  final i = members.indexWhere((m) =>
      (m.deviceId.isNotEmpty && m.deviceId == self.deviceId) ||
      (m.deviceId.isEmpty && m.name == self.name));
  if (i < 0) return [...members, self];
  final old = members[i];
  if (old.role == self.role &&
      old.name == self.name &&
      old.deviceId == self.deviceId) {
    return members;
  }
  return [
    for (var k = 0; k < members.length; k++)
      k == i
          ? SpaceMember(
              name: self.name,
              role: self.role,
              deviceId:
                  self.deviceId.isNotEmpty ? self.deviceId : old.deviceId,
              addedAt: old.addedAt ?? self.addedAt,
            )
          : members[k],
  ];
}

/// 空间元数据（manifest.enc，用 dataKey 加密）。
class SpaceManifest {
  SpaceManifest({
    required this.code,
    required this.petId,
    required this.petName,
    required this.version,
    required this.updatedAt,
    required this.updatedBy,
    required this.members,
    this.ownerId = '',
    this.accessKey = '',
    this.secretKey = '',
  });

  final String code;
  final String petId;
  final String petName;
  final int version;
  final DateTime updatedAt;
  final String updatedBy;
  final List<SpaceMember> members;

  /// 主人的 deviceId；空 = 旧空间（尚未升级家庭模型）。
  final String ownerId;

  /// 主人预置的写入凭证（家庭内加密共享，成员凭码加入后自动获得写权限）。
  final String accessKey;
  final String secretKey;

  bool get hasCredentials => accessKey.isNotEmpty && secretKey.isNotEmpty;

  factory SpaceManifest.fromJson(Map<String, dynamic> json) => SpaceManifest(
        code: json['code'] as String,
        petId: json['petId'] as String,
        petName: json['petName'] as String? ?? '',
        version: json['version'] as int? ?? 0,
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        updatedBy: json['updatedBy'] as String? ?? '',
        members: (json['members'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SpaceMember.fromJson)
            .toList(),
        ownerId: json['ownerId'] as String? ?? '',
        accessKey: json['ak'] as String? ?? '',
        secretKey: json['sk'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'code': code,
        'petId': petId,
        'petName': petName,
        'version': version,
        'updatedAt': updatedAt.toIso8601String(),
        'updatedBy': updatedBy,
        'members': members.map((m) => m.toJson()).toList(),
        if (ownerId.isNotEmpty) 'ownerId': ownerId,
        if (accessKey.isNotEmpty) 'ak': accessKey,
        if (secretKey.isNotEmpty) 'sk': secretKey,
      };

  SpaceManifest copyWith({
    int? version,
    DateTime? updatedAt,
    String? updatedBy,
    List<SpaceMember>? members,
    String? ownerId,
    String? accessKey,
    String? secretKey,
  }) => SpaceManifest(
        code: code,
        petId: petId,
        petName: petName,
        version: version ?? this.version,
        updatedAt: updatedAt ?? this.updatedAt,
        updatedBy: updatedBy ?? this.updatedBy,
        members: members ?? this.members,
        ownerId: ownerId ?? this.ownerId,
        accessKey: accessKey ?? this.accessKey,
        secretKey: secretKey ?? this.secretKey,
      );
}

/// 空间数据快照（data.enc，用 dataKey 加密，复用领域模型序列化）。
/// 图片路径统一归一为文件名，落到各设备本地图片目录。
class SpaceSnapshot {
  SpaceSnapshot({
    required this.pet,
    required this.records,
    required this.moments,
    required this.expenses,
    required this.imageNames,
    this.dailyCare = const {},
  });

  final Map<String, dynamic> pet;
  final List<Map<String, dynamic>> records;
  final List<Map<String, dynamic>> moments;

  /// 仅该宠物的消费（「全体」消费不参与共享）。
  final List<Map<String, dynamic>> expenses;
  final List<String> imageNames;

  /// 该宠物近期的每日照护打卡（key 为 `YYYY-MM-DD`，value 为 DailyCareDay JSON）。
  final Map<String, Map<String, dynamic>> dailyCare;

  factory SpaceSnapshot.fromJson(Map<String, dynamic> json) {
    final rawCare = json['dailyCare'];
    final care = <String, Map<String, dynamic>>{};
    if (rawCare is Map) {
      for (final e in rawCare.entries) {
        if (e.value is Map) {
          care['${e.key}'] = Map<String, dynamic>.from(e.value as Map);
        }
      }
    }
    return SpaceSnapshot(
      pet: json['pet'] as Map<String, dynamic>? ?? {},
      records: (json['records'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(),
      moments: (json['moments'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(),
      expenses: (json['expenses'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(),
      imageNames: (json['images'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      dailyCare: care,
    );
  }

  Map<String, dynamic> toJson() => {
        'pet': pet,
        'records': records,
        'moments': moments,
        'expenses': expenses,
        'images': imageNames,
        if (dailyCare.isNotEmpty) 'dailyCare': dailyCare,
      };
}

/// 云空间对象布局：
/// - keyring.json  明文（只含被密码/恢复码包裹后的 dataKey，本身是密文安全）
/// - manifest.enc  空间元数据（dataKey 加密）
/// - data.enc      宠物数据快照（dataKey 加密）
/// - img/{name}.enc 图片（dataKey 加密，uuid 文件名幂等）
class SpaceSync {
  SpaceSync(this._db, this._spaces);

  final AppDatabase _db;
  final CloudSpaceRepository _spaces;

  static const _secure = FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));

  static String _keyName(String code) => 'chongji.space.$code.dataKey';

  // ---------- dataKey 管理（本机钥匙串） ----------

  static Future<void> saveDataKey(String code, SecretKey key) async =>
      _secure.write(
          key: _keyName(code), value: await SpaceCrypto.encodeKey(key));

  static Future<SecretKey?> loadDataKey(String code) async {
    final v = await _secure.read(key: _keyName(code));
    if (v == null || v.isEmpty) return null;
    return SpaceCrypto.decodeKey(v);
  }

  static Future<void> deleteDataKey(String code) =>
      _secure.delete(key: _keyName(code));

  TosClient _clientOf(CloudSpace s) => TosClient(
        endpoint: s.endpoint,
        bucket: s.bucket,
        accessKey: s.accessKey,
        secretKey: s.secretKey,
      );

  static String keyringObjectKey(String code) => 'spaces/$code/keyring.json';
  static String manifestObjectKey(String code) => 'spaces/$code/manifest.enc';
  static String dataObjectKey(String code) => 'spaces/$code/data.enc';
  static String imageObjectKey(String code, String name) =>
      'spaces/$code/img/$name.enc';

  // ---------- 创建 ----------

  /// 创建空间（管理角色）。返回恢复码（仅此一次展示，务必保存）。
  Future<String> createSpace(
    CloudSpace space,
    String passphrase,
    Pet pet,
  ) async {
    if (await _spaces.getByPet(space.petId) != null) {
      throw TosException('这只宠物已开启云空间');
    }
    if (!space.hasCredentials) {
      throw TosException('创建空间需要填写 TOS 写入密钥（AK/SK）');
    }
    final code = SpaceCrypto.generateCode();
    final dataKey = await SpaceCrypto.randomDataKey();
    final recovery = SpaceCrypto.generateRecoveryCode();
    final manifest = SpaceManifest(
      code: code,
      petId: pet.id,
      petName: pet.name,
      version: 1,
      updatedAt: DateTime.now(),
      updatedBy: space.memberName,
      ownerId: space.deviceId,
      accessKey: space.accessKey,
      secretKey: space.secretKey,
      members: [
        SpaceMember(
          name: space.memberName,
          role: 'manage',
          deviceId: space.deviceId,
          addedAt: DateTime.now(),
        ),
      ],
    );
    final client = _clientOf(space);
    await _uploadKeyring(client, code, dataKey, passphrase, recovery);
    await _pushSnapshot(client, code, dataKey, manifest,
        await _collect(space.petId));
    await saveDataKey(code, dataKey);
    await _spaces.upsert(CloudSpace(
      petId: space.petId,
      code: code,
      endpoint: space.endpoint,
      bucket: space.bucket,
      role: 'manage',
      memberName: space.memberName,
      deviceId: space.deviceId,
      accessKey: space.accessKey,
      secretKey: space.secretKey,
      lastVersion: manifest.version,
      lastSyncAt: DateTime.now(),
      createdAt: DateTime.now(),
    ));
    return recovery;
  }

  // ---------- 加入 ----------

  /// 加入空间：暗号+密码 → 解出 dataKey → 拉取快照落到本机。
  Future<String> joinSpace({
    required String endpoint,
    required String bucket,
    required String code,
    required String passphrase,
    required String memberName,
    required String role,
    String deviceId = '',
    String accessKey = '',
    String secretKey = '',
  }) async {
    final client = TosClient(
        endpoint: endpoint,
        bucket: bucket,
        accessKey: accessKey,
        secretKey: secretKey);
    final dataKey = await unlockKeyring(client, code, passphrase);
    final manifest =
        await fetchManifest(client, code, dataKey);
    final snapBytes = await client.publicGet(dataObjectKey(code));
    if (snapBytes == null) throw TosException('空间数据不存在');
    final snapshot = SpaceSnapshot.fromJson(
        await SpaceCrypto.decryptJson(dataKey, snapBytes));
    final petId = await applySnapshot(_db, snapshot);
    await saveDataKey(code, dataKey);
    await _downloadImages(client, code, dataKey, snapshot);
    await _spaces.upsert(CloudSpace(
      petId: petId,
      code: code,
      endpoint: endpoint,
      bucket: bucket,
      role: role,
      memberName: memberName,
      deviceId: deviceId,
      accessKey: accessKey,
      secretKey: secretKey,
      lastVersion: manifest.version,
      lastSyncAt: DateTime.now(),
      createdAt: DateTime.now(),
    ));
    return petId;
  }

  /// 凭邀请码加入家庭：邀请串自带 endpoint/bucket/暗号/密码，
  /// 解锁后从 manifest 取主人预置的写入凭证——家人无需填任何服务器信息。
  /// 加入即自动登记成员表（推送 manifest）。
  Future<String> joinFamily({
    required String invite,
    required String memberName,
    required String deviceId,
  }) async {
    final inv = parseInvite(invite);
    if (inv == null) throw TosException('邀请码不正确，请完整复制后再试');
    final anon = TosClient(
        endpoint: inv.endpoint, bucket: inv.bucket, accessKey: '', secretKey: '');
    final SecretKey dataKey;
    try {
      dataKey = await unlockKeyring(anon, inv.code, inv.passphrase);
    } on SpaceAuthException {
      throw TosException('家庭密码不正确：请复制主人「邀请家人」面板里最新的邀请码');
    }
    final manifest = await fetchManifest(anon, inv.code, dataKey);
    if (manifest.petId.isEmpty) throw TosException('家庭数据不完整');
    final ak = manifest.accessKey;
    final sk = manifest.secretKey;
    if (ak.isEmpty || sk.isEmpty) {
      throw TosException('该家庭由旧版云空间创建，请主人打开「家庭与同步」升级后再邀请');
    }
    final petId = await joinSpace(
      endpoint: inv.endpoint,
      bucket: inv.bucket,
      code: inv.code,
      passphrase: inv.passphrase,
      memberName: memberName,
      role: 'edit',
      deviceId: deviceId,
      accessKey: ak,
      secretKey: sk,
    );
    // 自登记进成员表（幂等：已在表中则不重复推）。
    try {
      final space = await _spaces.getByPet(petId);
      if (space != null) {
        final client = _clientOf(space);
        final m = await fetchManifest(client, space.code, dataKey);
        final merged = mergeMember(m.members,
            SpaceMember(name: memberName, role: 'edit', deviceId: deviceId, addedAt: DateTime.now()));
        if (!identical(merged, m.members)) {
          final next = m.copyWith(
            version: m.version + 1,
            updatedAt: DateTime.now(),
            updatedBy: memberName,
            members: merged,
          );
          await client.put(manifestObjectKey(space.code),
              await SpaceCrypto.encryptJson(dataKey, next.toJson()));
          await _spaces.updateSynced(petId, next.version);
        }
      }
    } catch (_) {} // 登记失败不阻塞加入，后续同步会再尝试
    return petId;
  }

  /// 旧空间升级为家庭：主人把 ownerId/写入凭证补进 manifest（懒升级）。
  Future<void> upgradeToFamily(CloudSpace space) async {
    if (!space.canManage) throw TosException('只有主人可以升级');
    if (!space.hasCredentials) throw TosException('本机缺少写入密钥');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机空间密钥丢失');
    final client = _clientOf(space);
    final m = await fetchManifest(client, space.code, dataKey);
    final self = SpaceMember(
        name: space.memberName, role: 'manage', deviceId: space.deviceId);
    final next = m.copyWith(
      version: m.version + 1,
      updatedAt: DateTime.now(),
      updatedBy: space.memberName,
      ownerId: space.deviceId,
      accessKey: space.accessKey,
      secretKey: space.secretKey,
      members: mergeMember(m.members, self),
    );
    await client.put(manifestObjectKey(space.code),
        await SpaceCrypto.encryptJson(dataKey, next.toJson()));
    await _spaces.updateSynced(space.petId, next.version);
  }

  // ---------- keyring / manifest ----------

  static Future<void> _uploadKeyring(TosClient client, String code,
      SecretKey dataKey, String passphrase, String recovery) async {
    final body = jsonEncode({
      'pass': await SpaceCrypto.wrapKey(dataKey, passphrase),
      'recovery': await SpaceCrypto.wrapKey(dataKey, recovery),
    });
    await client.put(
        keyringObjectKey(code), Uint8List.fromList(utf8.encode(body)));
  }

  /// 用密码（或恢复码）从明文 keyring 解出 dataKey。
  static Future<SecretKey> unlockKeyring(
      TosClient client, String code, String passphrase) async {
    final bytes = await client.publicGet(keyringObjectKey(code));
    if (bytes == null) throw TosException('空间不存在（暗号有误或已被删除）');
    Map<String, dynamic> keyring;
    try {
      keyring = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      throw TosException('空间数据格式不正确');
    }
    // 先按密码试，再按恢复码试。
    try {
      return await SpaceCrypto.unwrapKey(
          keyring['pass'] as Map<String, dynamic>, passphrase);
    } on SpaceAuthException {
      return await SpaceCrypto.unwrapKey(
          keyring['recovery'] as Map<String, dynamic>, passphrase);
    }
  }

  /// 拉取并解密 manifest。
  static Future<SpaceManifest> fetchManifest(
      TosClient client, String code, SecretKey dataKey) async {
    final bytes = await client.publicGet(manifestObjectKey(code));
    if (bytes == null) throw TosException('空间不存在或已被删除');
    return SpaceManifest.fromJson(
        await SpaceCrypto.decryptJson(dataKey, bytes));
  }

  // ---------- 同步 ----------

  /// 拉取并合并（所有角色）。
  Future<void> pull(CloudSpace space, {bool downloadImages = true}) async {
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机空间密钥丢失，请重新加入空间');
    final client = _clientOf(space);
    final manifest = await fetchManifest(client, space.code, dataKey);
    if (manifest.version <= space.lastVersion) return; // 已是最新
    final snapBytes = await client.publicGet(dataObjectKey(space.code));
    if (snapBytes == null) throw TosException('空间数据不存在');
    final snapshot =
        SpaceSnapshot.fromJson(await SpaceCrypto.decryptJson(dataKey, snapBytes));
    await applySnapshot(_db, snapshot);
    if (downloadImages) {
      await _downloadImages(client, space.code, dataKey, snapshot);
    }
    // 成员角色以 manifest 为准。
    var role = space.role;
    for (final m in manifest.members) {
      if (m.name == space.memberName) role = m.role;
    }
    await _spaces.upsert(space.copyWith(role: role));
    await _spaces.updateSynced(space.petId, manifest.version);
  }

  /// 推送（edit/manage）：先拉合并，再全量上传新版本。
  Future<void> push(CloudSpace space) async {
    if (!space.canWrite) throw TosException('查看权限不能推送');
    if (!space.hasCredentials) throw TosException('未配置写入密钥（AK/SK）');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机空间密钥丢失，请重新加入空间');
    final client = _clientOf(space);
    final manifest = await fetchManifest(client, space.code, dataKey);
    if (manifest.version > space.lastVersion) {
      await pull(space);
    }
    final newManifest = manifest.copyWith(
      version: manifest.version + 1,
      updatedAt: DateTime.now(),
      updatedBy: space.memberName,
    );
    await _pushSnapshot(client, space.code, dataKey, newManifest,
        await _collect(space.petId));
    await _spaces.updateSynced(space.petId, newManifest.version);
  }

  /// 一键同步：先拉取；仅当本地有修改且可写时才推送。
  /// 「有修改即同步，无修改不同步」的核心入口。
  Future<SyncOutcome> sync(CloudSpace space) async {
    var pulled = false;
    // 必须在拉取之前判断：拉取会推进 lastSyncAt，之后再比就看不到离线修改了。
    final dirty = await hasLocalChanges(
        _db, space.petId, space.lastSyncAt ?? DateTime(2000));
    final dataKeyBefore = await loadDataKey(space.code);
    if (dataKeyBefore != null) {
      final client = _clientOf(space);
      final manifest =
          await fetchManifest(client, space.code, dataKeyBefore);
      if (manifest.version > space.lastVersion) {
        await pull(space);
        pulled = true;
      }
    }
    // 拉取后重新读绑定（pull 可能更新了角色/版本）。
    final latest = await _spaces.getByPet(space.petId) ?? space;
    if (latest.canWrite &&
        latest.hasCredentials && dirty) {
      await push(latest);
      return SyncOutcome.pushed;
    }
    return pulled ? SyncOutcome.pulled : SyncOutcome.upToDate;
  }

  /// 管理员改密码：重新包裹 dataKey（数据不用重加密）。返回新恢复码。
  Future<String> changePassphrase(
      CloudSpace space, String newPassphrase) async {
    if (!space.canManage) throw TosException('只有管理员可以改密码');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机空间密钥丢失');
    final client = _clientOf(space);
    final manifest = await fetchManifest(client, space.code, dataKey);
    final recovery = SpaceCrypto.generateRecoveryCode();
    await _uploadKeyring(client, space.code, dataKey, newPassphrase, recovery);
    final newManifest = manifest.copyWith(
      version: manifest.version + 1,
      updatedAt: DateTime.now(),
      updatedBy: space.memberName,
    );
    await client.put(
      manifestObjectKey(space.code),
      await SpaceCrypto.encryptJson(dataKey, newManifest.toJson()),
    );
    await _spaces.updateSynced(space.petId, newManifest.version);
    return recovery;
  }

  /// 管理员编辑成员。
  Future<void> updateMembers(
      CloudSpace space, List<SpaceMember> members) async {
    if (!space.canManage) throw TosException('只有管理员可以管理成员');
    final dataKey = await loadDataKey(space.code);
    if (dataKey == null) throw SpaceAuthException('本机空间密钥丢失');
    final client = _clientOf(space);
    final manifest = await fetchManifest(client, space.code, dataKey);
    final newManifest = manifest.copyWith(
      version: manifest.version + 1,
      updatedAt: DateTime.now(),
      updatedBy: space.memberName,
      members: members,
    );
    await client.put(
      manifestObjectKey(space.code),
      await SpaceCrypto.encryptJson(dataKey, newManifest.toJson()),
    );
    await _spaces.updateSynced(space.petId, newManifest.version);
  }

  /// 退出空间（解绑本机 + 删除本机密钥；云端数据不受影响）。
  Future<void> leaveSpace(CloudSpace space) async {
    await _spaces.delete(space.petId);
    await deleteDataKey(space.code);
  }

  // ---------- 内部 ----------

  /// 兼容旧调用名的私有别名（data.enc 的对象 key）。
  Future<void> _pushSnapshot(
    TosClient client,
    String code,
    SecretKey dataKey,
    SpaceManifest manifest,
    SpaceSnapshot snapshot,
  ) async {
    final dir = await resolveAppImageDir();
    for (final name in snapshot.imageNames) {
      final local = File(p.join(dir.path, name));
      if (!await local.exists()) continue;
      final key = imageObjectKey(code, name);
      if (await client.exists(key)) continue;
      await client.put(
          key, await SpaceCrypto.encryptBytes(dataKey, await local.readAsBytes()));
    }
    // 顺序：数据先到，manifest 版本最后推进（读端以 manifest.version 为准）。
    await client.put(dataObjectKey(code),
        await SpaceCrypto.encryptJson(dataKey, snapshot.toJson()));
    await client.put(manifestObjectKey(code),
        await SpaceCrypto.encryptJson(dataKey, manifest.toJson()));
  }

  Future<SpaceSnapshot> _collect(String petId) async =>
      collectSnapshot(_db, petId);

  Future<void> _downloadImages(
      TosClient client, String code, SecretKey dataKey, SpaceSnapshot snapshot) async {
    final dir = await resolveAppImageDir();
    for (final name in snapshot.imageNames) {
      final target = File(p.join(dir.path, name));
      if (await target.exists()) continue;
      final bytes = await client.publicGet(imageObjectKey(code, name));
      if (bytes == null) continue;
      try {
        await target
            .writeAsBytes(await SpaceCrypto.decryptBytes(dataKey, bytes));
      } catch (_) {}
    }
  }
}

// ---------- 纯函数部分（可单测） ----------

/// 本地是否有该宠物的修改（updatedAt 晚于水位线 [since]，含墓碑与档案本身）。
/// 「全体」消费不属于任何空间，不参与判断。
Future<bool> hasLocalChanges(
    AppDatabase db, String petId, DateTime since) async {
  final petRow = await (db.select(db.pets)..where((t) => t.id.equals(petId)))
      .get();
  if (petRow.isEmpty) return false;
  if (petRow.first.updatedAt.isAfter(since)) return true;

  // 首页会定时调用，只查有没有，不把整表读进内存。
  final record = await (db.select(db.healthRecords)
        ..where((t) =>
            t.petId.equals(petId) & t.updatedAt.isBiggerThanValue(since))
        ..limit(1))
      .get();
  if (record.isNotEmpty) return true;
  final moment = await (db.select(db.moments)
        ..where((t) =>
            t.petId.equals(petId) & t.updatedAt.isBiggerThanValue(since))
        ..limit(1))
      .get();
  if (moment.isNotEmpty) return true;
  final expense = await (db.select(db.expenses)
        ..where((t) =>
            t.petId.equals(petId) & t.updatedAt.isBiggerThanValue(since))
        ..limit(1))
      .get();
  if (expense.isNotEmpty) return true;

  final careJson = await SettingsRepository(db).getJson('dailyCareLogs');
  if (careJson != null) {
    final prefix = '$petId|';
    for (final e in careJson.entries) {
      if (!e.key.startsWith(prefix) || e.value is! Map) continue;
      final tStr = (e.value as Map)['updatedAt'];
      final t = tStr is String ? DateTime.tryParse(tStr) : null;
      if (t != null && t.isAfter(since)) return true;
    }
  }
  return false;
}

/// 同步水位线：取「开始收集数据的时刻」再退 1 秒。
/// 数据库时间只精确到秒，且同步期间用户可能还在改；宁可多推一次，不能漏推。
DateTime syncWatermark(DateTime startedAt) =>
    startedAt.subtract(const Duration(seconds: 1));

/// 合并完 [snapshot] 后，本机是否还有它没有的内容（需要推送）。
///
/// 直接比内容而不是只看时间戳：旧版本曾把离线修改误标成「已同步」，
/// 这些滞留的记录靠时间水位线永远发现不了。
Future<bool> localAheadOf(AppDatabase db, SpaceSnapshot snapshot) async {
  final petId = '${snapshot.pet['id']}';
  final pet = await (db.select(db.pets)..where((t) => t.id.equals(petId)))
      .getSingleOrNull();
  if (pet == null) return false;
  DateTime? at(Map<String, dynamic> j) =>
      DateTime.tryParse('${j['updatedAt']}');
  final petAt = at(snapshot.pet);
  if (petAt == null || pet.updatedAt.isAfter(petAt)) return true;

  bool ahead(Iterable<(String, DateTime, bool)> local,
      List<Map<String, dynamic>> remote) {
    final remoteAt = {for (final j in remote) '${j['id']}': at(j)};
    for (final (id, updatedAt, ignorable) in local) {
      final r = remoteAt[id];
      if (r == null) {
        // 云端没有的墓碑/仅自己可见的时刻不值得为它推一次。
        if (!ignorable) return true;
      } else if (updatedAt.isAfter(r)) {
        return true;
      }
    }
    return false;
  }

  final records = await (db.select(db.healthRecords)
        ..where((t) => t.petId.equals(petId)))
      .get();
  if (ahead(records.map((r) => (r.id, r.updatedAt, r.deletedAt != null)),
      snapshot.records)) {
    return true;
  }
  final moments = await (db.select(db.moments)
        ..where((t) => t.petId.equals(petId)))
      .get();
  if (ahead(
      moments.map((r) => (
            r.id,
            r.updatedAt,
            r.deletedAt != null || r.visibility == 'private'
          )),
      snapshot.moments)) {
    return true;
  }
  final expenses = await (db.select(db.expenses)
        ..where((t) => t.petId.equals(petId)))
      .get();
  return ahead(expenses.map((r) => (r.id, r.updatedAt, r.deletedAt != null)),
      snapshot.expenses);
}

/// 「仅自己」的时刻不给家人看：快照里只放一个空墓碑，
/// 这样从「家庭」改成「仅自己」后，家人手机上的旧副本也会消失。
Map<String, dynamic> _momentForFamily(Moment m) => m.visibility != 'private'
    ? m.toJson()
    : Moment(
        id: m.id,
        petId: m.petId,
        type: m.type,
        date: m.date,
        title: '',
        createdAt: m.createdAt,
        updatedAt: m.updatedAt,
        deletedAt: m.deletedAt ?? m.updatedAt,
      ).toJson();

/// 收集某宠物的快照（含墓碑；图片路径归一为文件名）。
SpaceSnapshot collectSnapshotRaw(
  Map<String, dynamic> petJson,
  List<Map<String, dynamic>> recordJsons,
  List<Map<String, dynamic>> momentJsons,
  List<Map<String, dynamic>> expenseJsons, {
  Map<String, Map<String, dynamic>> dailyCare = const {},
}) {
  final images = <String>[];
  String norm(String path) {
    final name = p.basename(path);
    if (!images.contains(name)) images.add(name);
    return name;
  }

  List<Map<String, dynamic>> normList(List<Map<String, dynamic>> list) {
    final out = <Map<String, dynamic>>[];
    for (final j in list) {
      final m = Map<String, dynamic>.from(j);
      m['imagePaths'] = [
        for (final x in (m['imagePaths'] as List<dynamic>? ?? const []))
          norm(x.toString()),
      ];
      out.add(m);
    }
    return out;
  }

  final pet = Map<String, dynamic>.from(petJson);
  if (pet['avatarPath'] != null &&
      (pet['avatarPath'] as String).isNotEmpty) {
    pet['avatarPath'] = norm(pet['avatarPath'] as String);
  }
  return SpaceSnapshot(
    pet: pet,
    records: normList(recordJsons),
    moments: normList(momentJsons),
    expenses: normList(expenseJsons),
    imageNames: images,
    dailyCare: dailyCare,
  );
}

/// 数据库版收集。
Future<SpaceSnapshot> collectSnapshot(AppDatabase db, String petId) async {
  final petRow =
      await (db.select(db.pets)..where((t) => t.id.equals(petId))).getSingle();
  final records = await (db.select(db.healthRecords)
        ..where((t) => t.petId.equals(petId)))
      .get();
  final moments = await (db.select(db.moments)
        ..where((t) => t.petId.equals(petId)))
      .get();
  final expenses = await (db.select(db.expenses)
        ..where((t) => t.petId.equals(petId)))
      .get();

  final careOut = <String, Map<String, dynamic>>{};
  final careJson = await SettingsRepository(db).getJson('dailyCareLogs');
  if (careJson != null) {
    final cutoffDate = DateTime.now().subtract(const Duration(days: 14));
    final cutoffKey =
        '${cutoffDate.year}-${cutoffDate.month.toString().padLeft(2, '0')}-${cutoffDate.day.toString().padLeft(2, '0')}';
    final prefix = '$petId|';
    for (final e in careJson.entries) {
      if (!e.key.startsWith(prefix) || e.value is! Map) continue;
      final dateStr = e.key.substring(prefix.length);
      if (dateStr.compareTo(cutoffKey) >= 0) {
        careOut[dateStr] = Map<String, dynamic>.from(e.value as Map);
      }
    }
  }

  return collectSnapshotRaw(
    AppDatabase.toPet(petRow).toJson(),
    [for (final r in records) AppDatabase.toHealthRecord(r).toJson()],
    [for (final r in moments) _momentForFamily(AppDatabase.toMoment(r))],
    [for (final r in expenses) AppDatabase.toExpense(r).toJson()],
    dailyCare: careOut,
  );
}

/// 把快照应用到数据库（LWW：updatedAt 新者胜；墓碑=删除同步）。
/// 返回宠物 id。
Future<String> applySnapshot(AppDatabase db, SpaceSnapshot snapshot) async {
  final dir = await resolveAppImageDir();
  return applySnapshotIn(db, snapshot, dir.path);
}

/// 不依赖 path_provider 的版本（单测用，传入本机图片目录）。
Future<String> applySnapshotIn(
        AppDatabase db, SpaceSnapshot snapshot, String imagesDirPath) =>
    // 事务：中途失败不留半份数据，也避免逐条写入触发界面反复刷新。
    db.transaction(() => _applySnapshotIn(db, snapshot, imagesDirPath));

Future<String> _applySnapshotIn(
    AppDatabase db, SpaceSnapshot snapshot, String imagesDirPath) async {
  String localPath(String name) => p.join(imagesDirPath, name);

  List<String> mapPaths(dynamic v) => [
        for (final x in (v as List<dynamic>? ?? const []))
          localPath(p.basename(x.toString())),
      ];

  // 宠物（LWW）。
  final petJson = Map<String, dynamic>.from(snapshot.pet);
  final avatar = petJson['avatarPath'] as String?;
  if (avatar != null && avatar.isNotEmpty) {
    petJson['avatarPath'] = localPath(avatar);
  }
  final remotePet = Pet.fromJson(petJson);
  final localPetRow = await (db.select(db.pets)
        ..where((t) => t.id.equals(remotePet.id)))
      .get();
  if (localPetRow.isEmpty ||
      remotePet.updatedAt.isAfter(AppDatabase.toPet(localPetRow.first).updatedAt)) {
    await db
        .into(db.pets).insertOnConflictUpdate(AppDatabase.toPetsCompanion(remotePet));
  }

  for (final j in snapshot.records) {
    final m = Map<String, dynamic>.from(j);
    m['imagePaths'] = mapPaths(m['imagePaths']);
    final remote = HealthRecord.fromJson(m);
    final local = await (db.select(db.healthRecords)
          ..where((t) => t.id.equals(remote.id)))
        .get();
    if (local.isEmpty ||
        remote.updatedAt
            .isAfter(AppDatabase.toHealthRecord(local.first).updatedAt)) {
      await db.into(db.healthRecords).insertOnConflictUpdate(
          AppDatabase.toHealthRecordsCompanion(remote));
    }
  }

  // 注意：快照里「没有」某条记录不代表它被删了。删除一律以墓碑
  // （deletedAt）同步；缺席只可能是本机还没推送，绝不能据此删本地数据。
  for (final j in snapshot.moments) {
    final m = Map<String, dynamic>.from(j);
    m['imagePaths'] = mapPaths(m['imagePaths']);
    final remote = Moment.fromJson(m);
    final local = await (db.select(db.moments)
          ..where((t) => t.id.equals(remote.id)))
        .get();
    // 本机「仅自己」的时刻在云端只有空墓碑，不能被它反过来删掉。
    if (local.isNotEmpty &&
        local.first.visibility == 'private' &&
        local.first.deletedAt == null) {
      continue;
    }
    if (local.isEmpty ||
        remote.updatedAt.isAfter(AppDatabase.toMoment(local.first).updatedAt)) {
      await db
          .into(db.moments).insertOnConflictUpdate(AppDatabase.toMomentsCompanion(remote));
    }
  }
  for (final j in snapshot.expenses) {
    final m = Map<String, dynamic>.from(j);
    m['imagePaths'] = mapPaths(m['imagePaths']);
    final remote = Expense.fromJson(m);
    final local = await (db.select(db.expenses)
          ..where((t) => t.id.equals(remote.id)))
        .get();
    if (local.isEmpty ||
        remote.updatedAt
            .isAfter(AppDatabase.toExpense(local.first).updatedAt)) {
      await db.into(db.expenses)
          .insertOnConflictUpdate(AppDatabase.toExpensesCompanion(remote));
    }
  }

  // 每日照护打卡（喂食 / 饮水 + 成员留痕）LWW 合并。
  if (snapshot.dailyCare.isNotEmpty) {
    final settingsRepo = SettingsRepository(db);
    final localAll = Map<String, dynamic>.from(
      await settingsRepo.getJson('dailyCareLogs') ?? const {},
    );
    var changed = false;
    for (final e in snapshot.dailyCare.entries) {
      final fullKey = '${remotePet.id}|${e.key}';
      final remoteDay = e.value;
      final remoteAt = remoteDay['updatedAt'] is String
          ? DateTime.tryParse(remoteDay['updatedAt'] as String)
          : null;
      final existing = localAll[fullKey];
      DateTime? localAt;
      if (existing is Map && existing['updatedAt'] is String) {
        localAt = DateTime.tryParse(existing['updatedAt'] as String);
      }
      if (existing == null ||
          localAt == null ||
          (remoteAt != null && remoteAt.isAfter(localAt))) {
        localAll[fullKey] = remoteDay;
        changed = true;
      }
    }
    if (changed) {
      await settingsRepo.setJson('dailyCareLogs', localAll);
    }
  }
  return remotePet.id;
}

// ---------- 家庭邀请码（纯函数，可单测） ----------

/// 邀请码 = "CJINV1-" + base64url(json{e,b,c,p})：
/// e=endpoint b=bucket c=家庭暗号 p=家庭密码。家人粘贴即可加入，
/// 无需再手填任何服务器信息。
String buildInvite({
  required String endpoint,
  required String bucket,
  required String code,
  required String passphrase,
}) {
  final raw = jsonEncode({'e': endpoint, 'b': bucket, 'c': code, 'p': passphrase});
  final b64 = base64Url.encode(utf8.encode(raw)).replaceAll('=', '');
  return 'CJINV1-$b64';
}

/// 解析邀请码；不是家庭邀请串则返回 null（可能是裸暗号，走手动路径）。
({String endpoint, String bucket, String code, String passphrase})?
    parseInvite(String text) {
  final t = text.trim();
  final i = t.indexOf('CJINV1-');
  if (i < 0) return null;
  var b64 = t.substring(i + 'CJINV1-'.length).split(RegExp(r'[^A-Za-z0-9_-]')).first;
  b64 += '=' * ((4 - b64.length % 4) % 4);
  try {
    final m = jsonDecode(utf8.decode(base64Url.decode(b64)))
        as Map<String, dynamic>;
    final e = m['e'] as String? ?? '';
    final b = m['b'] as String? ?? '';
    final c = m['c'] as String? ?? '';
    final p = m['p'] as String? ?? '';
    if (e.isEmpty || b.isEmpty || c.isEmpty || p.isEmpty) return null;
    return (endpoint: e, bucket: b, code: c, passphrase: p);
  } catch (_) {
    return null;
  }
}
