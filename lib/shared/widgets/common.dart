import 'package:fl_chart/fl_chart.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app/theme.dart';
import '../../domain/models/enums.dart';

/// Tab 页统一骨架：环境光渐变头部 + 大标题 + 动作区。
/// 五个底部 Tab 共用同一头部节奏（与首页问候头一致）。
/// 页面骨架：环境光渐变头 + 大标题。
/// 滚动感知顶栏：内容上滚时标题区渐现液态玻璃条（iOS 大标题坍缩
/// 的材质版——玻璃浮现 + 底缘发丝线，静止在顶部时完全透明）。
class PageScaffold extends StatefulWidget {
  const PageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.floatingActionButton,
  });

  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? floatingActionButton;

  @override
  State<PageScaffold> createState() => _PageScaffoldState();
}

class _PageScaffoldState extends State<PageScaffold> {
  double _glass = 0; // 0=透明，1=全玻璃

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: dark ? AppTheme.darkBg : AppTheme.lightBg,
      floatingActionButton: widget.floatingActionButton,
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
            Stack(
              children: [
                // 玻璃浮层：叠在标题行 z 序之下、覆盖标题行整高。
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRect(
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(
                            sigmaX: 18, sigmaY: 18),
                        child: Opacity(
                          opacity: _glass,
                          child: Container(
                            decoration: BoxDecoration(
                              color: (dark
                                      ? AppTheme.darkBg
                                      : AppTheme.lightBg)
                                  .withValues(alpha: 0.72),
                              border: Border(
                                bottom: BorderSide(
                                  color: context.palette.divider
                                      .withValues(
                                          alpha: 0.9),
                                  width: 0.8,
                                ),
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
                  child: AnimatedContainer(
                    duration: Motion.fast,
                    curve: Motion.curve,
                    padding: EdgeInsets.fromLTRB(
                        20, 10 - 4 * _glass, 8, 6 - 2 * _glass),
                    child: Row(
                      children: [
                        Expanded(
                          child: AnimatedDefaultTextStyle(
                            duration: Motion.fast,
                            curve: Motion.curve,
                            style: AppTheme.largeTitle(
                                context.palette.textPrimary,
                                size: 20 - 4 * _glass),
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        ...?widget.actions,
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (n) {
                  final t =
                      (n.metrics.pixels / 80).clamp(0.0, 1.0);
                  if ((t - _glass).abs() > 0.01) {
                    setState(() => _glass = t);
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

/// 表单底部常驻保存栏：悬浮瓷片 + 全宽按钮（长表单保存不随滚动消失）。
/// 星巴克式签名按压：按下 scale 0.95，松开回弹（150ms easeOut）。
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.scale = 0.95});

  final Widget child;
  final double scale;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1.0,
        duration: Motion.fast,
        // 按下快速收（easeOut）；释放带一点过冲回弹（easeOutBack），
        // M3 Expressive 弹簧手感的轻量实现。
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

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
    return SafeArea(
      // 8px 底部安全区：贴底更近，悬浮感交给极轻投影而不是留白。
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: context.palette.surface,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: 0.06)
                : AppTheme.hairline(dark),
          ),
          // 悬浮瓷片：唯一允许落在表单区的投影，宽度 16/位移 4 已到"有而无感"。
          boxShadow: AppTheme.softShadow(
            dark ? const Color(0x33000000) : const Color(0x0F3D2E26),
          ),
        ),
        child: PressScale(
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
              ),
              textStyle: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: onPressed,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) ...[
                  SizedBox(
                    width: 17,
                    height: 17,
                    // 圈必须是 onPrimary：默认 primary 落在主色底上＝看不见。
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation(
                        Theme.of(context).colorScheme.onPrimary,
                      ),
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

/// 空状态占位。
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
            // v8：柔彩图标芯片替代裸描边图标
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: p.accentSoft.withValues(alpha: 0.45),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 32, color: p.accentText),
            ),
            const SizedBox(height: 16),
            Text(title, style: AppTheme.cardTitle(p.textPrimary)),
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

/// 类型徽标：低饱和色 + 图标 + 文本，不只依赖颜色。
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
          horizontal: compact ? 6 : 8, vertical: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 12 : 14, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: compact ? 11 : 12,
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// 健康记录类型的徽标配色（低饱和家族，杜绝彩虹感）。
Color recordTypeColor(HealthRecordType type) => switch (type) {
      HealthRecordType.weight => AppTheme.green,
      HealthRecordType.bcs => AppTheme.green,
      HealthRecordType.vaccine => AppTheme.sage,
      HealthRecordType.dewormIn => AppTheme.mauve,
      HealthRecordType.dewormOut => AppTheme.mauve,
      HealthRecordType.vetVisit => AppTheme.rose,
      HealthRecordType.medication => AppTheme.ochre,
      HealthRecordType.surgery => AppTheme.rose,
      HealthRecordType.symptom => AppTheme.ochre,
      HealthRecordType.other => AppTheme.inkSecondary,
    };

/// 时刻类型的徽标配色。
Color momentTypeColor(MomentType type) => switch (type) {
      // 仪式时刻（生日/到家/纪念日）统一金色（v8：金色=奖励感）。
      MomentType.birthday => AppTheme.gold,
      MomentType.adoption => AppTheme.gold,
      MomentType.anniversary => AppTheme.gold,
      MomentType.outing => AppTheme.sage,
      MomentType.grooming => AppTheme.steel,
      MomentType.custom => AppTheme.taupe,
    };

/// 消费分类徽标配色。
Color expenseCategoryColor(ExpenseCategory c) => switch (c) {
      ExpenseCategory.food => AppTheme.sage,
      ExpenseCategory.treats => AppTheme.mauve,
      ExpenseCategory.medical => AppTheme.rose,
      ExpenseCategory.grooming => AppTheme.steel,
      ExpenseCategory.toys => AppTheme.ochre,
      ExpenseCategory.supplies => AppTheme.taupe,
      ExpenseCategory.insurance => AppTheme.olive,
      ExpenseCategory.other => AppTheme.inkSecondary,
    };

/// 各类记录的展示图标（日历/列表共用）。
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

/// 强视觉选择芯片（表单选项专用，全仓复用；API 保持兼容）：
/// - 选中：同色淡染底 + 1.2px 同色描边 + 同色实心字，**无投影**（投影在
///   浅色底上会把芯片压脏，层级交给底色与描边）
/// - 未选中：与输入框同一层片底 + 发丝线，读起来像"可点的空位"
/// 高度只给最小 34：textScaler 放大时靠 Wrap 换行、绝不裁字。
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
    final base = color ?? Theme.of(context).colorScheme.primary;
    final fg = selected ? base : context.palette.textPrimary;
    return PressScale(
      child: InkWell(
        onTap: onSelected == null ? null : () => onSelected!(true),
        borderRadius: BorderRadius.circular(AppTheme.chipRadius),
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.curve,
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? base.withValues(alpha: dark ? 0.22 : 0.11)
                : AppTheme.fieldFill(dark),
            borderRadius: BorderRadius.circular(AppTheme.chipRadius),
            border: Border.all(
              color: selected
                  ? base.withValues(alpha: 0.45)
                  : AppTheme.hairline(dark),
              width: selected ? 1.2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 5),
              ],
              if (selected) ...[
                Icon(PhosphorIconsDuotone.check, size: 15, color: fg),
                const SizedBox(width: 3),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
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
    final base =
        color ?? context.palette.textSecondary;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 9, vertical: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: base.withValues(alpha: 0.10),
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

/// 表单分区卡：白卡 + 左上角彩色小标题，让每个选项模块之间有明确视觉分隔。
/// [subtitle] 可选：把「（可选）/用途/怎么填」这类说明从标题里挪出来，
/// 标题只留名词，层级更像"章节"而不是"一句话"。
class FormSection extends StatelessWidget {
  const FormSection({
    super.key,
    required this.label,
    this.subtitle,
    required this.child,
  });

  final String label;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 3px 竖条微渐变（主色 → 透明）：分区身份，细到不喧宾夺主。
                Container(
                  width: 3,
                  height: 15,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [cs.primary, cs.primary.withValues(alpha: 0.35)],
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: AppTheme.label(cs.onSurfaceVariant).copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 5),
              // 左缩进 11 = 竖条 3 + 间距 8，与标题文字左缘对齐。
              Padding(
                padding: const EdgeInsets.only(left: 11),
                child: Text(
                  subtitle!,
                  style: AppTheme.footnote(
                    cs.onSurfaceVariant,
                  ).copyWith(fontSize: 12.5),
                ),
              ),
            ],
            const SizedBox(height: 13),
            child,
          ],
        ),
      ),
    );
  }
}

/// 表单日期字段：视觉与输入框完全相同（同一片底/发丝线/14 圆角/浮动标签），
/// 点整行弹系统日期选择器；日期用等宽数字，逐位不跳动。
/// 只负责"选中一个日期"，不参与校验——页面传 [onChanged] 自己 setState。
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

  /// 可选范围：默认 30 年前 ~ 今天（生日/纪念日/记录日都落在里面）。
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String? helperText;

  /// 传入后在已选状态下显示清除钮（未选时显示日历图标）。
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
          // 始终让标签浮起：下方有"未填写/日期"这行内容，标签留在框内会打架。
          isEmpty: false,
          decoration: InputDecoration(
            labelText: label,
            helperText: helperText,
            enabled: enabled,
            suffixIcon: d != null && onClear != null
                // 清除钮收到 40×40：默认 48 会把日期行顶得比其他行高。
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
                    color: p.textTertiary.withValues(alpha: 0.75),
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

/// 带单位的数字输入：单位（kg / 元 / 次…）做右内衬灰字，[currencyPrefix]
/// 可放 ¥ 在数字前。键盘固定小数数字键盘；只放行"数字 + 一个小数点"，
/// 防手滑粘贴进脏字符（校验仍由页面 validator 负责，逻辑不在这里）。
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
  });

  final TextEditingController controller;
  final String? label;
  final String? hint;

  /// 右侧单位灰字，如 `kg`、`元`、`次`。
  final String? unit;

  /// 左侧货币符号，如 `¥`。
  final String? currencyPrefix;
  final String? helperText;
  final FormFieldValidator<String>? validator;
  final TextInputAction textInputAction;
  final bool enabled;
  final bool autofocus;
  final TextStyle? style;

  /// 只允许空串 / 整数 / 小数（不含负号，本项目的体重金额都不为负）。
  static final _numberPattern = RegExp(r'^\d*\.?\d*$');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TextFormField(
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: textInputAction,
      inputFormatters: [
        TextInputFormatter.withFunction(
          (oldValue, newValue) =>
              _numberPattern.hasMatch(newValue.text) ? newValue : oldValue,
        ),
      ],
      validator: validator,
      style:
          style ??
          AppTheme.body(p.textPrimary).copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        // 单位走 prefixText/suffixText（行内排版，紧跟数字）：不用 icon 位，
        // 避免 40px 图标槽把数字右推、也避免空态时单位忽隐忽现。
        prefixText: currencyPrefix,
        prefixStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: p.textTertiary,
        ),
        suffixText: unit,
        suffixStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: p.textTertiary,
        ),
      ),
    );
  }
}

