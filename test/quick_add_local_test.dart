import 'package:chongji/core/ai/ai_service.dart';
import 'package:chongji/core/ai/quick_add_local.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final n = DateTime(2026, 9, 23);
  final pets = ['Lucky', '豆豆'];

  test('疫苗+金额 → 健康疫苗草稿（今天）', () {
    final d = QuickAddLocalParser.parse('今天带Lucky打了狂犬疫苗花了200', pets, now: n)!;
    expect(d.kind, QuickAddKind.health);
    expect(d.healthType, HealthRecordType.vaccine);
    expect(d.petName, 'Lucky');
    expect(d.date, DateTime(2026, 9, 23));
    expect(d.notes, contains('200'));
  });

  test('昨天体重公斤 → 体重草稿（昨天+数值折算）', () {
    final d = QuickAddLocalParser.parse('昨天称了体重5.4公斤', pets, now: n)!;
    expect(d.kind, QuickAddKind.health);
    expect(d.healthType, HealthRecordType.weight);
    expect(d.value, 5.4);
    expect(d.date, DateTime(2026, 9, 22));
  });

  test('体内驱虫区分', () {
    final d = QuickAddLocalParser.parse('给豆豆做了体内驱虫', pets, now: n)!;
    expect(d.healthType, HealthRecordType.dewormIn);
    expect(d.petName, '豆豆');
  });

  test('体外驱虫默认', () {
    final d = QuickAddLocalParser.parse('3天前驱虫', pets, now: n)!;
    expect(d.healthType, HealthRecordType.dewormOut);
    expect(d.date, DateTime(2026, 9, 20));
  });

  test('就诊+医院名抽取', () {
    final d = QuickAddLocalParser.parse('带Lucky去安安宠物医院看病花了350元', pets, now: n)!;
    expect(d.healthType, HealthRecordType.vetVisit);
    expect(d.textValue, contains('安安'));
  });

  test('纯消费 → expense+分类猜测', () {
    final d = QuickAddLocalParser.parse('买了袋狗粮120块', pets, now: n)!;
    expect(d.kind, QuickAddKind.expense);
    expect(d.expenseCategory, ExpenseCategory.food);
    expect(d.amountYuan, 120);
  });

  test('游玩 → moment', () {
    final d = QuickAddLocalParser.parse('昨天带它去公园玩', pets, now: n)!;
    expect(d.kind, QuickAddKind.moment);
    expect(d.momentType, MomentType.outing);
  });

  test('认不出返回 null', () {
    expect(QuickAddLocalParser.parse('今天天气不错', pets, now: n), isNull);
  });
}
