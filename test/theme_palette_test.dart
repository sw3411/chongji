import 'package:chongji/app/collar.dart';
import 'package:chongji/app/providers.dart';
import 'package:chongji/app/theme.dart';
import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/pet.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Pet _pet(String id, int day) => Pet(
      id: id,
      name: id,
      species: PetSpecies.cat,
      createdAt: DateTime(2026, 1, day),
      updatedAt: DateTime(2026, 1, day),
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('每种项圈色与各级文字在深浅色下都读得清（≥ 4.5:1）', () {
    for (final c in CollarColor.values) {
      expect(_contrast(AppTheme.onFill, c.fill), greaterThanOrEqualTo(4.5),
          reason: '${c.label} 色块上的字');
      for (final b in Brightness.values) {
        final p = ChongjiPalette.of(c, b);
        for (final bg in [p.canvas, p.surface, p.surfaceAlt]) {
          for (final (name, fg) in [
            ('项圈色', p.accentText),
            ('正文', p.textPrimary),
            ('次要', p.textSecondary),
            ('辅助', p.textTertiary),
            ('红', p.danger),
          ]) {
            expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5),
                reason: '${c.label} ${b.name} $name');
          }
        }
        for (final bg in [p.canvas, p.surface]) {
          expect(_contrast(p.accentIcon, bg), greaterThanOrEqualTo(3),
              reason: '${c.label} ${b.name} 图标');
        }
        expect(_contrast(p.onDue, p.due), greaterThanOrEqualTo(4.5));
      }
    }
  });

  test('没选过颜色时按加入顺序分配，选过的以选择为准', () {
    final a = _pet('a', 1), b = _pet('b', 2);
    // 与列表顺序无关，只看加入时间。
    expect(collarFor(a, [b, a], const {}), CollarColor.values[0]);
    expect(collarFor(b, [b, a], const {}), CollarColor.values[1]);
    expect(
      collarFor(b, [a, b], const {'b': CollarColor.plum}),
      CollarColor.plum,
    );
    expect(collarFor(null, [a], const {}), CollarColor.values[0]);
  });

  test('选过的颜色重启后还在', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    ProviderContainer start() {
      final c = ProviderContainer(
        overrides: [dbProvider.overrideWithValue(db)],
      );
      addTearDown(c.dispose);
      return c;
    }

    final first = start();
    final notifier = first.read(collarChoicesProvider.notifier);
    await notifier.choose('a', CollarColor.berry);
    await notifier.choose('b', CollarColor.lake);

    final second = start();
    second.read(collarChoicesProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(second.read(collarChoicesProvider), {
      'a': CollarColor.berry,
      'b': CollarColor.lake,
    });
  });
}
