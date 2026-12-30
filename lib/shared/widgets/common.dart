import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/theme.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/pet.dart';
import '../motion.dart';
import 'photo_viewer.dart';

export '../motion.dart';

/// 页面骨架：环境光渐变头 + 滚动感知液态玻璃顶栏。
///
/// 玻璃层外包裹 `Opacity(opacity: _glass)` 供视觉测试与渐现转场使用。
class PageScaffold extends StatefulWidget {
  const PageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.titleWidget,
    this.actions,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.showBack = false,
    this.leading,
    this.subtitle,
  });

  final String title;
  final Widget? titleWidget;
  final Widget body;
  final List<Widget>? actions;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;
  final bool showBack;
  final Widget? leading;
  final String? subtitle;

  @override
  State<PageScaffold> createState() => _PageScaffoldState();
}

class _PageScaffoldState extends State<PageScaffold> {
  /// 0=透明，1=全玻璃。用通知器只重绘页头，滚动时不重建整页。
  final _glass = ValueNotifier<double>(0);

  @override
  void dispose() {
    _glass.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final p = context.palette;

    return Scaffold(
      backgroundColor: p.canvas,
      // 主导航页的 body 延伸到悬浮底导之下，FAB 需让出底导高度，否则会被盖住。
      floatingActionButton: widget.floatingActionButton == null
          ? null
          : Padding(
              padding: EdgeInsets.only(
                bottom: widget.bottomNavigationBar == null
                    ? MediaQuery.paddingOf(context).bottom
                    : 0,
              ),
              child: widget.floatingActionButton,
            ),
      bottomNavigationBar: widget.bottomNavigationBar,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: dark
                ? AppTheme.headerGradientDark
                : AppTheme.headerGradientLight,
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.25],
          ),
        ),
        child: Column(
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _glass,
              builder: (context, glass, _) => Stack(
              children: [
                // 玻璃浮层：叠在标题行之下，上滚渐现（保留 Opacity 供动画与测试检测）。
                if (glass > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRect(
                      child: Opacity(
                          opacity: glass,
                          child: Container(
                            decoration: BoxDecoration(
                              color: p.canvas.withValues(alpha: 0.80),
                              border: Border(
                                bottom: BorderSide(
                                  color: p.divider.withValues(alpha: 0.9),
                                  width: 0.8,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ),
                  ),
                ),
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      widget.showBack ? 12 : 20,
                      10,
                      8,
                      8,
                    ),
                    child: Row(
                      children: [
                        if (widget.showBack) ...[
                          IconButton(
                            tooltip: '返回',
                            onPressed: () => Navigator.of(context).maybePop(),
                            style: IconButton.styleFrom(
                              backgroundColor:
                                  p.surfaceAlt.withValues(alpha: 0.85),
                              minimumSize: const Size(36, 36),
                              padding: EdgeInsets.zero,
                            ),
                            icon: Icon(
                              PhosphorIconsBold.caretLeft,
                              size: 19,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (widget.leading != null) ...[
                          widget.leading!,
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.titleWidget != null)
                                widget.titleWidget!
                              else
                                // 只缩放不改排版，滚动时页面主体不必重新布局。
                                Transform.scale(
                                  scale: 1 - 0.18 * glass,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    widget.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    // 继承主题字体族，标题与正文字形一致。
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge!
                                        .merge(
                                          AppTheme.largeTitle(
                                            p.textPrimary,
                                            size: 23,
                                          ),
                                        ),
                                  ),
                                ),
                              if (widget.subtitle != null &&
                                  widget.subtitle!.isNotEmpty)
                                Text(
                                  widget.subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTheme.captionSm(p.textSecondary),
                                ),
                            ],
                          ),
                        ),
                        ...?widget.actions,
                      ],
                    ),
                  ),
                ),
              ],
            ),
            ),
            Expanded(
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (n) {
                  // 横向滑动（筛选条、照片）不影响页头。
                  if (n.metrics.axis == Axis.vertical) {
                    _glass.value = (n.metrics.pixels / 80).clamp(0.0, 1.0);
                  }
                  return false;
                },
                child: widget.body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 统一表单底部保存栏：悬浮白瓷片 + 全宽主按钮。
class FormSaveBar extends StatelessWidget {
  const FormSaveBar({
    super.key,
    this.label = '保存',
    this.loading = false,
    this.onPressed,
  });

  final String label;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final p = context.palette;
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: 0.07)
                : p.divider,
            width: 0.9,
          ),
          boxShadow: AppTheme.softShadow(
            dark ? const Color(0x40000000) : const Color(0x143D2818),
          ),
        ),
        child: PressScale(
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
              ),
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            onPressed: loading ? null : onPressed,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) ...[
                  const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Text(loading ? '保存中…' : label),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 空状态占位：柔彩圆形图标芯片 + 标题 + 副文案 + 引导按钮。
class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: p.accentSoft,
                shape: BoxShape.circle,
                border: Border.all(
                  color: p.accent.withValues(alpha: 0.16),
                  width: 1,
                ),
              ),
              child: Icon(icon, size: 34, color: p.accentText),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTheme.title(p.textPrimary).copyWith(fontSize: 16.5),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: AppTheme.subhead(p.textSecondary),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 20),
              PressScale(child: action!),
            ],
          ],
        ),
      ),
    );
  }
}

