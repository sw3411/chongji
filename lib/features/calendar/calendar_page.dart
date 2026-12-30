import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import '../health/weight_curve.dart';

enum _CalFilter {
  all('全部'),
  health('健康'),
  moment('时刻'),
  expense('花销'),
  due('到期');

  const _CalFilter(this.label);
  final String label;
}

/// 日历页：有记录的日子留一枚脚印，要到期的日子标黄；
/// 可按类别筛选、回到今天、给某一天补记。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  late DateTime _month;
  DateTime? _selected;
  _CalFilter _filter = _CalFilter.all;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _selected = DateTime(now.year, now.month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    if (pets.isEmpty) {
      return PageScaffold(
        title: '日历',
        showBack: true,
        body: EmptyView(
          icon: PhosphorIconsDuotone.calendarBlank,
          title: '先添加一只宠物吧',
          action: FilledButton(
            onPressed: () => context.push('/pet/new'),
            child: const Text('添加宠物'),
          ),
        ),
      );
    }

    final pet = ref.watch(currentPetProvider) ?? pets.first;
    final records = ref.watch(currentPetRecordsProvider);
    final moments =
        ref.watch(momentsProvider(pet.id)).valueOrNull ?? const <Moment>[];
    final allExpenses =
        ref.watch(expensesProvider).valueOrNull ?? const <Expense>[];
    final expenses = allExpenses
        .where((e) => e.petId == null || e.petId == pet.id)
        .toList();

    // 汇总所有日期事件，按筛选类别过滤。
    final entriesByDay = <DateTime, List<_CalEntry>>{};
    void addEntry(DateTime date, _CalEntry entry) {
      if (_filter != _CalFilter.all && entry.kind != _filter) return;
      final key = DateTime(date.year, date.month, date.day);
      entriesByDay.putIfAbsent(key, () => []).add(entry);
    }

    for (final r in records) {
      addEntry(
        r.date,
        _CalEntry(
          kind: _CalFilter.health,
          title: r.type == HealthRecordType.weight
              ? '体重 ${weightText(r.value ?? 0)} 公斤'
              : r.type == HealthRecordType.bcs
              ? '体型 ${r.value?.toInt()}/9'
              : r.type.label,
          subtitle: [
            if (r.textValue != null && r.textValue!.isNotEmpty) r.textValue!,
            if (r.diagnosis != null && r.diagnosis!.isNotEmpty) r.diagnosis!,
            if (r.notes != null && r.notes!.isNotEmpty) r.notes!,
          ].join('，'),
          route: '/health/record/${r.id}/edit',
        ),
      );
    }
    for (final m in moments) {
      addEntry(
        m.date,
        _CalEntry(
          kind: _CalFilter.moment,
          title: m.title,
          subtitle: [
            m.type.label,
            if (m.location != null && m.location!.isNotEmpty) m.location!,
          ].join('，'),
          route: '/moment/${m.id}/detail',
        ),
      );
    }
    for (final e in expenses) {
      addEntry(
        e.date,
        _CalEntry(
          kind: _CalFilter.expense,
          title: e.title,
          subtitle:
              '${e.category.label}${e.petId == null ? '，全家共用' : ''}，${Money.format(e.amount)}',
          route: '/expense/${e.id}/edit',
        ),
      );
    }

    // 计划到期事项（疫苗/驱虫/生日）：未来月份也能提前看见。
    for (final due in buildDueItems(pet, records)) {
      addEntry(
        due.date,
        _CalEntry(
          kind: _CalFilter.due,
          title: due.daysLeft < 0
              ? '${due.title}，过了 ${-due.daysLeft} 天'
              : '${due.title}，${due.daysLeft == 0 ? '就是今天' : '还有 ${due.daysLeft} 天'}',
          subtitle: '',
          route: '/health',
          isTabRoute: true,
        ),
      );
    }

    // 月份网格参数（周一起始）。
    final firstDay = DateTime(_month.year, _month.month, 1);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leading = firstDay.weekday - 1;
    final totalCells = leading + daysInMonth;
    final rows = (totalCells / 7).ceil();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isThisMonth =
        _month.year == today.year && _month.month == today.month;
    final maxMonth = DateTime(today.year, today.month + 12);
    final canNext =
        _month.year < maxMonth.year ||
        (_month.year == maxMonth.year && _month.month < maxMonth.month);

    DateTime? selected = _selected;
    if (isThisMonth &&
        (selected == null ||
            selected.year != _month.year ||
            selected.month != _month.month)) {
      selected = today;
    }
    final showTodayJump = !isThisMonth || selected != today;
    final dayEntries = selected == null
        ? const <_CalEntry>[]
        : (entriesByDay[selected] ?? const <_CalEntry>[]);

    return PageScaffold(
      title: '日历',
      showBack: true,
      actions: [
        if (pets.length > 1)
          PetSwitcherChip(
            pet: pet,
            pets: pets,
            onSelect: (id) =>
                ref.read(currentPetIdProvider.notifier).select(id),
            onAddPet: () => context.push('/pet/new'),
          ),
        const SyncButton(),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // 分类筛选条。
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _CalFilter.values.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  SelectChip(
                    _CalFilter.values[i].label,
                    selected: _filter == _CalFilter.values[i],
                    onSelected: (_) =>
                        setState(() => _filter = _CalFilter.values[i]),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${_month.month}',
                        style: AppTheme.displayNumber(p.textPrimary, size: 40),
                      ),
                      TextSpan(
                        text: ' 月  ${_month.year}',
                        style: AppTheme.body(p.textSecondary),
                      ),
                    ],
                  ),
                  maxLines: 1,
                ),
              ),
              if (showTodayJump)
                TextButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _month = DateTime(today.year, today.month);
                      _selected = today;
                    });
                  },
                  child: const Text('今天'),
                ),
              IconButton(
                icon: const Icon(PhosphorIconsBold.caretLeft, size: 20),
                tooltip: '上个月',
                onPressed: () => _turn(-1),
              ),
              IconButton(
                icon: const Icon(PhosphorIconsBold.caretRight, size: 20),
                tooltip: '下个月',
                onPressed: canNext ? () => _turn(1) : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
            children: [
              Row(
                children: [
                  for (final w in const ['一', '二', '三', '四', '五', '六', '日'])
                    Expanded(
                      child: Text(
                        w,
                        textAlign: TextAlign.center,
                        style: AppTheme.caption(p.textSecondary),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              GestureDetector(
                // 左右滑动翻月。
                onHorizontalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v.abs() < 200 || (v < 0 && !canNext)) return;
                  HapticFeedback.selectionClick();
                  _turn(v < 0 ? 1 : -1);
                },
                child: Column(
                  children: [
                    for (var row = 0; row < rows; row++)
                      Row(
                        children: [
                          for (var col = 0; col < 7; col++)
                            Expanded(
                              child: () {
                                final day = row * 7 + col - leading + 1;
                                if (day < 1 || day > daysInMonth) {
                                  return const SizedBox.shrink();
                                }
                                final date = DateTime(
                                  _month.year,
                                  _month.month,
                                  day,
                                );
                                return _DayCell(
                                  date: date,
                                  entries: entriesByDay[date] ?? const [],
                                  selected: selected == date,
                                  today: date == today,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _selected = date);
                                  },
                                );
                              }(),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Text(
                  selected == null
                      ? '选一天看看'
                      : '${selected.month}月${selected.day}日',
                  style: AppTheme.title(p.textPrimary),
                ),
              ),
              if (selected == null || !selected.isAfter(today))
                SectionLink(
                  selected == null || selected == today ? '记一笔' : '补记',
                  icon: PhosphorIconsBold.plus,
                  onTap: _openQuickAddSheet,
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (dayEntries.isEmpty)
            Text(
              selected == null ? '点上面任意一天' : '这一天没有记录',
              style: AppTheme.body(p.textSecondary),
            )
          else
            SoftCard(
              children: [
                for (final e in dayEntries)
                  InkWell(
                    onTap: () => e.isTabRoute
                        ? context.go(e.route)
                        : context.push(e.route),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 54),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 52),
                            child: Text(
                              e.kind.label,
                              style: AppTheme.subhead(p.textSecondary),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.title,
                                  style: AppTheme.body(
                                    p.textPrimary,
                                  ).copyWith(fontSize: 16),
                                ),
                                if (e.subtitle.isNotEmpty)
                                  Text(
                                    e.subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.footnote(p.textSecondary),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            PhosphorIconsBold.caretRight,
                            size: 15,
                            color: p.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  void _turn(int by) => setState(() {
    _month = DateTime(_month.year, _month.month + by);
    _selected = null;
  });

  Future<void> _openQuickAddSheet() async {
    final p = context.palette;
    // 在哪一天上点「记一笔」，表单日期就预填那一天。
    final d = _selected;
    final dateQuery = d == null
        ? ''
        : '?date=${d.toIso8601String().substring(0, 10)}';
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              d == null ? '记什么' : '记在 ${d.month}月${d.day}日',
              style: AppTheme.title(p.textPrimary),
            ),
            const SizedBox(height: 10),
            for (final (label, detail, route) in const [
              ('健康记录', '体重、疫苗、驱虫、就诊', '/health/record/new'),
              ('时刻', '照片和小事', '/moment/new'),
              ('花销', '粮、零食、看病、洗护', '/expense/new'),
            ])
              LineRow(
                label,
                detail: detail,
                onTap: () {
                  Navigator.pop(sheetCtx);
                  context.push('$route$dateQuery');
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// 日期格：数字下面一枚脚印代表那天有记录；到期的日子数字下是黄点。
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.entries,
    required this.selected,
    required this.today,
    required this.onTap,
  });

  final DateTime date;
  final List<_CalEntry> entries;
  final bool selected;
  final bool today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final due = entries.any((e) => e.kind == _CalFilter.due);
    final done = entries.where((e) => e.kind != _CalFilter.due).length;
    final ink = selected ? AppTheme.onFill : p.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${date.month}月${date.day}日'
          '${today ? '，今天' : ''}'
          '${done > 0 ? '，$done 条记录' : ''}${due ? '，有到期' : ''}',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(1.5),
          child: AnimatedContainer(
            duration: Motion.fast,
            height: 52,
            decoration: BoxDecoration(
              color: selected ? p.buttonBg : p.buttonBg.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(18),
              border: today && !selected
                  ? Border.all(color: p.buttonBg, width: 2)
                  : null,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                children: [
                  Text(
                    '${date.day}',
                    style: AppTheme.bigNumber(
                      ink,
                      size: 19,
                    ).copyWith(height: 1.2),
                  ),
                  SizedBox(
                    height: 16,
                    child: Row(
                      children: [
                        if (done > 0)
                          Icon(
                            PhosphorIconsFill.pawPrint,
                            size: 14,
                            color: selected ? AppTheme.onFill : p.buttonBg,
                          ),
                        if (done > 0 && due) const SizedBox(width: 3),
                        if (due)
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: p.due,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected
                                    ? AppTheme.onFill
                                    : AppTheme.ink,
                                width: 1.5,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 日历上的一条事件。
class _CalEntry {
  const _CalEntry({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.route,
    this.isTabRoute = false,
  });

  final _CalFilter kind;
  final String title;
  final String subtitle;
  final String route;
  final bool isTabRoute;
}
