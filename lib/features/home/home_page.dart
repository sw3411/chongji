import 'dart:io' as io;
import 'dart:ui' show ImageFilter;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../core/constants/breeds.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/care_alerts.dart';
import '../../domain/services/diet_calculator.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import '../diet/diet_page.dart' show dietPlansProvider;
import '../health/quick_metric_sheet.dart';
import '../timeline/memory_flashback.dart';
import '../timeline/moment_hero.dart';
import 'home_hero.dart';

/// 首页：黄金比例宠物照片英雄区（液态玻璃数据托盘 + 视差轮播，无图自动折叠紧凑名片）+
/// 4 格快捷 Bento 工具栏 + 聚合今日照护驾驶舱（喂食/饮水/用药一体打卡）+ 回忆卡 + AI 洞察 + 到期提醒 + 最近时刻。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with SingleTickerProviderStateMixin {
  final _scrollCtrl = ScrollController();

  /// 托盘里体重数字的位置，顶栏据此把数字接过去。
  final _trayAnchor = ValueNotifier<Offset?>(null);
  SpringValue? _heroH;

  static const _pullTrigger = 84.0;
  bool _armed = false;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _trayAnchor.dispose();
    _heroH?.dispose();
    super.dispose();
  }

  /// 下拉过线后松手才同步；没松手前可以推回去取消。
  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical || n is! ScrollUpdateNotification) {
      return false;
    }
    final over = n.metrics.pixels < -_pullTrigger;
    if (n.dragDetails != null) {
      if (over && !_armed) HapticFeedback.mediumImpact();
      _armed = over;
    } else if (_armed) {
      _armed = false;
      manualSyncCurrentPet(ref, context);
    }
    return false;
  }

  SpringValue _heroHeight(double target) {
    final h = _heroH ??= SpringValue(
      vsync: this,
      value: target,
      spring: Springs.smooth,
    );
    if (h.target != target) h.to(target, jump: reduceMotion(context));
    return h;
  }

  @override
  Widget build(BuildContext context) {
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];

    if (pets.isEmpty) {
      return Scaffold(
        body: _AmbientHeader(
          child: Column(
            children: [
              SizedBox(height: MediaQuery.paddingOf(context).top + 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  const SyncButton(),
                  IconButton(
                    tooltip: '设置',
                    icon: const Icon(PhosphorIconsDuotone.gear),
                    onPressed: () => context.push('/settings'),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    // 给悬浮导航栏让位。
                    padding: const EdgeInsets.only(bottom: 88),
                    child: EmptyView(
                  icon: PhosphorIconsDuotone.pawPrint,
                  title: '欢迎来到宠迹',
                  subtitle: '添加第一只宠物，开始记录它的健康、饮食与生活瞬间',
                  action: Column(
                    children: [
                      FilledButton.icon(
                        onPressed: () => context.push('/pet/new'),
                        icon: const Icon(PhosphorIconsDuotone.plus),
                        label: const Text('添加宠物'),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        '以前用过宠迹？',
                        style: AppTheme.footnote(
                          context.palette.textSecondary,
                        ),
                      ),
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          TextButton(
                            onPressed: () => context.push('/settings/account'),
                            child: const Text('登录账号'),
                          ),
                          TextButton(
                            onPressed: () => context.push('/settings/backup'),
                            child: const Text('恢复备份'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final p = context.palette;
    final pet = ref.watch(currentPetProvider) ?? pets.first;
    final records = ref.watch(currentPetRecordsProvider);
    final moments =
        ref.watch(allMomentsProvider).valueOrNull ?? const <Moment>[];
    final petMoments = moments.where((m) => m.petId == pet.id).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final flashbacks = findMemoryFlashbacks(petMoments);
    final dues = buildDueItems(pet, records);
    final weight = HealthCalculator.latestWeight(records);
    final bcs = HealthCalculator.latestBcs(records);
    final weightChange = HealthCalculator.weightChange(records, 30);
    final deltaTone = weightChange == null
        ? DeltaSemanticTone.neutral
        : HealthCalculator.weightDeltaTone(pet, records, weightChange.$1);
    final nextDue = dues.isEmpty
        ? null
        : dues.reduce((a, b) => a.daysLeft <= b.daysLeft ? a : b);

    final images = [
      for (final m in petMoments)
        for (final path in m.imagePaths)
          if (ImageStore.exists(path)) path,
    ].take(30).toList();
    if (images.isEmpty &&
        pet.avatarPath != null &&
        ImageStore.exists(pet.avatarPath!)) {
      images.add(pet.avatarPath!);
    }
    final media = MediaQuery.of(context);
    final heroH = _heroHeight(
      images.isEmpty
          ? media.padding.top + 236
          : (media.size.height * 0.5).clamp(340.0, 464.0),
    );

    return Scaffold(
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ListView(
          controller: _scrollCtrl,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: EdgeInsets.zero,
          children: [
            _HeroSection(
              scrollController: _scrollCtrl,
              height: heroH,
              trayAnchor: _trayAnchor,
              pullTrigger: _pullTrigger,
              pet: pet,
              images: images,
              weight: weight?.value,
              weightDelta: weightChange?.$1,
              weightDeltaTone: deltaTone,
              bcs: bcs?.value?.toInt(),
              nextDue: nextDue,
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: _QuickBentoBar(),
            ),
            _TodayCareCard(pet: pet, records: records),
            for (final alert
                in ref.watch(careAlertsProvider(pet.id)).valueOrNull ??
                    const <CareAlert>[])
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: StatusBanner(
                  message: alert.message,
                  tone: StatusBannerTone.warning,
                ),
              ),
            if (flashbacks.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: _FlashbackBanner(moment: flashbacks.first),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: _InsightCard(pet: pet, records: records),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppSectionHeader(
                    title: '到期提醒',
                    icon: PhosphorIconsDuotone.bellRinging,
                    iconColor: p.accentText,
                    badge: dues.isEmpty ? null : '${dues.length}',
                    trailing: dues.isEmpty
                        ? null
                        : SectionLink('全部', onTap: () => context.go('/health')),
                  ),
                  if (dues.isEmpty)
                    _MiniCard(
                      icon: PhosphorIconsDuotone.sealCheck,
                      iconColor: p.success,
                      text: '近期没有疫苗 / 驱虫 / 生日到期，一切都在计划中',
                    )
                  else
                    _DueGroup(
                      dues: dues.take(3).toList(),
                      pet: pet,
                      records: records,
                    ),
                ],
              ),
            ),
            if (petMoments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppSectionHeader(
                      title: '最近时刻',
                      icon: PhosphorIconsDuotone.camera,
                      iconColor: p.goldText,
                      badge: '${petMoments.length}',
                      trailing: SectionLink('全部', onTap: () => context.go('/timeline')),
                    ),
                    SizedBox(
                      height: 176 + 20 * (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0.0, 2.0),
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: petMoments.take(10).length,
                        separatorBuilder: (_, __) => const SizedBox(width: 12),
                        itemBuilder: (context, index) =>
                            _MomentCard(moment: petMoments[index]),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 116),
          ],
            ),
          ),
          HomeTopBar(
            scroll: _scrollCtrl,
            heroHeight: heroH,
            trayAnchor: _trayAnchor,
            weightText: weight?.value?.toStringAsFixed(1),
            pet: pet,
            pets: pets,
            onSelectPet: (id) =>
                ref.read(currentPetIdProvider.notifier).select(id),
            onAddPet: () => context.push('/pet/new'),
            onAi: () => context.push('/ai/chat'),
            onSettings: () => context.push('/settings'),
          ),
        ],
      ),
    );
  }
}

/// 照片英雄区：视差大图 + 问候 + 底部液态玻璃核心指标托盘。
class _HeroSection extends StatelessWidget {
  const _HeroSection({
    required this.pet,
    required this.scrollController,
    required this.height,
    required this.trayAnchor,
    required this.pullTrigger,
    required this.images,
    this.weight,
    this.weightDelta,
    this.weightDeltaTone = DeltaSemanticTone.neutral,
    this.bcs,
    this.nextDue,
  });

  final Pet pet;
  final List<String> images;
  final ScrollController scrollController;
  final Animation<double> height;
  final ValueNotifier<Offset?> trayAnchor;
  final double pullTrigger;
  final double? weight;
  final double? weightDelta;
  final DeltaSemanticTone weightDeltaTone;
  final int? bcs;
  final DueItem? nextDue;

  double get _offset =>
      scrollController.hasClients ? scrollController.offset : 0;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final statusTop = MediaQuery.paddingOf(context).top;
    final hasPhoto = images.isNotEmpty;
    final fallback = LinearGradient(
      colors: dark ? AppTheme.sceneGradientDark : AppTheme.sceneGradientLight,
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );

    return AnimatedBuilder(
      animation: height,
      builder: (context, child) =>
          SizedBox(height: height.value, child: child),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ClipRect(
              clipper: const HeroBottomClipper(),
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  CircleReveal(
                    id: pet.id,
                    center: Offset(32, statusTop + homeBarHeight / 2),
                    // 等第一张照片解码好再铺开，避免先闪一下底色。
                    ready: () => images.isEmpty
                        ? Future<void>.value()
                        : precacheImage(
                            HeroPhotos.provider(
                              context,
                              images.first,
                              height.value,
                            ),
                            context,
                            onError: (_, __) {},
                          ),
                    child: HeroPhotos(
                      images: images,
                      fallback: fallback,
                      scroll: scrollController,
                    ),
                  ),
                  // 上下暗纱：顶栏、问候与托盘在任何照片上都读得清；下拉时一起拉长。
                  AnimatedBuilder(
                    animation: scrollController,
                    builder: (context, child) => Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      top: math.min(0, _offset),
                      child: child!,
                    ),
                    child: const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0x78000000),
                              Color(0x26000000),
                              Color(0x0F000000),
                              Color(0x78000000),
                            ],
                            stops: [0, 0.3, 0.5, 1],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 问候：上滑或下拉时淡出，不和顶栏打架。
          Positioned(
            top: statusTop + homeBarHeight + 2,
            left: 24,
            right: 24,
            child: AnimatedBuilder(
              animation: scrollController,
              builder: (context, child) => Opacity(
                opacity: (1 - _offset.abs() / 110).clamp(0.0, 1.0),
                child: child,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Greeting(pet: pet, onPhoto: true),
                  if (!hasPhoto)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: PressScale(
                        child: GestureDetector(
                          onTap: () => context.push('/moment/new'),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.26),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  PhosphorIconsDuotone.cameraPlus,
                                  size: 15,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '拍一张生活照，当它的封面',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.footnote(Colors.white)
                                        .copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 下拉提示：过线后图标转正，松手即同步。
          Positioned(
            top: statusTop + homeBarHeight - 2,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: scrollController,
                builder: (context, _) {
                  final pull = math.max(0.0, -_offset);
                  if (pull < 8) return const SizedBox.shrink();
                  final k = (pull / pullTrigger).clamp(0.0, 1.0);
                  return Opacity(
                    opacity: k,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.42),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Transform.rotate(
                              angle: k * math.pi * 1.5,
                              child: const Icon(
                                PhosphorIconsBold.arrowsClockwise,
                                size: 16,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              k >= 1 ? '松手同步' : '下拉同步',
                              style: AppTheme.footnote(Colors.white)
                                  .copyWith(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 14,
            child: _HeroGlassTray(
              trayAnchor: trayAnchor,
              weight: weight,
              weightDelta: weightDelta,
              weightDeltaTone: weightDeltaTone,
              bcs: bcs,
              nextDue: nextDue,
              onWeightTap: () => showQuickMetricSheet(context),
              onBcsTap: () => showQuickMetricSheet(context, initialBcs: true),
              onDueTap: () => context.go('/health'),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroGlassTray extends StatelessWidget {
  const _HeroGlassTray({
    required this.trayAnchor,
    required this.weight,
    required this.weightDelta,
    this.weightDeltaTone = DeltaSemanticTone.neutral,
    required this.bcs,
    required this.nextDue,
    required this.onWeightTap,
    required this.onBcsTap,
    required this.onDueTap,
  });

  final ValueNotifier<Offset?> trayAnchor;
  final double? weight;
  final double? weightDelta;
  final DeltaSemanticTone weightDeltaTone;
  final int? bcs;
  final DueItem? nextDue;
  final VoidCallback onWeightTap;
  final VoidCallback onBcsTap;
  final VoidCallback onDueTap;

  @override
  Widget build(BuildContext context) {
    final delta = weightDelta;
    final (Color deltaBg, Color deltaFg) = switch (weightDeltaTone) {
      DeltaSemanticTone.positive => (
          const Color(0x455FA382),
          const Color(0xFFB9F5D8),
        ),
      DeltaSemanticTone.caution => (
          const Color(0x45E5B35A),
          const Color(0xFFFFE5B0),
        ),
      DeltaSemanticTone.alert => (
          const Color(0x4CE0625B),
          const Color(0xFFFFC7C4),
        ),
      DeltaSemanticTone.neutral => (
          Colors.white.withValues(alpha: 0.16),
          Colors.white,
        ),
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.34),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.22),
              width: 0.9,
            ),
          ),
          child: Row(
            children: [
              // 当前体重（宽一档，带 Manrope 大数字与目标导向着色变化）
              Expanded(
                flex: 12,
                child: GestureDetector(
                  onTap: onWeightTap,
                  behavior: HitTestBehavior.opaque,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              '体重',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.8,
                                color: Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                          ),
                          if (delta != null && delta.abs() >= 0.05) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: deltaBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: deltaFg,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      // 有体重时这里只占位，真正的数字由顶栏那一层画，滚动时才能飞过去。
                      if (weight == null)
                        Text(
                          '去记一次',
                          maxLines: 1,
                          style: AppTheme.cardTitle(Colors.white)
                              .copyWith(height: 2),
                        )
                      else
                        _TrayAnchor(
                          anchor: trayAnchor,
                          child: Opacity(
                            opacity: 0,
                            alwaysIncludeSemantics: true,
                            child: WeightNumber(
                              text: weight!.toStringAsFixed(1),
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _trayDivider(),
              // 体型 BCS
              Expanded(
                flex: 8,
                child: GestureDetector(
                  onTap: onBcsTap,
                  behavior: HitTestBehavior.opaque,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        '体型',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.78),
                        ),
                      ),
                      const SizedBox(height: 8),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          bcs == null ? '未评估' : '$bcs/9',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _trayDivider(),
              // 下次到期
              Expanded(
                flex: 11,
                child: GestureDetector(
                  onTap: onDueTap,
                  behavior: HitTestBehavior.opaque,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '下次到期',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.78),
                        ),
                      ),
                      const SizedBox(height: 5),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                        nextDue == null
                            ? '近期无'
                            : nextDue!.daysLeft < 0
                                ? '已过 ${-nextDue!.daysLeft} 天'
                                : nextDue!.daysLeft == 0
                                    ? '就是今天'
                                    : '${nextDue!.daysLeft} 天后',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: (nextDue?.daysLeft ?? 1) <= 0
                              ? const Color(0xFFFFC7C4)
                              : Colors.white,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      ),
                      if (nextDue != null)
                        Text(
                          nextDue!.title.replaceAll('到期', ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.3,
                            color: Colors.white.withValues(alpha: 0.82),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _trayDivider() => Container(
        width: 1,
        height: 36,
        margin: const EdgeInsets.symmetric(horizontal: 10),
        color: Colors.white.withValues(alpha: 0.20),
      );
}

/// 汇报子组件相对大图底边的位置；大图高度变化时不需要重新量。
class _TrayAnchor extends StatefulWidget {
  const _TrayAnchor({required this.anchor, required this.child});

  final ValueNotifier<Offset?> anchor;
  final Widget child;

  @override
  State<_TrayAnchor> createState() => _TrayAnchorState();
}

class _TrayAnchorState extends State<_TrayAnchor> {
  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    // 托盘固定贴着大图底边：用托盘自身的底边 + 外边距换算。
    final tray = context.findAncestorWidgetOfExactType<_HeroGlassTray>();
    if (tray == null) return;
    RenderBox? trayBox;
    context.visitAncestorElements((e) {
      if (e.widget == tray) {
        trayBox = e.findRenderObject() as RenderBox?;
        return false;
      }
      return true;
    });
    final t = trayBox;
    if (t == null || !t.hasSize) return;
    final o = box.localToGlobal(Offset.zero, ancestor: t);
    final next = Offset(o.dx + 16, t.size.height - o.dy + 14);
    if (widget.anchor.value != next) widget.anchor.value = next;
  }

  @override
  Widget build(BuildContext context) {
    // 字号或屏幕尺寸变化都会重建到这里。
    MediaQuery.textScalerOf(context);
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return widget.child;
  }
}

/// 4 格快捷 Bento 工具条：消费账本 / 健康日历 / 就诊健康卡 / AI 速记。
class _QuickBentoBar extends ConsumerWidget {
  const _QuickBentoBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final pet = ref.watch(currentPetProvider);

    final items = [
      (
        icon: PhosphorIconsDuotone.wallet,
        label: '消费账本',
        color: p.accentText,
        bg: p.accentSoft,
        onTap: () => context.push('/expenses'),
      ),
      (
        icon: PhosphorIconsDuotone.calendarBlank,
        label: '健康日历',
        color: p.success,
        bg: p.successSoft,
        onTap: () => context.push('/calendar'),
      ),
      (
        icon: PhosphorIconsDuotone.fileText,
        label: '就诊卡',
        color: p.goldText,
        bg: p.goldSoft,
        onTap: () {
          if (pet != null) context.push('/health/vetcard', extra: pet);
        },
      ),
      (
        icon: PhosphorIconsDuotone.sparkle,
        label: 'AI 速记',
        color: p.info,
        bg: p.infoSoft,
        onTap: () => context.push('/ai/quick-add'),
      ),
    ];

    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: PressScale(
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    items[i].onTap();
                  },
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: items[i].bg,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            items[i].icon,
                            size: 19,
                            color: items[i].color,
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            items[i].label,
                            maxLines: 1,
                            style: AppTheme.footnote(p.textPrimary).copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 去年今日金色回忆横幅。
class _FlashbackBanner extends StatelessWidget {
  const _FlashbackBanner({required this.moment});

  final Moment moment;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final yearsAgo = DateTime.now().year - moment.date.year;
    final thumb = moment.imagePaths.firstOrNull;
    return PressScale(
      child: InkWell(
        onTap: () => context.push('/moment/${moment.id}/detail'),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.goldSoft,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(
              color: p.gold.withValues(alpha: 0.35),
              width: 0.9,
            ),
          ),
          child: Row(
            children: [
              if (thumb != null && ImageStore.exists(thumb))
                LocalImage(thumb, size: 52, borderRadius: 12)
              else
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: p.gold.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    PhosphorIconsDuotone.sparkle,
                    color: p.goldText,
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          PhosphorIconsDuotone.clockCounterClockwise,
                          size: 13,
                          color: p.goldText,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$yearsAgo 年前的今天',
                          style: AppTheme.captionSm(p.goldText).copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      moment.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.cardTitle(p.textPrimary),
                    ),
                  ],
                ),
              ),
              Icon(
                PhosphorIconsBold.caretRight,
                size: 18,
                color: p.goldText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 今日照护 Bento 驾驶舱（聚合今日喂食打卡 + 饮水进度 + 进行中用药打卡）。
class _TodayCareCard extends ConsumerWidget {
  const _TodayCareCard({required this.pet, required this.records});

  final Pet pet;
  final List<HealthRecord> records;

  Future<void> _addWater(
    BuildContext context,
    WidgetRef ref,
    int ml,
    DateTime day,
  ) async {
    HapticFeedback.selectionClick();
    if (!await ensureWritable(ref, context, pet.id)) return;
    final notifier = ref.read(dailyCareProvider.notifier);
    await notifier.addWater(pet.id, ml, day);
    autoPushIfNeeded(ref, pet.id);
    if (!context.mounted) return;
    showAutoToast(
      context,
      '饮水 +$ml ml',
      actionLabel: '撤销',
      onAction: () async {
        await notifier.addWater(pet.id, -ml, day);
        if (context.mounted) autoPushIfNeeded(ref, pet.id);
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final plans =
        ref.watch(dietPlansProvider(pet.id)).valueOrNull ?? const <MealPlan>[];
    final todayPlan = DietCalculator.effectivePlan(plans, today);
    final careMap = ref.watch(dailyCareProvider);
    final care =
        careMap[DailyCareNotifier.entryKey(pet.id, today)] ??
            const DailyCareDay();

    final medPlans =
        (ref.watch(medicationPlansProvider(pet.id)).valueOrNull ??
                const <MedicationPlan>[])
            .where((x) => x.isOngoing)
            .toList();
    final medLogs =
        ref.watch(medLogsProvider(pet.id)).valueOrNull ??
        const <String, Set<int>>{};

    final latestWeight = HealthCalculator.latestWeight(records)?.value;
    final breed = findBreed(pet.breed, pet.species);
    final refWeight =
        latestWeight ?? (breed == null ? null : (breed.minKg + breed.maxKg) / 2);
    final targetWater = todayPlan?.waterMl ??
        (refWeight == null ? null : DietCalculator.waterMl(refWeight, pet.species));

    if (todayPlan == null && targetWater == null && medPlans.isEmpty) {
      return const SizedBox.shrink();
    }

    final waterStyle = AppTheme.footnote(p.textPrimary).copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final meals = todayPlan?.meals ?? const [];
    final waterGoal = targetWater?.round() ?? 0;
    final waterProgress =
        waterGoal <= 0 ? 0.0 : (care.waterMl / waterGoal).clamp(0.0, 1.0);

    final mealsDone = care.checkedMeals.where((i) => i < meals.length).length;
    final medTotal = medPlans.fold<int>(0, (s, x) => s + x.timesPerDay);
    final medDone = medPlans.fold<int>(
      0,
      (s, x) => s + (medLogs[x.id]?.length ?? 0).clamp(0, x.timesPerDay),
    );
    final totalTasks = meals.length + medTotal + (waterGoal > 0 ? 1 : 0);
    final doneTasks =
        mealsDone + medDone + (waterGoal > 0 && waterProgress >= 1.0 ? 1 : 0);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 20, 0, 10),
            child: Row(
              children: [
                if (totalTasks > 0) ...[
                  CareRing(
                    done: doneTasks,
                    total: totalTasks,
                    scopeId: '${pet.id}-$today',
                  ),
                  const SizedBox(width: 9),
                ],
                Text('今日照护', style: AppTheme.cardTitle(p.textPrimary)),
                if (totalTasks > 0) ...[
                  const SizedBox(width: 7),
                  RollingNumber(
                    '$doneTasks/$totalTasks',
                    style: AppTheme.footnote(p.textSecondary)
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
                const Spacer(),
                SectionLink('饮食计划', onTap: () => context.go('/diet')),
              ],
            ),
          ),
          if (totalTasks > 0 && doneTasks >= totalTasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: StatusBanner(
                message: '今天的照护都完成啦，${pet.name}一定很开心',
                tone: StatusBannerTone.success,
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (meals.isNotEmpty) ...[
                    Row(
                      children: [
                        Icon(
                          PhosphorIconsDuotone.bowlFood,
                          size: 15,
                          color: p.accentText,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '今日喂食',
                          style: AppTheme.footnote(p.textSecondary)
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '$mealsDone/${meals.length} 餐',
                          style: AppTheme.captionSm(
                            mealsDone >= meals.length && meals.isNotEmpty
                                ? p.success
                                : p.textSecondary,
                          ).copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < meals.length; i++)
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                        child: _MealCheckRow(
                          time: meals[i].time,
                          name: meals[i].name,
                          checked: care.checkedMeals.contains(i),
                          meta: care.mealNoteOf(i),
                          onTap: () async {
                            HapticFeedback.selectionClick();
                            if (!await ensureWritable(ref, context, pet.id)) {
                              return;
                            }
                            await ref
                                .read(dailyCareProvider.notifier)
                                .toggleMeal(pet.id, i, today);
                            autoPushIfNeeded(ref, pet.id);
                          },
                        ),
                      ),
                    if (waterGoal > 0 || medPlans.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Divider(height: 1, color: p.divider),
                      const SizedBox(height: 12),
                    ],
                  ],
                  if (waterGoal > 0) ...[
                    Row(
                      children: [
                        Icon(PhosphorIconsDuotone.drop, size: 15, color: p.info),
                        const SizedBox(width: 5),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              children: [
                                Text('饮水 ', style: waterStyle),
                                RollingNumber(
                                  '${care.waterMl}',
                                  style: waterStyle,
                                ),
                                Text(
                                  ' / $waterGoal ml'
                                  '${care.updatedBy.isEmpty ? '' : ' · ${care.updatedBy}'}',
                                  style: waterStyle,
                                ),
                              ],
                            ),
                          ),
                        ),
                        for (final ml in const [50, 100]) ...[
                          const SizedBox(width: 6),
                          MiniActionButton(
                            '+$ml',
                            color: p.info,
                            filled: true,
                            onTap: () => _addWater(context, ref, ml, today),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    LiquidBar(
                      value: waterProgress,
                      background: p.surfaceAlt,
                      colors: waterProgress >= 1.0
                          ? [p.success.withValues(alpha: 0.7), p.success]
                          : [p.info.withValues(alpha: 0.6), p.info],
                    ),
                    if (medPlans.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Divider(height: 1, color: p.divider),
                      const SizedBox(height: 12),
                    ],
                  ],
                  if (medPlans.isNotEmpty) ...[
                    Row(
                      children: [
                        Icon(
                          PhosphorIconsDuotone.pill,
                          size: 15,
                          color: p.goldText,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '今日用药',
                          style: AppTheme.footnote(p.textSecondary)
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '$medDone/$medTotal 次',
                          style: AppTheme.captionSm(
                            medDone >= medTotal ? p.success : p.goldText,
                          ).copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (var idx = 0; idx < medPlans.length; idx++) ...[
                      if (idx > 0) const SizedBox(height: 8),
                      Builder(
                        builder: (context) {
                          final plan = medPlans[idx];
                          final takenSet =
                              medLogs[plan.id] ?? const <int>{};
                          return Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${plan.name}${plan.dose.isEmpty ? '' : ' · ${plan.dose}'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.subhead(p.textPrimary)
                                          .copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (plan.slotTimesLabel.isNotEmpty)
                                      Text(
                                        plan.slotTimesLabel,
                                        style: AppTheme.captionSm(
                                          p.textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              for (var slot = 0;
                                  slot < plan.timesPerDay;
                                  slot++)
                                CheckDot(
                                  checked: takenSet.contains(slot),
                                  color: p.gold,
                                  semanticLabel:
                                      '${plan.name} 第${slot + 1}次用药',
                                    onTap: () async {
                                      HapticFeedback.selectionClick();
                                      if (!await ensureWritable(
                                        ref,
                                        context,
                                        pet.id,
                                      )) {
                                        return;
                                      }
                                      final wasTaken = takenSet.contains(slot);
                                      if (wasTaken) {
                                        await ref
                                            .read(medicationRepoProvider)
                                            .untake(plan.id, slot);
                                      } else {
                                        await ref
                                            .read(medicationRepoProvider)
                                            .take(plan.id, slot);
                                      }
                                      ref.invalidate(medLogsProvider(pet.id));
                                      autoPushIfNeeded(ref, pet.id);
                                      if (!wasTaken && context.mounted) {
                                        showAutoToast(
                                          context,
                                          '已打卡 ${plan.name}（第 ${slot + 1} 次）',
                                          actionLabel: '撤销',
                                          onAction: () async {
                                            await ref
                                                .read(medicationRepoProvider)
                                                .untake(plan.id, slot);
                                            ref.invalidate(
                                              medLogsProvider(pet.id),
                                            );
                                            autoPushIfNeeded(ref, pet.id);
                                          },
                                        );
                                      }
                                    },
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一餐一行：点哪里，颜色就从哪里铺开。
class _MealCheckRow extends StatelessWidget {
  const _MealCheckRow({
    required this.time,
    required this.name,
    required this.checked,
    required this.onTap,
    this.meta,
  });

  final String time;
  final String name;
  final bool checked;
  final VoidCallback onTap;
  final String? meta;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      checked: checked,
      child: InkFill(
        filled: checked,
        onTap: onTap,
        radius: 15,
        // 白字压在渐变上，取较深的两档保证读得清。
        fill: const LinearGradient(
          colors: [AppTheme.terracotta, AppTheme.brandTerracotta],
        ),
        builder: (context, t) {
          final fg = Color.lerp(p.textPrimary, Colors.white, t)!;
          return Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            child: Row(
              children: [
                CustomPaint(
                  size: const Size.square(22),
                  painter: _CheckPainter(t, fg),
                ),
                const SizedBox(width: 10),
                if (time.isNotEmpty) ...[
                  Text(
                    time,
                    style: AppTheme.footnote(fg).copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.subhead(fg)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (meta != null && meta!.isNotEmpty)
                  Flexible(
                    child: Text(
                      meta!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.captionSm(fg.withValues(alpha: 0.85)),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 圆圈里的对勾，随进度一笔画出来。
class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t, this.color);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.drawCircle(
      Offset(r, r),
      r - 1.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..color = color.withValues(alpha: 0.4 + 0.5 * t),
    );
    final k = ((t - 0.25) / 0.75).clamp(0.0, 1.0);
    if (k == 0) return;
    final path = Path()
      ..moveTo(size.width * 0.29, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.67)
      ..lineTo(size.width * 0.71, size.height * 0.37);
    final m = path.computeMetrics().first;
    canvas.drawPath(
      m.extractPath(0, m.length * k),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t || old.color != color;
}

/// 环境光头部：极淡暖光渐变过渡进画布。
class _AmbientHeader extends StatelessWidget {
  const _AmbientHeader({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: dark
              ? AppTheme.headerGradientDark
              : AppTheme.headerGradientLight,
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.3],
        ),
      ),
      child: child,
    );
  }
}

/// 问候语：时段问候 + 日期 + 宠物年龄。
class _Greeting extends StatelessWidget {
  const _Greeting({required this.pet, this.onPhoto = false});

  final Pet pet;
  final bool onPhoto;

  static String helloNow() {
    final h = DateTime.now().hour;
    return switch (h) {
      < 6 => '夜深了',
      < 11 => '早上好呀',
      < 14 => '中午好呀',
      < 18 => '下午好呀',
      _ => '晚上好呀',
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subColor = onPhoto ? Colors.white.withValues(alpha: 0.90) : p.textSecondary;
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final tail = pet.birthday == null
        ? ''
        : '\n${pet.name} ${HealthCalculator.ageText(pet.birthday)}啦';
    return Text(
      '${helloNow()}，${now.month}月${now.day}日 星期${weekdays[now.weekday - 1]}$tail',
      style: AppTheme.subhead(subColor).copyWith(
        shadows: onPhoto ? AppTheme.bannerShadow : null,
      ),
    );
  }
}

/// 轻提示小卡（白瓷片）。
class _MiniCard extends StatelessWidget {
  const _MiniCard({
    required this.icon,
    required this.text,
    this.iconColor,
  });

  final IconData icon;
  final String text;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, size: 18, color: iconColor ?? p.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: AppTheme.subhead(p.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 横向时刻卡：圆角照片 + 标题。
class _MomentCard extends StatelessWidget {
  const _MomentCard({required this.moment});

  final Moment moment;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = momentTypeColor(moment.type, p);
    final hasPhoto = moment.imagePaths.isNotEmpty &&
        ImageStore.exists(moment.imagePaths.first);
    return PressScale(
      child: InkWell(
        onTap: () => context.push('/moment/${moment.id}/detail'),
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 122,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 118,
                width: double.infinity,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: color.withValues(alpha: 0.16),
                  border: Border.all(color: p.divider, width: 0.6),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasPhoto
                    ? MomentHero(
                        id: moment.id,
                        radius: 16,
                        child: Image.file(
                          io.File(moment.imagePaths.first),
                          fit: BoxFit.cover,
                          width: double.infinity,
                          height: double.infinity,
                          cacheHeight:
                              (118 * MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                          errorBuilder: (_, __, ___) =>
                              _coverPlaceholder(color),
                        ),
                      )
                    : _coverPlaceholder(color),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 7, 2, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      moment.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.footnote(p.textPrimary).copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${moment.date.month}/${moment.date.day} · ${moment.type.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.captionSm(p.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _coverPlaceholder(Color color) => Center(
        child: Icon(
          PhosphorIconsDuotone.image,
          size: 24,
          color: color.withValues(alpha: 0.65),
        ),
      );
}

/// 到期提醒组：统一使用 GroupedCard。
class _DueGroup extends ConsumerWidget {
  const _DueGroup({
    required this.dues,
    required this.pet,
    required this.records,
  });

  final List<DueItem> dues;
  final Pet pet;
  final List<HealthRecord> records;

  static const _completable = {'vaccine', 'dewormIn', 'dewormOut'};

  static const _kindIcon = <String, IconData>{
    'birthday': PhosphorIconsDuotone.cake,
    'adoption': PhosphorIconsDuotone.houseLine,
    'vaccine': PhosphorIconsDuotone.syringe,
    'dewormIn': PhosphorIconsDuotone.shieldCheck,
    'dewormOut': PhosphorIconsDuotone.shieldCheck,
    'weight': PhosphorIconsDuotone.barbell,
    'bcs': PhosphorIconsDuotone.pawPrint,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GroupedCard(
      dividerIndent: 60,
      children: [
        for (final due in dues) _dueRow(context, ref, due),
      ],
    );
  }

  Widget _dueRow(BuildContext context, WidgetRef ref, DueItem due) {
    final p = context.palette;
    final icon = _kindIcon[due.kind] ?? PhosphorIconsDuotone.clock;
    final canComplete = _completable.contains(due.kind);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: p.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Icon(icon, size: 19, color: p.accentText),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(due.title, style: AppTheme.cardTitle(p.textPrimary)),
                const SizedBox(height: 1),
                Text(
                  '${due.date.month}月${due.date.day}日',
                  style: AppTheme.captionSm(p.textSecondary).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          DueBadge(daysLeft: due.daysLeft),
          if (canComplete) ...[
            const SizedBox(width: 8),
            MiniActionButton(
              '完成',
              onTap: () => _confirmComplete(context, ref, due),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmComplete(
    BuildContext context,
    WidgetRef ref,
    DueItem due,
  ) async {
    final type = HealthRecordType.fromName(due.kind);
    final lastSame = [...records]..sort((a, b) => b.date.compareTo(a.date));
    final last = lastSame.where((r) => r.type == type).firstOrNull;
    final cycle = last?.cycleDays;
    final next = DateTime.now().add(Duration(days: cycle ?? 0));
    final nextText = cycle == null ? '' : '\n下次提醒：${next.month}月${next.day}日';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '今天完成「${due.title}」？',
                  style: AppTheme.title(p.textPrimary),
                ),
                const SizedBox(height: 8),
                Text(
                  '会记一条今天的记录${cycle == null ? '' : '，周期沿用每 $cycle 天'}$nextText',
                  style: AppTheme.subhead(p.textSecondary),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(sheetCtx, true),
                    child: const Text('记为今天已完成'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetCtx, false),
                    child: const Text('取消'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (ok != true || !context.mounted) return;
    if (!await ensureWritable(ref, context, pet.id)) return;
    final now = DateTime.now();
    final createdId = const Uuid().v4();
    await ref.read(healthRepoProvider).upsert(
          HealthRecord(
            id: createdId,
            petId: pet.id,
            type: type,
            date: DateTime(now.year, now.month, now.day),
            cycleDays: cycle,
            createdAt: now,
            updatedAt: now,
          ),
        );
    try {
      final petFresh = await ref.read(petRepoProvider).getById(pet.id);
      if (petFresh != null) {
        await NotificationService.syncPetReminders(
          petFresh,
          await ref.read(healthRepoProvider).getByPet(pet.id),
          enabled: ref.read(appSettingsProvider).reminderEnabled,
          daysBefore: ref.read(appSettingsProvider).reminderDaysBefore,
        );
      }
      await rescheduleDailyDigest(ref.read);
    } catch (_) {}
    autoPushIfNeeded(ref, pet.id);
    if (context.mounted) {
      HapticFeedback.mediumImpact();
      showAutoToast(
        context,
        cycle == null ? '已记录 🐾' : '已记录，下次 ${next.month}月${next.day}日 🐾',
        actionLabel: '撤销',
        onAction: () async {
          await ref.read(healthRepoProvider).delete(createdId);
          autoPushIfNeeded(ref, pet.id);
        },
      );
    }
  }
}

/// 首页 AI 综合判断卡：统一白瓷片容器 + 暖陶点缀 + 一键进入对话追问。
class _InsightCard extends ConsumerStatefulWidget {
  const _InsightCard({required this.pet, required this.records});

  final Pet pet;
  final List<HealthRecord> records;

  @override
  ConsumerState<_InsightCard> createState() => _InsightCardState();
}

class _InsightCardState extends ConsumerState<_InsightCard> {
  static const _cacheKey = 'homeInsight';
  String? _text;
  DateTime? _at;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  @override
  void didUpdateWidget(covariant _InsightCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pet.id != widget.pet.id) {
      _text = null;
      _at = null;
      _error = null;
      _loadCache();
    }
  }

  Future<void> _loadCache() async {
    final json = await ref.read(settingsRepoProvider).getJson(_cacheKey);
    if (json == null || !mounted) return;
    if (json['petId'] != widget.pet.id) return;
    setState(() {
      _text = json['text'] as String?;
      _at = json['at'] == null ? null : DateTime.tryParse(json['at'] as String);
    });
  }

  Future<void> _saveCache(String text) async {
    await ref.read(settingsRepoProvider).setJson(_cacheKey, {
      'text': text,
      'at': DateTime.now().toIso8601String(),
      'petId': widget.pet.id,
    });
  }

  Future<void> _generate() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dues = buildDueItems(widget.pet, widget.records);
      final text = await ref
          .read(aiServiceProvider)
          .homeInsight(widget.pet, widget.records, dues);
      await _saveCache(text);
      if (mounted) {
        setState(() {
          _text = text;
          _at = DateTime.now();
        });
      }
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '生成失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _updatedLabel() {
    final at = _at;
    if (at == null) return '已更新';
    final now = DateTime.now();
    return at.month == now.month && at.day == now.day
        ? '今天更新'
        : '${at.month}/${at.day} 更新';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final aiReady = ref.watch(aiConfigProvider).isReady;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!aiReady)
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      PhosphorIconsDuotone.sparkle,
                      size: 16,
                      color: p.accentText,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '配置 AI 后，可根据体重、症状与到期给出专属建议',
                      style: AppTheme.footnote(p.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () => context.push('/settings/ai'),
                    child: const Text('去配置'),
                  ),
                ],
              )
            else if (_loading && _text == null)
              Row(
                children: [
                  SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.accentText,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('AI 正在分析近期情况…', style: AppTheme.subhead(p.textSecondary)),
                ],
              )
            else if (_error != null && _text == null)
              StatusBanner(
                message: _error!,
                tone: StatusBannerTone.danger,
                actionLabel: '重试',
                onAction: _generate,
              )
            else if (_text != null) ...[
              MarkdownBody(
                data: _text!,
                styleSheet: digestMarkdownStyle(context),
                selectable: true,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    PhosphorIconsDuotone.sparkle,
                    size: 13,
                    color: p.accentText,
                  ),
                  const SizedBox(width: 4),
                  Text(_updatedLabel(), style: AppTheme.captionSm(p.textTertiary)),
                  const Spacer(),
                  InkWell(
                    onTap: () => context.push('/ai/chat'),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      child: Text(
                        '继续问 AI',
                        style: AppTheme.captionSm(p.accentText)
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (_loading)
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.accentText,
                      ),
                    )
                  else
                    InkWell(
                      onTap: _generate,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              PhosphorIconsDuotone.arrowClockwise,
                              size: 13,
                              color: p.accentText,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '更新',
                              style: AppTheme.captionSm(p.accentText)
                                  .copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ] else
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      PhosphorIconsDuotone.sparkle,
                      size: 16,
                      color: p.accentText,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '让 AI 结合近期情况给出判断与建议',
                      style: AppTheme.subhead(p.textSecondary),
                    ),
                  ),
                  TextButton(
                    onPressed: () => context.push('/ai/chat'),
                    child: const Text('对话'),
                  ),
                  PressScale(
                    child: InkWell(
                      onTap: _generate,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '生成',
                          style: AppTheme.footnote(p.accentText)
                              .copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (_error != null && _text != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '（刷新失败：$_error）',
                  style: AppTheme.captionSm(p.danger),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