/// 类型徽标：低饱和淡染底 + 图标 + 文本。
class TypeChip extends StatelessWidget {
  const TypeChip(
    this.text, {
    super.key,
    this.color = AppTheme.okGreen,
    this.icon,
    this.compact = false,
  });

  final String text;
  final Color color;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 12 : 14, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: compact ? 11 : 12,
              color: color,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// 健康记录类型的徽标配色（深浅双轨同明度家族校准）。
Color recordTypeColor(HealthRecordType type, [ChongjiPalette? palette]) {
  final p = palette ?? ChongjiPalette.light;
  return switch (type) {
    HealthRecordType.weight => p.catTerracotta,
    HealthRecordType.bcs => p.catTerracotta,
    HealthRecordType.vaccine => p.catSage,
    HealthRecordType.dewormIn => p.catMauve,
    HealthRecordType.dewormOut => p.catMauve,
    HealthRecordType.vetVisit => p.catRose,
    HealthRecordType.medication => p.catOchre,
    HealthRecordType.surgery => p.catRose,
    HealthRecordType.symptom => p.catOchre,
    HealthRecordType.other => p.catSlate,
  };
}

/// 时刻类型的徽标配色（深浅双轨校准）。
Color momentTypeColor(MomentType type, [ChongjiPalette? palette]) {
  final p = palette ?? ChongjiPalette.light;
  return switch (type) {
    MomentType.birthday => p.gold,
    MomentType.adoption => p.gold,
    MomentType.anniversary => p.gold,
    MomentType.outing => p.catSage,
    MomentType.grooming => p.catSteel,
    MomentType.custom => p.catSlate,
  };
}

/// 消费分类徽标配色（修复深色下 other 分类 #645A52 对比度不足问题）。
Color expenseCategoryColor(ExpenseCategory c, [ChongjiPalette? palette]) {
  final p = palette ?? ChongjiPalette.light;
  return switch (c) {
    ExpenseCategory.food => p.catSage,
    ExpenseCategory.treats => p.catMauve,
    ExpenseCategory.medical => p.catRose,
    ExpenseCategory.grooming => p.catSteel,
    ExpenseCategory.toys => p.catOchre,
    ExpenseCategory.supplies => p.catSlate,
    ExpenseCategory.insurance => p.catOlive,
    ExpenseCategory.other => p.textSecondary,
  };
}

/// 各类记录的展示图标（日历/列表/表单共用）。
IconData recordTypeIcon(HealthRecordType type) => switch (type) {
      HealthRecordType.weight => PhosphorIconsDuotone.scales,
      HealthRecordType.bcs => PhosphorIconsDuotone.personArmsSpread,
      HealthRecordType.vaccine => PhosphorIconsDuotone.syringe,
      HealthRecordType.dewormIn => PhosphorIconsDuotone.pill,
      HealthRecordType.dewormOut => PhosphorIconsDuotone.drop,
      HealthRecordType.vetVisit => PhosphorIconsDuotone.hospital,
      HealthRecordType.medication => PhosphorIconsDuotone.pill,
      HealthRecordType.surgery => PhosphorIconsDuotone.firstAidKit,
      HealthRecordType.symptom => PhosphorIconsDuotone.smileySad,
      HealthRecordType.other => PhosphorIconsDuotone.notePencil,
    };

IconData momentTypeIcon(MomentType type) => switch (type) {
      MomentType.birthday => PhosphorIconsDuotone.cake,
      MomentType.outing => PhosphorIconsDuotone.tree,
      MomentType.grooming => PhosphorIconsDuotone.scissors,
      MomentType.adoption => PhosphorIconsDuotone.house,
      MomentType.anniversary => PhosphorIconsDuotone.heart,
      MomentType.custom => PhosphorIconsDuotone.pawPrint,
    };

IconData expenseCategoryIcon(ExpenseCategory c) => switch (c) {
      ExpenseCategory.food => PhosphorIconsDuotone.bowlFood,
      ExpenseCategory.treats => PhosphorIconsDuotone.cookie,
      ExpenseCategory.medical => PhosphorIconsDuotone.hospital,
      ExpenseCategory.grooming => PhosphorIconsDuotone.scissors,
      ExpenseCategory.toys => PhosphorIconsDuotone.puzzlePiece,
      ExpenseCategory.supplies => PhosphorIconsDuotone.bag,
      ExpenseCategory.insurance => PhosphorIconsDuotone.shieldCheck,
      ExpenseCategory.other => PhosphorIconsDuotone.dotsThree,
    };

/// 强视觉选择芯片（全仓复用：表单选项 & 列表筛选）。
class SelectChip extends StatelessWidget {
  const SelectChip(
    this.label, {
    super.key,
    required this.selected,
    this.onSelected,
    this.color,
    this.icon,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final p = context.palette;
    final base = color ?? p.accentText;
    final fg = selected ? base : p.textPrimary;
    return PressScale(
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
        onTap: onSelected == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onSelected!(true);
              },
        borderRadius: BorderRadius.circular(AppTheme.chipRadius),
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.curve,
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? base.withValues(alpha: dark ? 0.22 : 0.12)
                : AppTheme.fieldFill(dark),
            borderRadius: BorderRadius.circular(AppTheme.chipRadius),
            border: Border.all(
              color: selected
                  ? base.withValues(alpha: dark ? 0.55 : 0.45)
                  : AppTheme.hairline(dark),
              width: 1.25,
            ),
          ),
          // 选中态只改颜色与字重、不插入对勾：避免芯片变宽导致整组换行跳动。
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: selected ? fg : p.textSecondary),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

/// 日期药丸：淡染底 + 等宽数字。
class DatePill extends StatelessWidget {
  const DatePill(
    this.text, {
    super.key,
    this.color,
    this.compact = false,
  });