/// 到期天数徽标：淡染胶囊 + 等宽数字，颜色只表达紧急程度。
class DueBadge extends StatelessWidget {
  const DueBadge({super.key, required this.daysLeft, this.tone});

  /// 负数 = 已过期。
  final int daysLeft;
  final Color? tone;

  Color get _color => daysLeft < 0
      ? AppTheme.warnRed
      : daysLeft == 0
          ? AppTheme.warnRed
          : tone ??
              (daysLeft <= 7 ? AppTheme.warnAmber : AppTheme.okGreen);

  @override
  Widget build(BuildContext context) {
    final c = _color;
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
        color: c.withValues(alpha: 0.12),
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

/// 通用信息行：label(13 灰) + value(14)。
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.icon});

  final String label;
  final String? value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null || v.trim().isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: cs.outline),
            const SizedBox(width: 10),
          ],
          SizedBox(
            width: 76,
            child: Text(label, style: AppTheme.footnote(cs.onSurfaceVariant)),
          ),
          Expanded(child: Text(v, style: AppTheme.subhead(cs.onSurface))),
        ],
      ),
    );
  }
}

/// 数字突出展示的小卡片（白瓷片，大数字默认墨色）。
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

  /// 副文案颜色（涨红跌绿等语义色）。
  final Color? subValueColor;
  final VoidCallback? onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: AppTheme.label(cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: AppTheme.bigNumber(
                    accent ? cs.primary : cs.onSurface,
                    size: 20,
                  ),
                ),
              ),
              if (subValue != null) ...[
                const SizedBox(height: 4),
                Text(
                  subValue!,
                  style: AppTheme.caption(
                          subValueColor ?? cs.onSurfaceVariant)
                      .copyWith(fontWeight: subValueColor == null ? null : FontWeight.w600),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 场景卡背景装饰折线：无轴无网格无交互的白色 sparkline，
/// 铺在渐变大卡底部当纹理（首页/健康页共用）。
class SparklineBg extends StatelessWidget {
  const SparklineBg({super.key, required this.spots, this.opacity = 0.14});

  final List<FlSpot> spots;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    if (spots.length < 2) return const SizedBox.shrink();
    final minX = spots.first.x;
    var maxX = spots.last.x;
    if (maxX <= minX) maxX = minX + 1; // 同日两条记录时避免零宽。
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

/// 区块标题。
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: AppTheme.label(
                  Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 骨架屏加载态：灰块脉冲（替代转圈，更产品化）。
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final block = dark
        ? Colors.white.withValues(alpha: 0.05)
        : const Color(0xFFEDEAE3);
    Widget bar(double height, {double? width}) => Container(
          height: height,
          width: width,
          decoration: BoxDecoration(
            color: block,
            borderRadius: BorderRadius.circular(10),
          ),
        );
    return FadeTransition(
      opacity: Tween(begin: 1.0, end: 0.45)
          .animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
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

/// 展示 4 秒自动消失的 SnackBar。
void showAutoToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 4),
      action: actionLabel == null
          ? null
          : SnackBarAction(
              label: actionLabel,
              onPressed: onAction ?? () {},
            ),
    ));
  Future.delayed(const Duration(seconds: 4), () {
    messenger.hideCurrentSnackBar();
  });
}

/// AI 生成内容的统一 Markdown 排版：
/// - **加粗** → 强调色关键数字（尺寸克制，与正文协调不割裂）
/// - 正文 13.5/1.7，标题 15
MarkdownStyleSheet digestMarkdownStyle(BuildContext context) {
  return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
    p: const TextStyle(fontSize: 13.5, height: 1.7),
    strong: const TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
    listBullet: const TextStyle(fontSize: 13.5, height: 1.7),
    // 引用/代码块不带底色（融入画布，避免独立的灰底色带）。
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
    final cs = Theme.of(context).colorScheme;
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
                  Text(title,
                      style: AppTheme.cardTitle(cs.onSurface),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: AppTheme.subhead(cs.onSurfaceVariant),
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
/// 各表单在 load 完成后拍快照，返回时对比。
class FormExitGuard extends StatelessWidget {
  const FormExitGuard({super.key, required this.dirty, required this.child});

  final bool Function() dirty;
  final Widget child;

  /// 控制器文本快照（load 完成时拍、返回时比）。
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
        final ok = await showDialog<bool>(
          context: context,
          builder: (dialogCtx) => AlertDialog(
            title: const Text('放弃这次编辑？'),
            content: const Text('当前填写的内容还没有保存。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: const Text('继续编辑'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.warnRed),
                onPressed: () => Navigator.pop(dialogCtx, true),
                child: const Text('放弃'),
              ),
            ],
          ),
        );
        if (ok == true && context.mounted) Navigator.of(context).pop();
      },
      child: child,
    );
  }
}


/// 提交按钮：loading 时内联转圈（替代连点禁用的裸状态），文字保留。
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
    final cs = Theme.of(context).colorScheme;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: backgroundColor,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
        ),
        textStyle: const TextStyle(
            fontSize: 15, fontWeight: FontWeight.w600),
      ),
      onPressed: loading ? null : onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading) ...[
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor:
                    AlwaysStoppedAnimation(cs.onPrimary),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(label),
        ],
      ),
    );
  }
}
