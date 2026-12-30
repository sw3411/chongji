import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/health_record.dart';
import 'package:chongji/features/health/due_section.dart';
import 'package:chongji/features/health/weight_curve.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_calculator_test.dart' show rec, pet;

void main() {
  final now = DateTime(2026, 12, 30, 15);
  HealthRecord w(DateTime d, double v) =>
      rec(HealthRecordType.weight, d, value: v);

  test('体重变化用日常说法，时间跨度取整', () {
    final a = w(DateTime(2026, 10, 1), 4.9);
    expect(weightChangeText(a, w(DateTime(2026, 12, 30), 5.2)), '3 个月重了 0.3 公斤');
    expect(weightChangeText(a, w(DateTime(2026, 10, 15), 4.65)), '14 天轻了 0.25 公斤');
    expect(weightChangeText(a, w(DateTime(2028, 10, 1), 4.9)), '2 年没有变化');
  });

  test('数值至少一位小数，不丢第二位', () {
    expect(weightText(5), '5.0');
    expect(weightText(5.25), '5.25');
    expect(weightText(5.2), '5.2');
  });

  test('该做的事：疫苗再远也列出，过期最久的在最前', () {
    final list = buildHealthDues(
      pet(),
      [
        rec(HealthRecordType.vaccine, DateTime(2026, 4, 5), cycleDays: 365),
        rec(HealthRecordType.dewormIn, DateTime(2026, 6, 1), cycleDays: 90),
        rec(HealthRecordType.dewormOut, DateTime(2026, 12, 20)),
      ],
      now: now,
    );
    expect(list.map((d) => d.item.kind), ['dewormIn', 'dewormOut', 'vaccine']);
    expect(list.first.item.daysLeft, lessThan(-100));
    expect(list.first.detail, '原定 8月30日，每三个月一次');
    expect(list[1].detail, '1月19日，每月一次');
    expect(list.last.item.daysLeft, 96);
  });

  test('该做的事：没有记录时为空；称重临近才出现', () {
    expect(buildHealthDues(pet(), const [], now: now), isEmpty);
    expect(buildHealthDues(pet(), [w(DateTime(2026, 12, 30), 5)], now: now), isEmpty);
    expect(
      buildHealthDues(pet(), [w(DateTime(2026, 12, 22), 5)], now: now).single.detail,
      '原定 12月29日，每周一次',
    );
  });
}
