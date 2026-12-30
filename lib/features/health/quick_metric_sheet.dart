import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/paw_sheet.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../core/constants/breeds.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';

/// 2 秒极速微记录半屏抽屉：支持游标刻度尺记体重（kg）与九档触诊评体型（BCS），
/// 单手拇指拨动即可完成，支持切宠、选日期、键盘精输与保存后一键撤销。
Future<void> showQuickMetricSheet(
  BuildContext context, {
  bool initialBcs = false,
}) {
  HapticFeedback.lightImpact();
  return showPawSheet<void>(
    context,
    builder: (_) => QuickMetricPanel(initialBcs: initialBcs),
  );
}

/// 体重 / 体型刻度盘，可单独弹出，也可嵌在「记一笔」面板里。
class QuickMetricPanel extends ConsumerStatefulWidget {
  const QuickMetricPanel({super.key, this.initialBcs = false});

  final bool initialBcs;

  @override
  ConsumerState<QuickMetricPanel> createState() => _QuickMetricPanelState();
}

class _QuickMetricPanelState extends ConsumerState<QuickMetricPanel> {
  static const _uuid = Uuid();
  static const double _minKg = 0.2;
  static const double _maxKg = 80.0;

  late int _tab = widget.initialBcs ? 1 : 0; // 0=体重 1=体型BCS
  double _weightKg = 5.0;
  int _bcsScore = 5;
  DateTime _date = DateTime.now();
  bool _initializedForPet = false;
  String? _lastPetId;
  bool _saving = false;

  void _syncWithPet(Pet pet, List<HealthRecord> records) {
    if (_initializedForPet && _lastPetId == pet.id) return;
    _lastPetId = pet.id;
    _initializedForPet = true;

    final latestW = HealthCalculator.latestWeight(records)?.value;
    if (latestW != null && latestW > 0) {
      _weightKg = (latestW * 10).round() / 10.0;
    } else if (pet.targetWeight != null && pet.targetWeight! > 0) {
      _weightKg = (pet.targetWeight! * 10).round() / 10.0;
    } else {
      final breed = findBreed(pet.breed, pet.species);
      if (breed != null) {
        _weightKg = (((breed.minKg + breed.maxKg) / 2) * 10).round() / 10.0;
      } else {
        _weightKg = pet.species == PetSpecies.cat ? 4.2 : 8.5;
      }
    }
    _weightKg = _weightKg.clamp(_minKg, _maxKg);

    final latestBcs = HealthCalculator.latestBcs(records)?.value?.toInt();
    _bcsScore = (latestBcs ?? 5).clamp(1, 9);
  }

  void _nudgeWeight(double delta) {
    final next = ((_weightKg + delta) * 10).round() / 10.0;
    final clamped = next.clamp(_minKg, _maxKg);
    if ((clamped - _weightKg).abs() >= 0.01) {
      HapticFeedback.selectionClick();
      setState(() => _weightKg = clamped);
    }
  }

