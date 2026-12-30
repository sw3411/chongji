import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chongji/app/app_shell.dart';
import 'package:chongji/app/providers.dart';
import 'package:chongji/app/router.dart';
import 'package:chongji/app/theme.dart';
import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/expense.dart';
import 'package:chongji/domain/models/health_record.dart';
import 'package:chongji/domain/models/meal_plan.dart';
import 'package:chongji/domain/models/medication.dart';
import 'package:chongji/domain/models/moment.dart';
import 'package:chongji/domain/models/pet.dart';
import 'package:chongji/features/health/weight_chart.dart';
import 'package:chongji/features/home/home_hero.dart';
import 'package:chongji/features/settings/backup_page.dart';
import 'package:chongji/features/settings/cloud_account_page.dart';
import 'package:chongji/features/settings/settings_page.dart';
import 'package:chongji/features/timeline/moment_detail_page.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// 全页面冒烟：真实内存库 + 真实路由，逐页渲染并断言「无异常、无布局溢出」。
///
/// 可选截图：`UI_SHOTS=/tmp/out flutter test test/page_smoke_test.dart`
/// 会把每一页写成 PNG（`UI_SHOTS_IMG` 指向一个放了 a~d.jpg 的目录可带上照片，
/// `UI_SHOTS_FONT` 指向中文字体以显示真实文字）。
final _shots = Platform.environment['UI_SHOTS'];
final _imgDir = Platform.environment['UI_SHOTS_IMG'];
final _font = Platform.environment['UI_SHOTS_FONT'];

const _pages = <String, String>{
  'home': '/home',
  'health': '/health',
  'diet': '/diet',
  'timeline': '/timeline',
  'expenses': '/expenses',
  'calendar': '/calendar',
  'settings': '/settings',
  'settings_ai': '/settings/ai',
  'settings_backup': '/settings/backup',
  'settings_family': '/settings/cloud',
  'settings_account': '/settings/account',
  'settings_about': '/settings/about',
  'pet_detail': '/pet/p1',
  'pet_form': '/pet/new',
  'pet_edit': '/pet/p1/edit',
  'health_form': '/health/record/new',
  'moment_form': '/moment/new',
  'moment_detail': '/moment/m0/detail',
  'expense_form': '/expense/new',
  'expense_yearbook': '/expenses/yearbook',
  'diet_prefs': '/diet/preferences',
  'ai_chat': '/ai/chat',
  'ai_quick': '/ai/quick-add',
  'ai_weekly': '/ai/weekly',
};

Future<void> _loadFonts() async {
  final cjk = _font;
  if (cjk != null) {
    // 主题默认字体族是 Roboto；未指定字体族的样式落到测试字体 FlutterTest。
    for (final family in ['Roboto', 'FlutterTest']) {
      final l = FontLoader(family);
      for (final f in cjk.split(':')) {
        l.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
      }
      await l.load();
    }
  }
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<dynamic, dynamic>>()) {
    final l = FontLoader(entry['family'] as String);
    for (final f in (entry['fonts'] as List).cast<Map<dynamic, dynamic>>()) {
      l.addFont(rootBundle.load(f['asset'] as String));
    }
    await l.load();
  }
}