  final String text;
  final Color? color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final base = color ?? context.palette.textSecondary;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2 : 3.5,
      ),
      decoration: BoxDecoration(
        color: base.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.w600,
          color: base,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 表单分区卡：白瓷片 + 暖陶竖条标题 + 可选副标题说明。
class FormSection extends StatelessWidget {
  const FormSection({
    super.key,
    required this.label,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  final String label;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 3.5,
                  height: 15,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        p.accent,
                        p.accent.withValues(alpha: 0.28),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: AppTheme.label(p.textPrimary).copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.1,
                    ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  trailing!,
                ],
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.only(left: 11.5),
                child: Text(
                  subtitle!,
                  style: AppTheme.footnote(p.textSecondary).copyWith(
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

/// 表单日期字段：视觉与输入框同源（同一片底/发丝线/14 圆角/浮动标签），
/// 点整行弹日期选择器；日期用等宽数字。
class FormDateField extends StatelessWidget {
  const FormDateField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = '日期',
    this.placeholder = '选择日期',
    this.firstDate,
    this.lastDate,
    this.helperText,
    this.onClear,
    this.enabled = true,
  });

  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final String label;
  final String placeholder;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String? helperText;
  final VoidCallback? onClear;
  final bool enabled;

  Future<void> _open(BuildContext context) async {
    final now = DateTime.now();
    final first = firstDate ?? DateTime(now.year - 30);
    final last = lastDate ?? now;
    var initial = value ?? last;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final d = value;
    return InkWell(
      onTap: enabled ? () => _open(context) : null,
      borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppTheme.fieldHeight),
        child: InputDecorator(
          isEmpty: false,
          decoration: InputDecoration(
            labelText: label,
            helperText: helperText,
            enabled: enabled,
            suffixIcon: d != null && onClear != null
                ? IconButton(
                    icon: const Icon(PhosphorIconsDuotone.x, size: 18),
                    iconSize: 18,
                    tooltip: '清除',
                    color: p.textTertiary,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                    onPressed: onClear,
                  )
                : Icon(
                    PhosphorIconsDuotone.calendarBlank,
                    size: 18,
                    color: p.accentText,
                  ),
          ),
          child: Text(
            d == null ? placeholder : '${d.year}年${d.month}月${d.day}日',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: d == null
                ? TextStyle(
                    fontSize: 14.5,
                    color: p.textTertiary.withValues(alpha: 0.8),
                  )
                : AppTheme.body(p.textPrimary).copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
          ),
        ),
      ),
    );
  }
}

/// 带单位的数字输入：单位（kg / 元 / 次…）做右内衬灰字，[currencyPrefix] 放 ¥。
class UnitInput extends StatelessWidget {
  const UnitInput({
    super.key,
    required this.controller,
    this.label,
    this.hint,
    this.unit,
    this.currencyPrefix,
    this.helperText,
    this.validator,
    this.textInputAction = TextInputAction.done,
    this.enabled = true,
    this.autofocus = false,
    this.style,
    this.maxLength,
  });

  final TextEditingController controller;
  final String? label;
  final String? hint;
  final String? unit;
  final String? currencyPrefix;
  final String? helperText;
  final FormFieldValidator<String>? validator;
  final TextInputAction textInputAction;
  final bool enabled;
  final bool autofocus;
  final TextStyle? style;
  final int? maxLength;

  static final _numberPattern = RegExp(r'^\d*\.?\d*$');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TextFormField(
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      maxLength: maxLength,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: textInputAction,
      inputFormatters: [
        TextInputFormatter.withFunction(
          (oldValue, newValue) =>
              _numberPattern.hasMatch(newValue.text) ? newValue : oldValue,
        ),
      ],
      validator: validator,
      style: style ??
          AppTheme.body(p.textPrimary).copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        prefixText: currencyPrefix,
        prefixStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: p.textSecondary,
        ),
        suffixText: unit,
        suffixStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: p.textSecondary,
        ),
      ),
    );
  }
}

