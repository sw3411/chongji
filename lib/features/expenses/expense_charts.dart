import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';

/// 分类排行：名称、金额，下面一条按占比画的粗线。点一行可筛选。
class CategoryBars extends StatelessWidget {
  const CategoryBars({
    super.key,
    required this.items,
    this.selected,
    this.onTap,
  });

  /// 从多到少。
  final List<(ExpenseCategory, int)> items;
  final ExpenseCategory? selected;
  final ValueChanged<ExpenseCategory>? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final total = items.fold<int>(0, (s, e) => s + e.$2);
    return Column(
      children: [
        for (final (category, amount) in items)
          () {
            final share = total == 0 ? 0.0 : amount / total;
            final dim = selected != null && selected != category;
            final row = Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(
                          category.label,
                          style: AppTheme.body(
                            dim ? p.textSecondary : p.textPrimary,
                          ).copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${(share * 100).round()}%',
                        style: AppTheme.footnote(p.textSecondary),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        Money.format(amount),
                        style: AppTheme.bigNumber(
                          dim ? p.textSecondary : p.textPrimary,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: ShapeDecoration(
                      color: p.surfaceAlt,
                      shape: const StadiumBorder(),
                    ),
                    child: SizedBox(
                      height: 10,
                      width: double.infinity,
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: share.clamp(0.01, 1.0),
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: dim
                                ? p.buttonBg.withValues(alpha: 0.35)
                                : p.buttonBg,
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
            final tap = onTap;
            if (tap == null) return row;
            void select() {
              HapticFeedback.selectionClick();
              tap(category);
            }

            return Semantics(
              button: true,
              selected: selected == category,
              label: '${category.label}，${Money.format(amount)}，只看这一类',
              onTap: select,
              excludeSemantics: true,
              child: InkWell(onTap: select, child: row),
            );
          }(),
      ],
    );
  }
}

/// 一年十二根柱子；没花钱的月份留一道底线。
class MonthBars extends StatelessWidget {
  const MonthBars({super.key, required this.totals, this.selected, this.onTap});

  /// 月份（1–12）到金额（分）。
  final Map<int, int> totals;
  final int? selected;

  /// 返回 null 的月份（还没到）不可点。
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final most = totals.values.fold<int>(1, (a, b) => b > a ? b : a);
    return SizedBox(
      height: 124,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var m = 1; m <= 12; m++)
            Expanded(
              child: () {
                final value = totals[m] ?? 0;
                final on = selected == null || selected == m;
                final bar = Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    children: [
                      Expanded(
                        child: FractionallySizedBox(
                          alignment: Alignment.bottomCenter,
                          widthFactor: 1,
                          heightFactor: 0.05 + 0.95 * value / most,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              color: value == 0
                                  ? p.divider
                                  : on
                                  ? p.buttonBg
                                  : p.buttonBg.withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      FittedBox(
                        child: Text(
                          '$m',
                          style: AppTheme.bigNumber(
                            selected == m ? p.accentText : p.textSecondary,
                            size: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
                final tap = onTap;
                if (tap == null) {
                  return Semantics(
                    label: '$m月 ${Money.format(value)}',
                    excludeSemantics: true,
                    child: bar,
                  );
                }
                void select() {
                  HapticFeedback.selectionClick();
                  tap(m);
                }

                return Semantics(
                  button: true,
                  selected: selected == m,
                  label: '$m月 ${Money.format(value)}',
                  onTap: select,
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: select,
                    child: bar,
                  ),
                );
              }(),
            ),
        ],
      ),
    );
  }
}
