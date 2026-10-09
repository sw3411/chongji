import 'package:flutter_test/flutter_test.dart';
import 'package:chongji/core/cloud/space_sync.dart';

void main() {
  group('家庭邀请码 buildInvite / parseInvite', () {
    test('往返一致', () {
      final invite = buildInvite(
        endpoint: 'tos-s3-cn-beijing.volces.com',
        bucket: 'chongji-sync',
        code: 'CJ-AB2C-DEF3-GH5J-K7LM',
        passphrase: 'family88',
      );
      expect(invite.startsWith('CJINV1-'), isTrue);
      final parsed = parseInvite(invite)!;
      expect(parsed.endpoint, 'tos-s3-cn-beijing.volces.com');
      expect(parsed.bucket, 'chongji-sync');
      expect(parsed.code, 'CJ-AB2C-DEF3-GH5J-K7LM');
      expect(parsed.passphrase, 'family88');
    });

    test('带前后噪音文本仍可解析（微信复制场景）', () {
      final invite = buildInvite(
          endpoint: 'e.example.com', bucket: 'b1', code: 'CJ-X', passphrase: 'p1');
      final noisy = '加入我们吧！\n$invite\n（复制这行也行）';
      expect(parseInvite(noisy)!.code, 'CJ-X');
    });

    test('裸暗号/垃圾文本返回 null（走手动路径）', () {
      expect(parseInvite('CJ-AB2C-DEF3'), isNull);
      expect(parseInvite('随便什么'), isNull);
      expect(parseInvite('CJINV1-###不合法###'), isNull);
    });
  });

  group('mergeMember 成员表合并', () {
    final owner = SpaceMember(
        name: '爸爸', role: 'manage', deviceId: 'd1', addedAt: DateTime(2026, 1, 1));

    test('新成员追加', () {
      final self = SpaceMember(name: '妈妈', role: 'edit', deviceId: 'd2');
      final merged = mergeMember([owner], self);
      expect(merged.length, 2);
      expect(merged.last.deviceId, 'd2');
      expect(merged.last.roleLabel, '成员');
    });

    test('已在表中且无变化 → 原表', () {
      final self = SpaceMember(name: '妈妈', role: 'edit', deviceId: 'd2');
      final list = [owner, self];
      expect(identical(mergeMember(list, self), list), isTrue);
    });

    test('改名/角色变化按 deviceId 更新', () {
      final old = SpaceMember(
          name: '妈妈', role: 'view', deviceId: 'd2', addedAt: DateTime(2026, 1, 2));
      final now = SpaceMember(name: '妈妈大人', role: 'edit', deviceId: 'd2');
      final merged = mergeMember([owner, old], now);
      expect(merged.length, 2);
      expect(merged[1].name, '妈妈大人');
      expect(merged[1].role, 'edit');
      expect(merged[1].addedAt, old.addedAt); // 加入时间保留首次
    });

    test('旧记录无 deviceId → 按 name 兜底匹配并补 deviceId', () {
      final legacy = SpaceMember(name: '妈妈', role: 'edit');
      final self = SpaceMember(
          name: '妈妈', role: 'edit', deviceId: 'd9', addedAt: DateTime(2026, 2, 2));
      final merged = mergeMember([owner, legacy], self);
      expect(merged.length, 2);
      expect(merged[1].deviceId, 'd9');
    });
  });

  group('SpaceManifest 家庭字段序列化', () {
    test('ownerId/凭证 roundtrip；空字段不落 JSON', () {
      final m = SpaceManifest(
        code: 'CJ-A',
        petId: 'p1',
        petName: '九月',
        version: 3,
        updatedAt: DateTime(2026, 8, 31),
        updatedBy: '爸爸',
        ownerId: 'dev-1',
        accessKey: 'AKTL123',
        secretKey: 'SK456',
        members: [
          SpaceMember(name: '爸爸', role: 'manage', deviceId: 'dev-1'),
        ],
      );
      final back = SpaceManifest.fromJson(m.toJson());
      expect(back.ownerId, 'dev-1');
      expect(back.accessKey, 'AKTL123');
      expect(back.secretKey, 'SK456');
      expect(back.hasCredentials, isTrue);
      expect(back.members.first.deviceId, 'dev-1');

      final legacy = SpaceManifest(
        code: 'CJ-B',
        petId: 'p2',
        petName: '奶茶',
        version: 1,
        updatedAt: DateTime(2026, 8, 31),
        updatedBy: 'x',
        members: const [],
      ).toJson();
      expect(legacy.containsKey('ownerId'), isFalse);
      expect(legacy.containsKey('ak'), isFalse);
      expect(SpaceManifest.fromJson(legacy).hasCredentials, isFalse);
    });
  });
}
