import 'package:chongji/app/theme.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/moment.dart';
import 'package:chongji/features/timeline/memory_flashback.dart';
import 'package:chongji/shared/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('MetricTile / TypeChip 浅色渲染', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: Column(
            children: [
              MetricTile(label: '当前体重', value: '5.2', subValue: 'kg'),
              TypeChip('疫苗', icon: null),
            ],
          ),
        ),
      ),
    );
    expect(find.text('当前体重'), findsOneWidget);
    expect(find.text('5.2'), findsOneWidget);
    expect(find.text('疫苗'), findsOneWidget);
  });

  testWidgets('深色模式渲染与亮暗金字语义色区分', (tester) async {
    expect(ChongjiPalette.light.goldText, isNot(ChongjiPalette.dark.goldText));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: MetricTile(label: '体型 BCS', value: '5/9', subValue: '理想'),
        ),
      ),
    );
    expect(find.text('5/9'), findsOneWidget);
    expect(find.text('理想'), findsOneWidget);
  });

  testWidgets('EmptyView 带按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: EmptyView(
            icon: Icons.pets,
            title: '还没有宠物档案',
            subtitle: '添加第一只宠物',
          ),
        ),
      ),
    );
    expect(find.text('还没有宠物档案'), findsOneWidget);
  });

  testWidgets('新增共享组件在浅色与深色下完整渲染', (tester) async {
    var segValue = 'week';
    Widget buildHarness(ThemeData theme) => MaterialApp(
          theme: theme,
          home: StatefulBuilder(
            builder: (context, setState) => PageScaffold(
              title: '详情',
              showBack: true,
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const AppSectionHeader(title: '健康概览', badge: '2'),
                  const StatusBanner(
                    message: '提示信息',
                    tone: StatusBannerTone.gold,
                  ),
                  const SizedBox(height: 8),
                  AppSegmentedControl<String>(
                    expand: true,
                    value: segValue,
                    items: const [
                      (value: 'week', label: '近7天', icon: null),
                      (value: 'month', label: '近30天', icon: null),
                    ],
                    onChanged: (v) => setState(() => segValue = v),
                  ),
                  const SizedBox(height: 8),
                  const GroupedCard(
                    children: [
                      ListTile(title: Text('条目一')),
                      ListTile(title: Text('条目二')),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const DataTableCard(
                    title: '表格测试',
                    headers: ['日期', '体重'],
                    rows: [
                      ['8/1', '5.2kg'],
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildHarness(AppTheme.light()));
    expect(find.text('详情'), findsOneWidget);
    expect(find.text('健康概览'), findsOneWidget);
    expect(find.text('提示信息'), findsOneWidget);
    expect(find.text('条目一'), findsOneWidget);
    expect(find.text('表格测试'), findsOneWidget);
    expect(find.text('5.2kg'), findsOneWidget);

    await tester.tap(find.text('近30天'));
    await tester.pump();
    expect(segValue, 'month');

    await tester.pumpWidget(buildHarness(AppTheme.dark()));
    expect(find.text('健康概览'), findsOneWidget);
  });

  test('findMemoryFlashbacks 筛选往年今日带图动态并按图数降序排序', () {
    final now = DateTime(2026, 8, 25);
    Moment mk(
      String id,
      DateTime date,
      List<String> imgs, {
      DateTime? deletedAt,
    }) =>
        Moment(
          id: id,
          petId: 'p1',
          type: MomentType.custom,
          date: date,
          title: '时刻$id',
          imagePaths: imgs,
          createdAt: date,
          updatedAt: date,
          deletedAt: deletedAt,
        );

    final hits = findMemoryFlashbacks([
      mk('1', DateTime(2025, 8, 25), ['a.jpg']),
      mk('2', DateTime(2024, 8, 25), ['b.jpg', 'c.jpg']),
      mk('same-year', DateTime(2026, 8, 25), ['d.jpg']),
      mk('no-photo', DateTime(2023, 8, 25), const []),
      mk('deleted', DateTime(2023, 8, 25), ['e.jpg'], deletedAt: now),
      mk('other-day', DateTime(2024, 8, 24), ['f.jpg']),
    ], now: now);

    expect(hits.map((m) => m.id).toList(), ['2', '1']);
  });

  test('双轨分类语义色在深浅模式下自动切换高可读明度', () {
    final lightOther =
        expenseCategoryColor(ExpenseCategory.other, ChongjiPalette.light);
    final darkOther =
        expenseCategoryColor(ExpenseCategory.other, ChongjiPalette.dark);
    expect(lightOther, isNot(darkOther));
    expect(
      darkOther.computeLuminance(),
      greaterThan(ChongjiPalette.dark.surface.computeLuminance() + 0.15),
    );
    expect(
      recordTypeColor(HealthRecordType.vaccine, ChongjiPalette.dark),
      ChongjiPalette.dark.catSage,
    );
    expect(
      momentTypeColor(MomentType.outing, ChongjiPalette.dark),
      ChongjiPalette.dark.catSage,
    );
  });
}