Future<ProviderContainer> _seed({bool withPet = true}) async {
  final db = AppDatabase(NativeDatabase.memory());
  final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(db)]);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime ago(int d) => today.subtract(Duration(days: d));
  String? img(String n) => _imgDir == null ? null : '$_imgDir/$n.jpg';
  await c.read(settingsRepoProvider).setBool('onboarded', withPet);
  if (!withPet) return c;

  Pet pet(String id, String name, PetSpecies s, String breed, String? av) =>
      Pet(
        id: id,
        name: name,
        species: s,
        breed: breed,
        birthday: DateTime(now.year - 2, 9, 12),
        adoptionDate: DateTime(now.year - 2, 12, 1),
        targetWeight: 5,
        gender: PetGender.male,
        neutered: true,
        avatarPath: av,
        createdAt: ago(700),
        updatedAt: ago(1),
      );
  await c
      .read(petRepoProvider)
      .upsert(pet('p1', '九月', PetSpecies.cat, '橘猫', img('a')));
  await c
      .read(petRepoProvider)
      .upsert(pet('p2', '豆豆', PetSpecies.dog, '柯基', img('c')));

  var n = 0;
  Future<void> rec(
    HealthRecordType t,
    int d, {
    double? v,
    String? text,
    int? cycle,
    String? notes,
  }) => c
      .read(healthRepoProvider)
      .upsert(
        HealthRecord(
          id: 'h${n++}',
          petId: 'p1',
          type: t,
          date: ago(d),
          value: v,
          textValue: text,
          cycleDays: cycle,
          notes: notes,
          createdAt: ago(d),
          updatedAt: ago(d),
        ),
      );
  const w = [4.3, 4.5, 4.6, 4.8, 4.9, 5.0, 5.1, 5.2];
  for (var i = 0; i < w.length; i++) {
    await rec(HealthRecordType.weight, (w.length - 1 - i) * 18 + 2, v: w[i]);
  }
  await rec(HealthRecordType.bcs, 20, v: 6);
  await rec(HealthRecordType.vaccine, 350, text: '猫三联', cycle: 365);
  await rec(HealthRecordType.dewormIn, 92, text: '拜宠清', cycle: 90);
  await rec(HealthRecordType.dewormOut, 12, text: '大宠爱', cycle: 30);
  await rec(
    HealthRecordType.vetVisit,
    40,
    text: '瑞鹏宠物医院',
    notes: '软便两天，开了益生菌，复查正常',
  );

  const titles = ['窗台晒太阳', '第一次去公园', '洗香香', '两岁生日快乐', '新玩具到货', '一周年'];
  for (var i = 0; i < titles.length; i++) {
    final paths = [
      if (img('abcd'[i % 4]) case final a?) a,
      if (i.isEven)
        if (img('abcd'[(i + 1) % 4]) case final b?) b,
    ];
    await c
        .read(momentRepoProvider)
        .upsert(
          Moment(
            id: 'm$i',
            petId: 'p1',
            type: MomentType.values[(i + 5) % 6],
            date: ago(i * 13 + 1),
            title: titles[i],
            notes: '阳光正好，趴在窗边看了一下午的鸟，尾巴晃个不停。',
            location: i.isEven ? '上海·徐汇' : null,
            imagePaths: paths,
            createdAt: ago(i * 13 + 1),
            updatedAt: ago(i * 13 + 1),
          ),
        );
  }
  const ex = [
    (ExpenseCategory.food, '渴望鸡肉粮 5.4kg', 45900),
    (ExpenseCategory.medical, '肠胃门诊', 32000),
    (ExpenseCategory.treats, '冻干鹌鹑', 6900),
    (ExpenseCategory.supplies, '豆腐猫砂 4 包', 9960),
    (ExpenseCategory.toys, '逗猫棒', 2580),
    (ExpenseCategory.grooming, '洗护套餐', 16800),
  ];
  for (var i = 0; i < ex.length * 3; i++) {
    final e = ex[i % ex.length];
    await c
        .read(expenseRepoProvider)
        .upsert(
          Expense(
            id: 'e$i',
            petId: 'p1',
            category: e.$1,
            title: e.$2,
            amount: e.$3,
            date: ago(i * 6),
            createdAt: ago(i * 6),
            updatedAt: ago(i * 6),
          ),
        );
  }
  await c.read(monthlyBudgetProvider.notifier).setBudget(150000);
  await c
      .read(medicationRepoProvider)
      .upsert(
        MedicationPlan(
          id: 'med1',
          petId: 'p1',
          name: '益生菌',
          dose: '1 袋',
          startAt: ago(3),
          endAt: today.add(const Duration(days: 5)),
          createdAt: ago(3),
          updatedAt: ago(3),
        ),
      );
  await c
      .read(dietRepoProvider)
      .savePlan(
        MealPlan(
          id: 'plan1',
          petId: 'p1',
          date: today,
          source: PlanSource.ai,
          totalKcal: 248,
          waterMl: 260,
          advice: '体重略高于目标，晚餐减少 5g 干粮，用鸡胸肉替代。',
          meals: [
            PlanMeal(
              time: '08:00',
              name: '早餐·干粮',
              grams: 30,
              kcal: 118,
              items: ['渴望鸡肉粮 30g'],
            ),
            PlanMeal(
              time: '19:00',
              name: '晚餐·鲜食',
              grams: 85,
              kcal: 130,
              items: ['水煮鸡胸 60g', '南瓜泥 20g'],
              ingredients: ['鸡胸肉 60g', '南瓜 20g'],
              steps: ['鸡胸冷水下锅煮熟', '撕成细丝拌入南瓜泥'],
            ),
          ],
          createdAt: now,
        ),
      );
  return c;
}

