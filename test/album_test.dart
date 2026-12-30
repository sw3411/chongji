import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/moment.dart';
import 'package:chongji/features/timeline/timeline_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Moment m(String id, DateTime d, {bool photo = true}) => Moment(
        id: id,
        petId: 'p1',
        type: MomentType.custom,
        date: d,
        title: id,
        imagePaths: photo ? ['/x.jpg'] : const [],
        createdAt: d,
        updatedAt: d,
      );

  test('同名月份按年分开，没有照片的单独成行', () {
    final months = groupAlbum([
      m('a', DateTime(2026, 12, 9)),
      m('b', DateTime(2026, 12, 8), photo: false),
      m('c', DateTime(2025, 12, 1)),
    ]);
    expect(months.map((x) => (x.year, x.month)), [(2026, 12), (2025, 12)]);
    expect(months.first.notes.single.id, 'b');
  });

  test('首张独占一行，其余两两一行，落单的独占；一张不漏', () {
    for (var n = 0; n <= 6; n++) {
      final month = groupAlbum([
        m('t', DateTime(2026, 5, 1), photo: false),
        for (var i = 0; i < n; i++) m('$i', DateTime(2026, 5, 1)),
      ]).single;
      final rows = month.rows;
      expect(rows.expand((r) => r).map((x) => x.id), [
        for (var i = 0; i < n; i++) '$i',
      ]);
      expect(rows.map((r) => r.length), [
        if (n > 0) 1,
        for (var left = n - 1; left > 0; left -= 2) left > 1 ? 2 : 1,
      ]);
    }
  });
}
