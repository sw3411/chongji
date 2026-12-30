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
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';

enum _CalFilter {
  all('全部', null),
  health('健康', PhosphorIconsDuotone.heartbeat),
  moment('时刻', PhosphorIconsDuotone.camera),
  expense('消费', PhosphorIconsDuotone.wallet),
  due('待办', PhosphorIconsDuotone.bellRinging);

  const _CalFilter(this.label, this.icon);
  final String label;
  final IconData? icon;
}

/// 日历页：按月展示健康、时刻、消费与未来 12 个月到期计划，
/// 支持分类筛选、跳转到今天以及快捷记一笔。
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
          icon: recordTypeIcon(r.type),
          color: recordTypeColor(r.type, p),
          title: r.type == HealthRecordType.weight
              ? '体重 ${r.value} kg'
              : r.type == HealthRecordType.bcs
                  ? '体型 ${r.value?.toInt()}/9'
                  : r.type.label,
          subtitle: [
            if (r.textValue != null && r.textValue!.isNotEmpty) r.textValue!,
            if (r.diagnosis != null && r.diagnosis!.isNotEmpty) r.diagnosis!,
            if (r.notes != null && r.notes!.isNotEmpty) r.notes!,
          ].join(' · '),
          route: '/health/record/${r.id}/edit',
        ),
      );
    }
    for (final m in moments) {
      addEntry(
        m.date,
        _CalEntry(
          kind: _CalFilter.moment,
          icon: momentTypeIcon(m.type),
          color: momentTypeColor(m.type, p),
          title: m.title,
          subtitle: [
            m.type.label,
            if (m.location != null && m.location!.isNotEmpty) m.location!,
          ].join(' · '),
          route: '/moment/${m.id}/detail',
        ),
      );
    }
    for (final e in expenses) {
      addEntry(
        e.date,
        _CalEntry(
          kind: _CalFilter.expense,
          icon: expenseCategoryIcon(e.category),
          color: expenseCategoryColor(e.category, p),
          title: e.title,
          subtitle:
              '${e.category.label}${e.petId == null ? " · 全体" : ""} · ${Money.format(e.amount)}',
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
          icon: due.kind == 'birthday'
              ? PhosphorIconsDuotone.cake
              : due.kind == 'vaccine'
                  ? PhosphorIconsDuotone.syringe
                  : PhosphorIconsDuotone.pill,
          color: due.daysLeft < 0
              ? p.danger
              : due.kind == 'birthday'
                  ? p.gold
                  : p.accent,
          title: due.daysLeft < 0
              ? '${due.title}（已过期${-due.daysLeft}天）'
              : '${due.title} · ${due.daysLeft == 0 ? '今天' : '${due.daysLeft}天后'}到期',
          subtitle: '计划事项 · 点击查看健康档案',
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
    final canNext = _month.year < maxMonth.year ||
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
      title: '${pet.name} · 日历',
      showBack: true,
      actions: [const SyncButton()],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          if (pets.length > 1) ...[
            Row(
              children: [
                PetSwitcherChip(
                  pet: pet,
                  pets: pets,
                  onSelect: (id) =>
                      ref.read(currentPetIdProvider.notifier).select(id),
                  onAddPet: () => context.push('/pet/new'),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],

          // 分类筛选条。
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _CalFilter.values.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  SelectChip(
                    _CalFilter.values[i].label,
                    icon: _CalFilter.values[i].icon,
                    selected: _filter == _CalFilter.values[i],
                    onSelected: (_) =>
                        setState(() => _filter = _CalFilter.values[i]),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 月份网格卡片。
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(PhosphorIconsBold.caretLeft),
                        tooltip: '上个月',
                        onPressed: () => setState(() {
                          _month = DateTime(_month.year, _month.month - 1);
                          _selected = null;
                        }),
                      ),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${_month.year}年${_month.month}月',
                              style: AppTheme.title(p.textPrimary),
                            ),
                            if (showTodayJump) ...[
                              const SizedBox(width: 8),
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _month = DateTime(today.year, today.month);
                                    _selected = today;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.accentSoft,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '今天',
                                    style: AppTheme.captionSm(p.accentText)
                                        .copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(PhosphorIconsBold.caretRight),
                        tooltip: '下个月',
                        onPressed: canNext
                            ? () => setState(() {
                                  _month =
                                      DateTime(_month.year, _month.month + 1);
                                  _selected = null;
                                })
                            : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: const ['一', '二', '三', '四', '五', '六', '日']
                        .map(
                          (w) => Expanded(
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 4),
                                child: _WeekdayLabel(w),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 4),
                  GestureDetector(
                    // 左右滑动翻月。
                    onHorizontalDragEnd: (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v.abs() < 200 || (v < 0 && !canNext)) return;
                      HapticFeedback.selectionClick();
                      setState(() {
                        _month = DateTime(
                          _month.year,
                          _month.month + (v < 0 ? 1 : -1),
                        );
                        _selected = null;
                      });
                    },
                    child: GridView.builder(
                    shrinkWrap: true,
                    // 不清零会吃进状态栏高度，在第一行上方留一截空白。
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7,
                      mainAxisExtent: 54,
                      mainAxisSpacing: 3,
                      crossAxisSpacing: 2,
                    ),
                    itemCount: rows * 7,
                    itemBuilder: (context, index) {
                      final day = index - leading + 1;
                      if (day < 1 || day > daysInMonth) {
                        return const SizedBox.shrink();
                      }
                      final date = DateTime(_month.year, _month.month, day);
                      final entries =
                          entriesByDay[date] ?? const <_CalEntry>[];
                      final isSelected = selected == date;
                      final isToday = date == today;
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selected = date);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? p.accentSoft
                                : null,
                            borderRadius: BorderRadius.circular(11),
                            border: isSelected
                                ? Border.all(
                                    color: p.accent.withValues(alpha: 0.4),
                                  )
                                : null,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 26,
                                height: 26,
                                alignment: Alignment.center,
                                decoration: isToday
                                    ? BoxDecoration(
                                        color: p.accent,
                                        shape: BoxShape.circle,
                                      )
                                    : null,
                                child: Text(
                                  '$day',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: isToday || isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: isToday
                                        ? Colors.white
                                        : isSelected
                                            ? p.accentText
                                            : p.textPrimary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              if (entries.isNotEmpty)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (final e in entries.take(3))
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 1,
                                        ),
                                        child: Icon(
                                          e.icon,
                                          size: 10,
                                          color: e.color,
                                        ),
                                      ),
                                    if (entries.length > 3)
                                      Text(
                                        '+${entries.length - 3}',
                                        style:
                                            AppTheme.captionSm(p.textTertiary),
                                      ),
                                  ],
                                ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  ),
                ],
              ),
            ),
          ),

          // 当日详情标题 + 快捷记一笔。
          AppSectionHeader(
            title: selected == null
                ? '选择日期查看记录'
                : '${selected.month}月${selected.day}日 · ${dayEntries.length} 条',
            icon: PhosphorIconsDuotone.calendarCheck,
            trailing: PressScale(
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _openQuickAddSheet,
                icon: const Icon(PhosphorIconsDuotone.plusCircle, size: 16),
                label: const Text('记一笔'),
              ),
            ),
          ),

          if (dayEntries.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    '这一天还没有相关记录',
                    style: AppTheme.subhead(p.textSecondary),
                  ),
                ),
              ),
            )
          else
            GroupedCard(
              dividerIndent: 66,
              children: [
                for (final e in dayEntries)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 2,
                    ),
                    onTap: () => e.isTabRoute
                        ? context.go(e.route)
                        : context.push(e.route),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: e.color.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(e.icon, size: 20, color: e.color),
                    ),
                    title: Text(e.title, style: AppTheme.cardTitle(p.textPrimary)),
                    subtitle: e.subtitle.isEmpty
                        ? null
                        : Text(
                            e.subtitle,
                            style: AppTheme.footnote(p.textSecondary),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: Icon(
                      PhosphorIconsBold.caretRight,
                      size: 16,
                      color: p.textTertiary,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _openQuickAddSheet() async {
    final p = context.palette;
    // 在哪一天上点「记一笔」，表单日期就预填那一天。
    final d = _selected;
    final dateQuery = d == null
        ? ''
        : '?date=${d.toIso8601String().substring(0, 10)}';
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      builder: (sheetCtx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('记一笔', style: AppTheme.title(p.textPrimary)),
            const SizedBox(height: 14),
            GroupedCard(
              dividerIndent: 62,
              children: [
                ListTile(
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.successSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      PhosphorIconsDuotone.heartbeat,
                      size: 18,
                      color: p.success,
                    ),
                  ),
                  title: Text('健康记录', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '体重、疫苗、驱虫、体检与就诊',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  trailing: Icon(
                    PhosphorIconsBold.caretRight,
                    size: 16,
                    color: p.textTertiary,
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/health/record/new$dateQuery');
                  },
                ),
                ListTile(
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      PhosphorIconsDuotone.camera,
                      size: 18,
                      color: p.accentText,
                    ),
                  ),
                  title: Text('美好时刻', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '日常趣事、里程碑与照片',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  trailing: Icon(
                    PhosphorIconsBold.caretRight,
                    size: 16,
                    color: p.textTertiary,
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/moment/new$dateQuery');
                  },
                ),
                ListTile(
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.goldSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      PhosphorIconsDuotone.wallet,
                      size: 18,
                      color: p.goldText,
                    ),
                  ),
                  title: Text('记一笔花销', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '主粮、零食、医疗、美容等消费',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  trailing: Icon(
                    PhosphorIconsBold.caretRight,
                    size: 16,
                    color: p.textTertiary,
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/expense/new$dateQuery');
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekdayLabel extends StatelessWidget {
  const _WeekdayLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTheme.caption(context.palette.textSecondary),
    );
  }
}

/// 日历上的一条事件。
class _CalEntry {
  const _CalEntry({
    required this.kind,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.route,
    this.isTabRoute = false,
  });

  final _CalFilter kind;
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String route;
  final bool isTabRoute;
}
