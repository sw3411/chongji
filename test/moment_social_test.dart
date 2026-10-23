import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/data/repositories/moment_repository.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/moment.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 时刻 ↔ 社交层联动：可见范围/socialPostId 的落库、旧数据兼容与撤回语义。
void main() {
  late AppDatabase db;
  late MomentRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = MomentRepository(db);
  });
  tearDown(() async => db.close());

  Moment draft({String visibility = 'family', String? socialPostId}) => Moment(
    id: '',
    petId: 'pet-1',
    type: MomentType.outing,
    date: DateTime(2026, 5, 1),
    title: '去海边',
    imagePaths: const ['/tmp/a.jpg'],
    visibility: visibility,
    socialPostId: socialPostId,
    createdAt: DateTime(2026, 5, 1),
    updatedAt: DateTime(2026, 5, 1),
  );

  Moment existing({
    String visibility = 'friends',
    String? socialPostId = 'pm-1',
  }) => Moment(
    id: 'm-1',
    petId: 'pet-1',
    type: MomentType.outing,
    date: DateTime(2026, 5, 1),
    title: '旧时刻',
    visibility: visibility,
    socialPostId: socialPostId,
    createdAt: DateTime(2026, 5, 1),
    updatedAt: DateTime(2026, 5, 1),
  );

  test('新建时刻（id 为空）经 repo 落库后 visibility/socialPostId 仍在', () async {
    // 回归：repo 的新建分支曾重新构造 Moment 丢掉这两个字段，
    // 导致表单选「朋友/全网」落库变成家庭可见、且无法撤回云端动态。
    await repo.upsert(draft(visibility: 'friends', socialPostId: 'pm-1'));

    final all = await repo.getAll();
    expect(all, hasLength(1));
    expect(all.first.id, isNotEmpty, reason: 'id 仍由仓库生成');
    expect(all.first.visibility, 'friends');
    expect(all.first.socialPostId, 'pm-1');

    // 直接读列值：确保真的落进 DB，而不只是内存对象带上了。
    final row = await db.select(db.moments).getSingle();
    expect(row.visibility, 'friends');
    expect(row.socialPostId, 'pm-1');
  });

  test('家庭/仅自己新建时刻：默认 family 且无社交动态 id', () async {
    await repo.upsert(draft(visibility: 'private'));
    final m = (await repo.getAll()).single;
    expect(m.visibility, 'private');
    expect(m.socialPostId, isNull);
    expect(m.isOnSocial, isFalse);
  });

  test('编辑改可见范围 + 撤回动态（socialPostId 置空）能落库', () async {
    await repo.upsert(existing(visibility: 'public', socialPostId: 'pm-9'));
    final created = (await repo.getAll()).single;
    expect(created.visibility, 'public');

    await repo.upsert(
      created.copyWith(visibility: 'family').withSocialPostId(null),
    );
    final updated = (await repo.getAll()).single;
    expect(updated.visibility, 'family');
    expect(updated.socialPostId, isNull, reason: '改回家庭可见必须清掉云端动态关联');
    expect(updated.createdAt, created.createdAt, reason: '编辑不应改创建时间');
  });

  test('旧备份 JSON 缺 visibility/socialPostId：fromJson 兜底 family/null', () {
    final legacy = {
      'id': 'm-legacy',
      'petId': 'pet-1',
      'type': 'outing',
      'date': DateTime(2026, 5, 1).toIso8601String(),
      'title': '旧时刻',
      'notes': null,
      'location': null,
      'imagePaths': <String>[],
      'createdAt': DateTime(2026, 5, 1).toIso8601String(),
      'updatedAt': DateTime(2026, 5, 1).toIso8601String(),
      'deletedAt': null,
    };
    final m = Moment.fromJson(legacy);
    expect(m.visibility, 'family', reason: '旧数据必须能读，兜底家庭可见');
    expect(m.socialPostId, isNull);
  });

  test('toJson 往返保留可见范围与社交动态 id', () {
    final m = draft(visibility: 'friends', socialPostId: 'pm-42');
    final json = m.toJson();
    final back = Moment.fromJson(json);
    expect(back.visibility, 'friends');
    expect(back.socialPostId, 'pm-42');
  });

  test('copyWith 透传新字段；withSocialPostId 可显式清空', () {
    final m = existing(visibility: 'friends', socialPostId: 'pm-1');
    final renamed = m.copyWith(title: '改标题');
    expect(renamed.visibility, 'friends');
    expect(renamed.socialPostId, 'pm-1', reason: 'copyWith 不透传会丢关联');
    expect(m.copyWith(visibility: 'public').visibility, 'public');
    expect(m.withSocialPostId(null).socialPostId, isNull);
    expect(m.withSocialPostId('pm-2').socialPostId, 'pm-2');
    expect(m.withSocialPostId('pm-2').visibility, 'friends');
  });
}