/// 到期天数徽标：淡染胶囊 + 等宽数字，颜色随深浅主题自适应对比度。
class DueBadge extends StatelessWidget {
  const DueBadge({super.key, required this.daysLeft, this.tone});

  /// 负数 = 已过期。
  final int daysLeft;
  final Color? tone;

  Color _resolveColor(ChongjiPalette p) => daysLeft < 0
      ? p.danger
      : daysLeft == 0
          ? p.danger
          : tone ?? (daysLeft <= 7 ? p.warning : p.success);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = _resolveColor(p);
    final String label;
    if (daysLeft < 0) {
      label = '已过${-daysLeft}天';
    } else if (daysLeft == 0) {
      label = '今天';
    } else {
      label = '$daysLeft天';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: c,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 通用信息行：label + value。
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.icon});

  final String label;
  final String? value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null || v.trim().isEmpty) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: p.textTertiary),
            const SizedBox(width: 10),
          ],
          SizedBox(
            width: 78,
            child: Text(label, style: AppTheme.footnote(p.textSecondary)),
          ),
          Expanded(
            child: Text(v, style: AppTheme.subhead(p.textPrimary)),
          ),
        ],
      ),
    );
  }
}

/// 数字突出展示的小卡片（白瓷片）。
class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.subValue,
    this.subValueColor,
    this.onTap,
    this.accent = false,
  });

  final String label;
  final String value;
  final String? subValue;
  final Color? subValueColor;
  final VoidCallback? onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: AppTheme.label(p.textSecondary)),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: AppTheme.bigNumber(
                    accent ? p.accentText : p.textPrimary,
                    size: 20,
                  ),
                ),
              ),
              if (subValue != null) ...[
                const SizedBox(height: 4),
                Text(
                  subValue!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.caption(subValueColor ?? p.textSecondary)
                      .copyWith(
                    fontWeight: subValueColor == null ? null : FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 场景卡背景装饰折线。
class SparklineBg extends StatelessWidget {
  const SparklineBg({super.key, required this.spots, this.opacity = 0.14});

  final List<FlSpot> spots;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    if (spots.length < 2) return const SizedBox.shrink();
    final minX = spots.first.x;
    var maxX = spots.last.x;
    if (maxX <= minX) maxX = minX + 1;
    final minY = spots.map((s) => s.y).reduce((a, b) => a < b ? a : b);
    final maxY = spots.map((s) => s.y).reduce((a, b) => a > b ? a : b);
    final pad = (maxY - minY).clamp(0.1, 10.0) * 0.35;
    return Opacity(
      opacity: opacity,
      child: LineChart(
        LineChartData(
          minX: minX,
          maxX: maxX,
          minY: minY - pad,
          maxY: maxY + pad,
          gridData: const FlGridData(show: false),
          titlesData: const FlTitlesData(
            topTitles: AxisTitles(),
            rightTitles: AxisTitles(),
            bottomTitles: AxisTitles(),
            leftTitles: AxisTitles(),
          ),
          borderData: FlBorderData(show: false),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              preventCurveOverShooting: true,
              color: Colors.white,
              barWidth: 1.5,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0.35),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全仓统一区块标题：可选柔彩图标徽标 + 标题 + 数量角标 + 右侧动作。
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.badge,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(4, 20, 4, 10),
  });

  final String title;
  final IconData? icon;
  final Color? iconColor;
  final String? badge;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tint = iconColor ?? p.accentText;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 14, color: tint),
            ),
            const SizedBox(width: 8),
          ],
          // 标题 + 角标占满剩余宽度，右侧动作始终贴右边缘。
          Expanded(
            child: Row(
              children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.label(p.textPrimary).copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 0,
              ),
            ),
          ),
          if (badge != null && badge!.isNotEmpty) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                badge!,
                style: AppTheme.captionSm(p.textSecondary).copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 区块标题右侧的文字入口（「全部 ›」），点按区高 40。