  Future<void> _promptExactWeight() async {
    final ctl = TextEditingController(text: _weightKg.toStringAsFixed(1));
    final entered = await showDialog<double>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('输入精确体重'),
        content: UnitInput(
          controller: ctl,
          autofocus: true,
          label: '体重',
          unit: 'kg',
          hint: '如 5.25',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(ctl.text.trim());
              Navigator.pop(dCtx, v);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (entered != null && entered >= _minKg && entered <= 120) {
      setState(() => _weightKg = entered);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 20),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() => _date = picked);
    }
  }

  Future<void> _save(Pet pet) async {
    if (_saving) return;
    if (!await ensureWritable(ref, context, pet.id)) return;
    if (!mounted) return;
    setState(() => _saving = true);

    final id = _uuid.v4();
    final now = DateTime.now();
    final type = _tab == 0 ? HealthRecordType.weight : HealthRecordType.bcs;
    final val = _tab == 0
        ? (_weightKg * 100).round() / 100.0
        : _bcsScore.toDouble();

    try {
      await ref.read(healthRepoProvider).upsert(
            HealthRecord(
              id: id,
              petId: pet.id,
              type: type,
              date: DateTime(_date.year, _date.month, _date.day),
              value: val,
              createdAt: now,
              updatedAt: now,
            ),
          );
      try {
        final settings = ref.read(appSettingsProvider);
        await NotificationService.syncPetReminders(
          pet,
          await ref.read(healthRepoProvider).getByPet(pet.id),
          enabled: settings.reminderEnabled,
          daysBefore: settings.reminderDaysBefore,
        );
        await rescheduleDailyDigest(ref.read);
      } catch (_) {}
      autoPushIfNeeded(ref, pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        final repo = ref.read(healthRepoProvider);
        final label = _tab == 0
            ? '已记录 ${pet.name} 体重 ${val.toStringAsFixed(val * 10 == (val * 10).roundToDouble() ? 1 : 2)} kg'
            : '已记录 ${pet.name} 体型 $_bcsScore/9（${bcsBand(_bcsScore)}）';
        Navigator.pop(context);
        showAutoToast(
          context,
          '$label 🐾',
          actionLabel: '撤销',
          onAction: () async {
            await repo.delete(id);
            autoPushIfNeeded(ref, pet.id);
          },
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final pet = ref.watch(currentPetProvider) ?? pets.firstOrNull;

    if (pet == null) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: EmptyView(
            icon: PhosphorIconsDuotone.pawPrint,
            title: '先添加一只宠物吧',
            action: FilledButton(
              onPressed: () {
                Navigator.pop(context);
                context.push('/pet/new');
              },
              child: const Text('添加宠物'),
            ),
          ),
        ),
      );
    }

    final records = ref.watch(currentPetRecordsProvider);
    _syncWithPet(pet, records);

    final prevWeight = HealthCalculator.latestWeight(records)?.value;
    final weightDiff = prevWeight == null ? null : (_weightKg - prevWeight);
    final syntheticRecords = [
      ...records,
      HealthRecord(
        id: '_preview',
        petId: pet.id,
        type: HealthRecordType.weight,
        date: DateTime.now().add(const Duration(seconds: 1)),
        value: _weightKg,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    ];
    final deltaTone = weightDiff == null
        ? DeltaSemanticTone.neutral
        : HealthCalculator.weightDeltaTone(pet, syntheticRecords, weightDiff);
    final deltaColor = switch (deltaTone) {
      DeltaSemanticTone.positive => p.success,
      DeltaSemanticTone.caution => p.warning,
      DeltaSemanticTone.alert => p.danger,
      DeltaSemanticTone.neutral => p.textSecondary,
    };

    final now = DateTime.now();
    final isToday = _date.year == now.year &&
        _date.month == now.month &&
        _date.day == now.day;
    final bcsInfo = kBcsLevels[(_bcsScore - 1).clamp(0, 8)];

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                PetSwitcherChip(
                  pet: pet,
                  pets: pets,
                  onSelect: (id) {
                    ref.read(currentPetIdProvider.notifier).select(id);
                  },
                ),
                const Spacer(),
                InkWell(
                  onTap: _pickDate,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.divider, width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          PhosphorIconsDuotone.calendarBlank,
                          size: 14,
                          color: p.accentText,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isToday
                              ? '今天'
                              : '${_date.month}月${_date.day}日',
                          style: AppTheme.footnote(p.textPrimary).copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () {
                    final extra = _tab == 0 ? 'weight' : 'bcs';
                    Navigator.pop(context);
                    context.push('/health/record/new', extra: extra);
                  },
                  child: const Text('完整表单'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AppSegmentedControl<int>(
              expand: true,
              value: _tab,
              items: const [
                (
                  value: 0,
                  label: '记体重 (kg)',
                  icon: PhosphorIconsDuotone.scales,
                ),
                (
                  value: 1,
                  label: '评体型 (BCS)',
                  icon: PhosphorIconsDuotone.personArmsSpread,
                ),
              ],
              onChanged: (v) => setState(() => _tab = v),
            ),
            const SizedBox(height: 18),
            if (_tab == 0) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _StepCircleBtn(
                    icon: PhosphorIconsBold.minus,
                    onTap: () => _nudgeWeight(-0.1),
                  ),
                  const SizedBox(width: 18),
                  GestureDetector(
                    onTap: _promptExactWeight,
                    child: Column(
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            RollingNumber(
                              _weightKg.toStringAsFixed(
                                (_weightKg * 10 - (_weightKg * 10).round())
                                            .abs() <
                                        0.001
                                    ? 1
                                    : 2,
                              ),
                              style: AppTheme.displayNumber(
                                p.textPrimary,
                                size: 54,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'kg',
                              style: AppTheme.title(p.textSecondary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '点数字可手输精确值',
                          style: AppTheme.captionSm(p.textTertiary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 18),
                  _StepCircleBtn(
                    icon: PhosphorIconsBold.plus,
                    onTap: () => _nudgeWeight(0.1),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (prevWeight != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: deltaColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    weightDiff!.abs() < 0.01
                        ? '与上次 ${prevWeight.toStringAsFixed(1)} kg 持平'
                        : '上次 ${prevWeight.toStringAsFixed(1)} kg · '
                            '${weightDiff >= 0 ? '+' : ''}${weightDiff.toStringAsFixed(1)} kg',
                    style: AppTheme.captionSm(deltaColor).copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              _TactileWeightRuler(
                value: _weightKg,
                min: _minKg,
                max: _maxKg,
                onChanged: (v) => setState(() => _weightKg = v),
              ),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '$_bcsScore',
                    style: AppTheme.displayNumber(p.accentText, size: 46),
                  ),
                  Text(
                    ' / 9 · ${bcsInfo.band}',
                    style: AppTheme.title(p.textPrimary),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.divider, width: 0.8),
                ),
                child: Text(
                  bcsInfo.description,
                  textAlign: TextAlign.center,
                  style: AppTheme.subhead(p.textSecondary),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (var s = 1; s <= 9; s++) ...[
                    if (s > 1) const SizedBox(width: 5),
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _bcsScore = s);
                        },
                        child: AnimatedContainer(
                          duration: Motion.fast,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _bcsScore == s
                                ? (s == 5
                                    ? p.success
                                    : (s <= 2 || s >= 8)
                                        ? p.danger
                                        : p.accent)
                                : p.surfaceAlt,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: _bcsScore == s
                                  ? Colors.transparent
                                  : p.divider,
                            ),
                          ),
                          child: Text(
                            '$s',
                            style: AppTheme.bigNumber(
                              _bcsScore == s ? Colors.white : p.textPrimary,
                              size: 15,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: PressScale(
                child: LoadingButton(
                  loading: _saving,
                  label: _tab == 0 ? '保存体重' : '保存体型评分',
                  onPressed: () => _save(pet),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepCircleBtn extends StatelessWidget {
  const _StepCircleBtn({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PressScale(
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: p.surfaceAlt,
            shape: BoxShape.circle,
            border: Border.all(color: p.divider, width: 0.9),
          ),
          child: Icon(icon, size: 16, color: p.textPrimary),
        ),
      ),
    );
  }
}

/// 拟物水平游标刻度尺：每格 0.1kg，跟手、带惯性，停下时吸附到整格。
class _TactileWeightRuler extends StatefulWidget {
  const _TactileWeightRuler({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  State<_TactileWeightRuler> createState() => _TactileWeightRulerState();
}

class _TactileWeightRulerState extends State<_TactileWeightRuler>
    with SingleTickerProviderStateMixin {
  static const double _pxPerTenth = 10.0;

  /// 指针所在位置，单位 0.1kg。保留小数，慢慢拖也不会丢位移。
  late final SpringValue _pos = SpringValue(
    vsync: this,
    value: widget.value * 10,
    spring: SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: 110,
      ratio: 1,
    ),
  )..addListener(_emit);

  /// 由手势（含惯性）驱动时才向外报数；手输或加减按钮只移动刻度。
  bool _byHand = false;
  late int _last = (widget.value * 10).round();

  void _emit() {
    if (!_byHand) return;
    final lo = (widget.min * 10).round();
    final hi = (widget.max * 10).round();
    final n = _pos.value.round().clamp(lo, hi);
    if (n == _last) return;
    _last = n;
    HapticFeedback.selectionClick();
    widget.onChanged(n / 10);
  }

  @override
  void didUpdateWidget(_TactileWeightRuler old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    if (_byHand && (widget.value * 10).round() == _last) return;
    _byHand = false;
    _last = (widget.value * 10).round();
    _pos.to(widget.value * 10, jump: reduceMotion(context));
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _byHand = true,
      onHorizontalDragUpdate: (d) => _pos.follow(
        (_pos.value - d.delta.dx / _pxPerTenth)
            .clamp(widget.min * 10 - 4, widget.max * 10 + 4),
      ),
      onHorizontalDragEnd: (d) {
        final v = -(d.primaryVelocity ?? 0) / _pxPerTenth;
        _pos.to(
          (_pos.value + v * 0.19)
              .roundToDouble()
              .clamp(widget.min * 10, widget.max * 10),
          velocity: v,
          jump: reduceMotion(context),
        );
      },
      child: Container(
        height: 68,
        width: double.infinity,
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.divider, width: 0.9),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size(double.infinity, 68),
              painter: _RulerPainter(
                position: _pos,
                min: widget.min,
                max: widget.max,
                tickColor: p.textTertiary.withValues(alpha: 0.45),
                majorColor: p.textSecondary,
                labelStyle: AppTheme.captionSm(p.textSecondary).copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            // 中央陶釉橙读数指针。
            IgnorePointer(
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  width: 3,
                  height: 36,
                  decoration: BoxDecoration(
                    color: p.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.position,
    required this.min,
    required this.max,
    required this.tickColor,
    required this.majorColor,
    required this.labelStyle,
  }) : super(repaint: position);

  final Animation<double> position;
  final double min;
  final double max;
  final Color tickColor;
  final Color majorColor;
  final TextStyle labelStyle;

  static const double _pxPerTenth = 10.0;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    final centerTenth = position.value;
    final halfVisibleTenths = (centerX / _pxPerTenth).ceil() + 2;
    final minTenth = math.max((min * 10).round(), (centerTenth - halfVisibleTenths).floor());
    final maxTenth = math.min((max * 10).round(), (centerTenth + halfVisibleTenths).ceil());

    final minorPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    final majorPaint = Paint()
      ..color = majorColor
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    for (var t = minTenth; t <= maxTenth; t++) {
      final x = centerX + (t - centerTenth) * _pxPerTenth;
      final isWhole = t % 10 == 0;
      final isHalf = t % 5 == 0 && !isWhole;
      final h = isWhole ? 26.0 : (isHalf ? 18.0 : 11.0);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, h),
        isWhole ? majorPaint : minorPaint,
      );
      if (isWhole) {
        final tp = TextPainter(
          text: TextSpan(text: '${t ~/ 10}', style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 42));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) =>
      old.position != position || old.majorColor != majorColor;
}