Future<void> _settle(WidgetTester tester, [int rounds = 12]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 90));
  }
}

final _rootKey = GlobalKey();

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = _shots;
  if (dir == null) return;
  await tester.runAsync(() async {
    final b =
        _rootKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await b.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<ProviderContainer> _pumpApp(
  WidgetTester tester, {
  required bool dark,
  bool withPet = true,
  Size size = const Size(393, 852),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  tester.view.padding = const FakeViewPadding(top: 72, bottom: 32);
  addTearDown(tester.view.reset);
  final c = (await tester.runAsync(() => _seed(withPet: withPet)))!;
  await tester.pumpWidget(
    RepaintBoundary(
      key: _rootKey,
      child: UncontrolledProviderScope(
        container: c,
        child: Consumer(
          builder: (_, ref, __) => MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            routerConfig: ref.watch(routerProvider),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return c;
}

Future<void> _dispose(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  // 内存库随容器回收；在 fake-async 里等 close() 会死锁，故不显式关闭。
  c.dispose();
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    FlutterSecureStorage.setMockInitialValues({});
    await _loadFonts();
  });

  void variant(
    String tag, {
    required bool dark,
    Size size = const Size(393, 852),
    double scale = 1,
  }) {
    group(tag, () {
      for (final e in _pages.entries) {
        testWidgets(e.key, (tester) async {
          final c = await _pumpApp(
            tester,
            dark: dark,
            size: size,
            textScale: scale,
          );
          final router = c.read(routerProvider);
          if (e.value != '/home') {
            tester.takeException(); // 首页自身的问题由 home 用例负责报告
            const tabs = {'/health', '/diet', '/timeline'};
            tabs.contains(e.value) ? router.go(e.value) : router.push(e.value);
            await _settle(tester);
          }
          await _shot(tester, '$tag/${e.key}');
          expect(tester.takeException(), isNull);
          await _dispose(tester, c);
        });
      }
    });
  }

  variant('light', dark: false);
  variant('dark', dark: true);
  // 小屏 + 大字号：最容易溢出的组合。
  variant('small', dark: false, size: const Size(320, 640), scale: 1.3);

  // 长图：一屏看完整页内容（仅截图时跑）。
  if (_shots != null) {
    variant('tall', dark: false, size: const Size(393, 2000));
    variant('talldark', dark: true, size: const Size(393, 2000));
  }

  testWidgets('引导页', (tester) async {
    final c = await _pumpApp(tester, dark: false, withPet: false);
    await _shot(tester, 'light/onboarding');
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('记一笔面板', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    expect(find.byType(AppShell), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('记一笔').first);
    await _settle(tester);
    await _shot(tester, 'light/quick_sheet');
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('时刻页的加号浮钮不被底部导航盖住', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(routerProvider).go('/timeline');
    await _settle(tester);
    final fab = find.byType(FloatingActionButton);
    final navTop = tester.getTopLeft(find.text('时刻').last).dy - 40;
    expect(tester.getBottomLeft(fab).dy, lessThan(navTop));
    await tester.tap(fab);
    await _settle(tester);
    expect(find.text('记录时刻'), findsOneWidget);
    await _dispose(tester, c);
  });

  testWidgets('日历带入日期；记账不填事项时用分类名', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(routerProvider).push('/expense/new?date=2026-01-05');
    await _settle(tester);
    expect(find.text('2026年1月5日'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '88.5');
    await tester.tap(find.text('保存'));
    await _settle(tester);
    final all = (await tester.runAsync(
      () => c.read(expenseRepoProvider).getAll(),
    ))!;
    final e = all.singleWhere((x) => x.amount == 8850);
    expect(e.title, ExpenseCategory.food.label);
    expect(e.date, DateTime(2026, 1, 5));
    await _dispose(tester, c);
  });

  testWidgets('新建健康记录默认选中体重，并标明归属宠物', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(routerProvider).push('/health/record/new');
    await _settle(tester);
    expect(find.text('记到 九月 名下'), findsOneWidget);
    expect(find.text('数值'), findsOneWidget);
    await _dispose(tester, c);
  });

  testWidgets('首页饮水 +50 可撤销', (tester) async {
    final c = await _pumpApp(tester, dark: false, size: const Size(393, 1600));
    int water() => c.read(dailyCareProvider.notifier).ofPet('p1').waterMl;
    await tester.tap(find.text('+50'));
    await _settle(tester);
    expect(water(), 50);
    await tester.tap(find.text('撤销'));
    await _settle(tester);
    expect(water(), 0);
    await _dispose(tester, c);
  });

  testWidgets('没有宠物时也能进设置、登录和恢复备份', (tester) async {
    final c = await _pumpApp(
      tester,
      dark: false,
      withPet: false,
      size: const Size(320, 568),
      textScale: 1.3,
    );
    await _shot(tester, 'small/onboarding');
    final skip = find.text('先逛逛，稍后再添加宠物');
    await tester.ensureVisible(skip);
    await _settle(tester);
    await tester.tap(skip);
    await _settle(tester);
    await _shot(tester, 'small/home_empty');
    Future<void> opens(Finder entry, Type page) async {
      await tester.tap(entry);
      await _settle(tester);
      expect(find.byType(page), findsOneWidget);
      expect(tester.takeException(), isNull);
      c.read(routerProvider).pop();
      await _settle(tester);
    }

    await opens(find.byTooltip('设置'), SettingsPage);
    await opens(find.text('登录账号'), CloudAccountPage);
    await opens(find.text('恢复备份'), BackupPage);
    await _dispose(tester, c);
  });

  testWidgets('喂食计划：错误时间不能保存，重新选择后可以', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    Future<MealPlan> plan() async => (await tester.runAsync(
          () => c.read(dietRepoProvider).getPlanFor('p1', DateTime.now()),
        ))!;
    final old = await plan();
    await tester.runAsync(
      () => c.read(dietRepoProvider).savePlan(
            MealPlan(
              id: '',
              petId: 'p1',
              date: old.date,
              source: PlanSource.manual,
              createdAt: DateTime.now(),
              meals: [
                PlanMeal(time: '8:00', name: '早餐'),
                PlanMeal(time: '21:530', name: '晚餐'),
              ],
            ),
          ),
    );
    await _settle(tester);
    await tester.tap(find.text('饮食').last);
    await _settle(tester);
    await tester.tap(find.text('手动制定').last);
    await _settle(tester);
    expect(find.text('08:00'), findsWidgets);
    await tester.tap(find.text('保存'));
    await _settle(tester, 3);
    expect(find.textContaining('第 2 餐的时间不对'), findsOneWidget);
    await _shot(tester, 'motion/plan_bad_time');

    await tester.tap(find.widgetWithText(TextField, '21:530'));
    await _settle(tester);
    await _shot(tester, 'motion/plan_time_picker');
    await tester.tap(find.text('确定'));
    await _settle(tester);
    await tester.tap(find.text('保存'));
    await _settle(tester);
    expect((await plan()).meals.map((m) => m.time), ['08:00', '21:53']);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  // ---------- 动效与手势 ----------

  /// 走几帧但不等动画结束，用来看动画中途的样子。
  Future<void> frames(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('首页上滑：体重数字停进顶栏', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    final number = find.byType(WeightNumber).last;
    final y0 = tester.getCenter(number).dy;
    await tester.drag(find.text('今日照护'), const Offset(0, -160));
    await _settle(tester, 3);
    await _shot(tester, 'motion/home_scroll_mid');
    expect(tester.getCenter(number).dy, lessThan(y0 - 100));
    await tester.drag(find.text('今日照护'), const Offset(0, -420));
    await _settle(tester);
    await _shot(tester, 'motion/home_scrolled');
    // 状态栏 36 + 顶栏 54 的中线。
    expect(tester.getCenter(number).dy, closeTo(36 + 27, 4));
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('弹窗盖住底部导航栏', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    void onTop() {
      final sheet = tester.element(find.byType(BottomSheet));
      expect(
        Navigator.of(sheet),
        same(Navigator.of(sheet, rootNavigator: true)),
      );
    }

    await tester.tap(find.text('九月').first);
    await _settle(tester);
    onTop();
    await _shot(tester, 'motion/sheet_pets');
    await tester.tapAt(const Offset(200, 60));
    await _settle(tester);
    expect(find.byType(BottomSheet), findsNothing);

    await tester.tap(find.text('饮食').last);
    await _settle(tester);
    await tester.tap(find.text('手动制定').last);
    await _settle(tester);
    onTop();
    await _shot(tester, 'motion/sheet_plan');
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('首页下拉：过线提示松手同步，推回去则取消', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    final g = await tester.startGesture(const Offset(200, 260));
    for (var i = 0; i < 30; i++) {
      await g.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('松手同步'), findsOneWidget);
    await _shot(tester, 'motion/home_pull');
    for (var i = 0; i < 30; i++) {
      await g.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await _settle(tester);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('记一笔：长成面板、拖刻度记体重、保存', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    await tester.tap(find.bySemanticsLabel('记一笔').first);
    await frames(tester, 6);
    await _shot(tester, 'motion/sheet_mid');
    await _settle(tester);
    await tester.tap(find.text('记体重'));
    await _settle(tester);
    await _shot(tester, 'motion/sheet_weight');
    // 每次只移 3px（不足一格）也要能累计，不能丢位移。
    final ruler = find.text('保存体重');
    final at = tester.getCenter(ruler) - const Offset(0, 90);
    final g = await tester.startGesture(at);
    for (var i = 0; i < 24; i++) {
      await g.moveBy(const Offset(-3, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pump(const Duration(milliseconds: 200));
    await g.up();
    await _settle(tester);
    await _shot(tester, 'motion/sheet_dragged');
    await tester.tap(ruler);
    await _settle(tester);
    final records = (await tester.runAsync(
      () => c.read(healthRepoProvider).getByPet('p1'),
    ))!;
    final latest = records
        .where((r) => r.type == HealthRecordType.weight)
        .reduce((a, b) => a.createdAt.isAfter(b.createdAt) ? a : b);
    expect(latest.value, closeTo(5.75, 0.16));
    expect(find.text('保存体重'), findsNothing);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('记一笔面板可以下拉关闭', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    await tester.tap(find.bySemanticsLabel('记一笔').first);
    await _settle(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('记体重')));
    for (var i = 0; i < 20; i++) {
      await g.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _shot(tester, 'motion/sheet_drag');
    await g.up();
    await _settle(tester);
    expect(find.text('记体重'), findsNothing);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('底部导航可以按住拖着切页', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    final g = await tester.startGesture(tester.getCenter(find.text('首页')));
    final dx =
        tester.getCenter(find.text('时刻')).dx - tester.getCenter(find.text('首页')).dx;
    for (var i = 0; i < 20; i++) {
      await g.moveBy(Offset((dx + 20) / 20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _shot(tester, 'motion/nav_drag');
    await g.up();
    await _settle(tester);
    expect(find.byTooltip('搜索时刻'), findsOneWidget);
    await tester.tap(find.text('健康'));
    await frames(tester, 6);
    await _shot(tester, 'motion/tab_mid');
    await _settle(tester);
    expect(find.text('体重走势'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('时刻：照片放大进详情，下拉放回；换排布', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(routerProvider).go('/timeline');
    await _settle(tester);
    await tester.tapAt(const Offset(200, 420));
    await tester.pump();
    await frames(tester, 9);
    await _shot(tester, 'motion/moment_open_mid');
    await _settle(tester);
    expect(find.byTooltip('编辑这条时刻'), findsOneWidget);
    await _shot(tester, 'motion/moment_open');
    final g = await tester.startGesture(const Offset(200, 260));
    for (var i = 0; i < 18; i++) {
      await g.moveBy(const Offset(2, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _shot(tester, 'motion/moment_drag');
    await g.up();
    await tester.pump();
    await frames(tester, 8);
    await _shot(tester, 'motion/moment_close_mid');
    await _settle(tester);
    expect(find.byTooltip('编辑这条时刻'), findsNothing);
    await tester.tap(find.byTooltip('切换双列画廊'));
    await tester.pump();
    await frames(tester, 7);
    await _shot(tester, 'motion/columns_mid');
    await _settle(tester);
    await _shot(tester, 'motion/columns');
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('详情页往上推照片看下一条', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(routerProvider).push('/moment/m0/detail');
    await _settle(tester);
    String title() => tester
        .widget<Text>(
          find
              .descendant(
                of: find.byType(MomentDetailPage),
                matching: find.byWidgetPredicate(
                  (w) => w is Text && w.style?.fontSize == 24,
                ),
              )
              .first,
        )
        .data!;
    final before = title();
    await tester.dragFrom(const Offset(200, 330), const Offset(0, -160));
    await _settle(tester);
    expect(title(), isNot(before));
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('体重曲线：划动读到真实记录', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(routerProvider).go('/health');
    await _settle(tester);
    final chart = tester.getRect(find.byType(WeightChart));
    final g = await tester.startGesture(chart.center);
    await g.moveBy(const Offset(-40, 0));
    await g.moveBy(const Offset(-10, 0));
    await _settle(tester);
    await _shot(tester, 'motion/chart_scrub');
    await g.up();
    await tester.tap(find.text('1年'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('换宠物：新照片从头像处铺开', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    c.read(currentPetIdProvider.notifier).select('p2');
    await tester.pump();
    await frames(tester, 14);
    await _shot(tester, 'motion/pet_mid');
    await _settle(tester);
    await _shot(tester, 'motion/pet_after');
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('打卡：进度环跟着走，减少动态效果时也能用', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final c = await _pumpApp(tester, dark: false, size: const Size(393, 1600));
    await tester.tap(find.text('早餐·干粮'));
    await _settle(tester);
    expect(
      c.read(dailyCareProvider.notifier).ofPet('p1').checkedMeals,
      contains(0),
    );
    await _shot(tester, 'motion/care_checked');
    await tester.tap(find.bySemanticsLabel('记一笔').first);
    await _settle(tester);
    expect(find.text('记体重'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _dispose(tester, c);
  });

  testWidgets('好友与动态圈没有入口，家庭同步仍在', (tester) async {
    final c = await _pumpApp(tester, dark: false);
    final router = c.read(routerProvider);
    router.go('/timeline');
    await _settle(tester);
    expect(find.text('动态圈'), findsNothing);
    router.push('/moment/new');
    await _settle(tester);
    expect(find.text('朋友', skipOffstage: false), findsNothing);
    expect(find.text('全网公开', skipOffstage: false), findsNothing);
    expect(find.text('家庭', skipOffstage: false), findsWidgets);
    await _dispose(tester, c);
  });
}