class SectionLink extends StatelessWidget {
  const SectionLink(this.label, {super.key, required this.onTap, this.icon});

  final String label;
  final VoidCallback onTap;

  /// 传入时显示在文字左侧（动作型入口，如「新增」），不传则右侧带箭头。
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: p.accentText),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: AppTheme.footnote(p.accentText)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
            if (icon == null) ...[
              const SizedBox(width: 2),
              Icon(PhosphorIconsBold.caretRight, size: 11, color: p.accentText),
            ],
          ],
        ),
      ),
    );
  }
}

/// 打卡圆点：未完成是空心圈、完成后填色出勾，一眼可辨；
/// 视觉 26、实际点按区 40。
class CheckDot extends StatelessWidget {
  const CheckDot({
    super.key,
    required this.checked,
    required this.onTap,
    required this.semanticLabel,
    this.color,
  });

  final bool checked;
  final VoidCallback onTap;
  final String semanticLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tint = color ?? p.success;
    return Semantics(
      label: semanticLabel,
      button: true,
      checked: checked,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.normal,
              curve: Motion.curve,
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: checked ? tint : Colors.transparent,
                border: Border.all(
                  color: checked ? tint : p.textTertiary.withValues(alpha: 0.55),
                  width: 1.6,
                ),
              ),
              child: SpringBuilder(
                value: checked ? 1 : 0,
                spring: Springs.snappy,
                builder: (_, v, __, child) =>
                    Transform.scale(scale: v.clamp(0.0, 1.6), child: child),
                child: const Icon(
                  PhosphorIconsBold.check,
                  size: 14,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 描边小按钮：到期行尾「完成」、饮水「+50」等行内快捷动作，点按区高 40。
class MiniActionButton extends StatelessWidget {
  const MiniActionButton(
    this.label, {
    super.key,
    required this.onTap,
    this.color,
    this.filled = false,
  });

  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.palette.accentText;
    return PressScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 40,
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: filled ? tint.withValues(alpha: 0.13) : null,
                borderRadius: BorderRadius.circular(10),
                border: filled
                    ? null
                    : Border.all(color: tint.withValues(alpha: 0.45)),
              ),
              child: Text(
                label,
                style: AppTheme.footnote(tint).copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 兼容旧名：内部统一委托给 [AppSectionHeader] 视觉语言。
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return AppSectionHeader(title: text, trailing: trailing);
  }
}

/// 分组列表容器：自动在子项之间插入 0.8px 发丝线（clipBehavior 防越界）。
class GroupedCard extends StatelessWidget {
  const GroupedCard({
    super.key,
    required this.children,
    this.dividerIndent = 56,
    this.padding,
  });

  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = [
      for (final c in children)
        if (c is! SizedBox || c.child != null) c,
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding ?? EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 0.8,
                  indent: dividerIndent,
                  endIndent: 16,
                  color: p.divider,
                ),
              items[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 精致数据表格卡片：暖燕麦表头带 + 发丝分隔线 + 等宽数字对齐。
class DataTableCard extends StatelessWidget {
  const DataTableCard({
    super.key,
    required this.headers,
    required this.rows,
    this.alignments,
    this.flexes,
    this.title,
    this.trailing,
  });

  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign>? alignments;
  final List<int>? flexes;
  final String? title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cols = headers.length;
    int flexAt(int i) =>
        (flexes != null && i < flexes!.length && flexes![i] > 0)
            ? flexes![i]
            : 1;
    TextAlign alignAt(int i) =>
        (alignments != null && i < alignments!.length)
            ? alignments![i]
            : TextAlign.start;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null || trailing != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 10),
              child: Row(
                children: [
                  if (title != null)
                    Expanded(
                      child: Text(
                        title!,
                        style: AppTheme.cardTitle(p.textPrimary),
                      ),
                    )
                  else
                    const Spacer(),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
          Container(
            color: p.surfaceAlt,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                for (var i = 0; i < cols; i++)
                  Expanded(
                    flex: flexAt(i),
                    child: Text(
                      headers[i],
                      textAlign: alignAt(i),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.caption(p.textSecondary).copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0)
              Divider(
                height: 1,
                thickness: 0.8,
                indent: 14,
                endIndent: 14,
                color: p.divider,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < cols; i++)
                    Expanded(
                      flex: flexAt(i),
                      child: Padding(
                        padding: EdgeInsets.only(right: i == cols - 1 ? 0 : 8),
                        child: Text(
                          i < rows[r].length ? rows[r][i] : '',
                          textAlign: alignAt(i),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.footnote(p.textPrimary).copyWith(
                            fontWeight: i == cols - 1
                                ? FontWeight.w600
                                : FontWeight.w400,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 滑动胶囊分段控制器：暖沙槽 + 选中项瓷片高亮，支持自适应与等宽两种布局。
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.compact = false,
    this.expand = false,
  });

  final List<({T value, String label, IconData? icon})> items;
  final T value;
  final ValueChanged<T> onChanged;
  final bool compact;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final n = items.length;
    final index = items.indexWhere((e) => e.value == value);
    final row = Row(
      children: [
        for (final item in items)
          Expanded(
            child: _SegmentTile(
              label: item.label,
              icon: item.icon,
              compact: compact,
              selected: item.value == value,
              onTap: () {
                if (item.value == value) return;
                HapticFeedback.selectionClick();
                onChanged(item.value);
              },
            ),
          ),
      ],
    );
    final track = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider, width: 0.8),
      ),
      child: Stack(
        children: [
          if (index >= 0)
            Positioned.fill(
              // 选中底片滑过去，快的时候略微拉长。
              child: SpringBuilder(
                value: index.toDouble(),
                spring: Springs.bouncy,
                builder: (context, v, vel, child) {
                  final stretch = (vel.abs() * 0.03).clamp(0.0, 0.35);
                  return Align(
                    alignment: Alignment(n == 1 ? 0 : -1 + 2 * v / (n - 1), 0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / n,
                      child: Transform.scale(
                        scaleX: 1 + stretch,
                        scaleY: 1 - stretch * 0.3,
                        child: child,
                      ),
                    ),
                  );
                },
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: p.divider, width: 0.7),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          row,
        ],
      ),
    );
    return expand ? track : IntrinsicWidth(child: track);
  }
}

class _SegmentTile extends StatelessWidget {
  const _SegmentTile({
    required this.label,
    required this.icon,
    required this.compact,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool compact;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = selected ? p.accentText : p.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 14,
            vertical: compact ? 6 : 8,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: compact ? 13 : 15, color: color),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12 : 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum StatusBannerTone { info, success, warning, danger, gold }

/// 统一状态提示横幅（提示 / 成功 / 警告 / 报错 / 金色纪念）。
class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.message,
    this.tone = StatusBannerTone.info,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final StatusBannerTone tone;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (Color fg, Color bg, IconData defIcon) = switch (tone) {
      StatusBannerTone.info => (
          p.info,
          p.infoSoft,
          PhosphorIconsDuotone.info,
        ),
      StatusBannerTone.success => (
          p.success,
          p.successSoft,
          PhosphorIconsDuotone.checkCircle,
        ),
      StatusBannerTone.warning => (
          p.warning,
          p.warningSoft,
          PhosphorIconsDuotone.warningCircle,
        ),
      StatusBannerTone.danger => (
          p.danger,
          p.dangerSoft,
          PhosphorIconsDuotone.warning,
        ),
      StatusBannerTone.gold => (
          p.goldText,
          p.goldSoft,
          PhosphorIconsDuotone.sparkle,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.fieldRadius + 2),
        border: Border.all(color: fg.withValues(alpha: 0.28), width: 0.9),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon ?? defIcon, size: 19, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: AppTheme.subhead(p.textPrimary).copyWith(height: 1.4),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  actionLabel!,
                  style: AppTheme.footnote(fg).copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 统一多图选择与预览横向条：支持点击缩略图看大图、移除、拍照/相册添加。
class PhotoPickerStrip extends StatelessWidget {
  const PhotoPickerStrip({
    super.key,
    required this.paths,
    required this.maxCount,
    required this.onPickGallery,
    this.onPickCamera,
    required this.onRemove,
    this.itemSize = 80,
  });

  final List<String> paths;
  final int maxCount;
  final VoidCallback onPickGallery;
  final VoidCallback? onPickCamera;
  final ValueChanged<String> onRemove;
  final double itemSize;

  Future<void> _handleAdd(BuildContext context) async {
    if (onPickCamera == null) {
      onPickGallery();
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(PhosphorIconsDuotone.camera),
              title: const Text('拍一张'),
              onTap: () => Navigator.pop(sheetCtx, 'camera'),
            ),
            ListTile(
              leading: const Icon(PhosphorIconsDuotone.images),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(sheetCtx, 'gallery'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == 'camera') {
      onPickCamera!();
    } else if (choice == 'gallery') {
      onPickGallery();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      height: itemSize + 8,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (var i = 0; i < paths.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Stack(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            PhotoViewer(paths: paths, initialIndex: i),
                      ),
                    ),
                    child: LocalImage(
                      paths[i],
                      size: itemSize,
                      borderRadius: 12,
                    ),
                  ),
                  Positioned(
                    right: 4,
                    top: 4,
                    child: GestureDetector(
                      onTap: () => onRemove(paths[i]),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          PhosphorIconsBold.x,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (paths.length < maxCount)
            InkWell(
              onTap: () => _handleAdd(context),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: itemSize,
                height: itemSize,
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.divider, width: 1),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      PhosphorIconsDuotone.plusCircle,
                      size: 24,
                      color: p.accentText,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '添加照片',
                      style: AppTheme.captionSm(p.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 统一二次确认弹窗（支持危险操作样式与触感反馈）。
Future<bool?> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? content,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
  IconData? icon,
}) {
  return showDialog<bool>(
    context: context,
    builder: (dialogCtx) {
      final p = dialogCtx.palette;
      return AlertDialog(
        icon: icon == null
            ? null
            : Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: destructive ? p.dangerSoft : p.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: destructive ? p.danger : p.accentText,
                ),
              ),
        title: Text(title),
        content: content == null ? null : Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: p.danger,
                    foregroundColor: Colors.white,
                  )
                : null,
            onPressed: () {
              if (destructive) {
                HapticFeedback.mediumImpact();
              } else {
                HapticFeedback.selectionClick();
              }
              Navigator.pop(dialogCtx, true);
            },
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
}

/// 可复用顶部宠物切换胶囊（首页照片上用 `onPhoto: true`，常规页面顶栏用 `onPhoto: false`）。
class PetSwitcherChip extends StatelessWidget {
  const PetSwitcherChip({
    super.key,
    required this.pet,
    required this.pets,
    required this.onSelect,
    this.onAddPet,
    this.onPhoto = false,
    this.photoColor = Colors.white,
  });

  final Pet pet;
  final List<Pet> pets;
  final ValueChanged<String> onSelect;
  final VoidCallback? onAddPet;
  final bool onPhoto;

  /// 照片上的文字颜色；顶栏变成玻璃时会渐变成正文色。
  final Color photoColor;

  void _openPicker(BuildContext context) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text(
                  '切换宠物',
                  style: Theme.of(sheetCtx).textTheme.titleMedium,
                ),
              ),
              for (final item in pets)
                ListTile(
                  leading: PetAvatar(path: item.avatarPath, size: 42),
                  title: Text(
                    item.name,
                    style: AppTheme.cardTitle(p.textPrimary),
                  ),
                  subtitle: Text(
                    '${item.speciesLabel} · ${item.breedLabel}',
                    style: AppTheme.caption(p.textSecondary),
                  ),
                  trailing: item.id == pet.id
                      ? Icon(
                          PhosphorIconsDuotone.checkCircle,
                          color: p.accentText,
                          size: 22,
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    onSelect(item.id);
                  },
                ),
              if (onAddPet != null) ...[
                Divider(height: 1, color: p.divider),
                ListTile(
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      PhosphorIconsDuotone.plus,
                      color: p.accentText,
                    ),
                  ),
                  title: Text(
                    '添加宠物',
                    style: AppTheme.cardTitle(p.accentText),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    onAddPet!();
                  },
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (onPhoto) {
      return GestureDetector(
        onTap: () => _openPicker(context),
        behavior: HitTestBehavior.opaque,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PetAvatar(
              path: pet.avatarPath,
              speciesIcon: PhosphorIconsDuotone.pawPrint,
              size: 32,
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                pet.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.largeTitle(photoColor, size: 20).copyWith(
                  shadows: photoColor.computeLuminance() > 0.7
                      ? AppTheme.bannerShadow
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              PhosphorIconsBold.caretDown,
              color: photoColor.withValues(alpha: 0.8),
              size: 18,
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: () => _openPicker(context),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: p.divider, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PetAvatar(path: pet.avatarPath, size: 26),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(
                pet.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.footnote(p.textPrimary).copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              PhosphorIconsBold.caretDown,
              size: 14,
              color: p.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 骨架屏加载态：暖燕麦/深咖微光脉冲。
final loadingView = _SkeletonView();

class _SkeletonView extends StatefulWidget {
  @override
  State<_SkeletonView> createState() => _SkeletonViewState();
}

class _SkeletonViewState extends State<_SkeletonView>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget bar(double height, {double? width}) => Container(
          height: height,
          width: width,
          decoration: BoxDecoration(
            color: p.surfaceAlt,
            borderRadius: BorderRadius.circular(14),
          ),
        );
    return FadeTransition(
      opacity: Tween(begin: 1.0, end: 0.45).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              bar(72),
              const SizedBox(height: 12),
              bar(20, width: 180),
              const SizedBox(height: 12),
              bar(120),
              const SizedBox(height: 12),
              bar(120),
            ],
          ),
        ),
      ),
    );
  }
}

int _autoToastSerial = 0;

/// 展示 4 秒自动消失的 SnackBar（带递增令牌保护，避免连续弹出时旧定时器误关新提示或撤销条）。
void showAutoToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final token = ++_autoToastSerial;
  final duration = Duration(seconds: actionLabel == null ? 4 : 5);
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: duration,
        action: actionLabel == null
            ? null
            : SnackBarAction(
                label: actionLabel,
                onPressed: onAction ?? () {},
              ),
      ),
    );
  Future.delayed(duration, () {
    if (token == _autoToastSerial && messenger.mounted) {
      messenger.hideCurrentSnackBar();
    }
  });
}

/// AI 生成内容的统一 Markdown 排版。
MarkdownStyleSheet digestMarkdownStyle(BuildContext context) {
  return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
    p: const TextStyle(fontSize: 13.5, height: 1.7),
    strong: const TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
    listBullet: const TextStyle(fontSize: 13.5, height: 1.7),
    blockquoteDecoration: const BoxDecoration(),
    code: const TextStyle(fontSize: 12.5),
    h2: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    h3: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
  );
}

/// WhatsApp 式列表行：头像 + 加粗主标题 + 灰色副标题 + 右侧元信息。
class WhatsAppRow extends StatelessWidget {
  const WhatsAppRow({
    super.key,
    required this.avatar,
    required this.title,
    this.subtitle,
    this.trailing,
    this.meta,
    this.onTap,
    this.onLongPress,
  });

  final Widget avatar;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? meta;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            avatar,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTheme.cardTitle(p.textPrimary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: AppTheme.subhead(p.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (meta != null) ...[
              const SizedBox(width: 8),
              meta!,
            ],
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// 表单返回保护：dirty() 为真（有未保存修改）时，返回需二次确认。
class FormExitGuard extends StatelessWidget {
  const FormExitGuard({super.key, required this.dirty, required this.child});

  final bool Function() dirty;
  final Widget child;

  static String snapshot(Iterable<TextEditingController> ctrls) =>
      ctrls.map((c) => c.text).join('\u0000');

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (!dirty()) {
          Navigator.of(context).pop();
          return;
        }
        final ok = await showConfirmDialog(
          context,
          title: '放弃这次编辑？',
          content: '当前填写的内容还没有保存。',
          confirmLabel: '放弃',
          cancelLabel: '继续编辑',
          destructive: true,
        );
        if (ok == true && context.mounted) Navigator.of(context).pop();
      },
      child: child,
    );
  }
}

/// 提交按钮：loading 时内联转圈，文字保留。
class LoadingButton extends StatelessWidget {
  const LoadingButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.loading = false,
    this.backgroundColor,
  });

  final VoidCallback? onPressed;
  final String label;
  final bool loading;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: backgroundColor,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
        ),
        textStyle: Theme.of(context)
            .textTheme
            .labelLarge
            ?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      onPressed: loading ? null : onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading) ...[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation(Colors.white),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(loading ? '处理中…' : label),
        ],
      ),
    );
  }
}
