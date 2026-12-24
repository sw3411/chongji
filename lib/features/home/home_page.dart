import 'dart:async';
import 'dart:io' as io;
import 'dart:ui' show ImageFilter;
import 'dart:ui' as ui;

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
import '../../domain/services/diet_calculator.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import '../diet/diet_page.dart' show dietPlansProvider;
import '../health/quick_metric_sheet.dart';
import '../timeline/memory_flashback.dart';

/// 首页：黄金比例宠物照片英雄区（液态玻璃数据托盘 + 视差轮播，无图自动折叠紧凑名片）+
/// 4 格快捷 Bento 工具栏 + 聚合今日照护驾驶舱（喂食/饮水/用药一体打卡）+ 回忆卡 + AI 洞察 + 到期提醒 + 最近时刻。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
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
              const Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [SyncButton()],
              ),
              Expanded(
                child: EmptyView(
                  icon: PhosphorIconsDuotone.pawPrint,
                  title: '欢迎来到宠迹',
                  subtitle: '添加第一只宠物，开始记录它的健康、饮食与生活瞬间',
                  action: FilledButton.icon(
                    onPressed: () => context.push('/pet/new'),
                    icon: const Icon(PhosphorIconsDuotone.plus),
                    label: const Text('添加宠物'),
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

    return Scaffold(
      body: RefreshIndicator.adaptive(
        onRefresh: () => manualSyncCurrentPet(ref, context),
        child: ListView(
          controller: _scrollCtrl,
          padding: EdgeInsets.zero,
          children: [
            _HeroSection(
              scrollController: _scrollCtrl,
              pet: pet,
              pets: pets,
              images: [
                for (final m in petMoments)
                  for (final path in m.imagePaths)
                    if (ImageStore.exists(path)) path,
              ].take(30).toList(),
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
            if (HealthCalculator.weightAlert(records) case final alertText?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: StatusBanner(
                  message: alertText,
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
                        : InkWell(
                            onTap: () => context.go('/health'),
                            borderRadius: BorderRadius.circular(10),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              child: Text(
                                '全部 →',
                                style: AppTheme.footnote(p.accentText)
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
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
                      trailing: InkWell(
                        onTap: () => context.go('/timeline'),
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          child: Text(
                            '全部 →',
                            style: AppTheme.footnote(p.accentText)
                                .copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 152,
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
            const SizedBox(height: 108),
          ],
        ),
      ),
    );
  }
}

/// 照片英雄区：轮播 + 视差 + 顶部宠物切换/AI入口 + 底部液态玻璃核心指标托盘（无图自动折叠紧凑名片）。
class _HeroSection extends ConsumerStatefulWidget {
  const _HeroSection({
    required this.pet,
    this.scrollController,
    required this.pets,
    required this.images,
    this.weight,
    this.weightDelta,
    this.weightDeltaTone = DeltaSemanticTone.neutral,
    this.bcs,
    this.nextDue,
  });

  final Pet pet;
  final List<Pet> pets;
  final List<String> images;
  final ScrollController? scrollController;
  final double? weight;
  final double? weightDelta;
  final DeltaSemanticTone weightDeltaTone;
  final int? bcs;
  final DueItem? nextDue;

  @override
  ConsumerState<_HeroSection> createState() => _HeroSectionState();
}

class _HeroSectionState extends ConsumerState<_HeroSection> {
  static final _aspectCache = <String, double>{};
  double? _aspect;

  static const _carouselInterval = Duration(seconds: 8);
  PageController? _pageController;
  Timer? _timer;
  int _page = 0;

  int get _pageCount => widget.images.isNotEmpty
      ? widget.images.length
      : (widget.pet.avatarPath != null ? 1 : 0);
  bool get _carouselActive => _pageCount > 1;

  void _ensureCarousel(int pageCount) {
    if (pageCount > 1 && _pageController == null) {
      _pageController = PageController();
      _startTimer();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    if (!_carouselActive) return;
    _timer = Timer.periodic(_carouselInterval, (_) {
      if (!mounted ||
          _pageController == null ||
          !_pageController!.hasClients) {
        return;
      }
      final next = (_page + 1) % _pageCount;
      if (next == 0) {
        _pageController!.jumpToPage(0);
        setState(() => _page = 0);
      } else {
        _pageController!
            .animateToPage(
              next,
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted) setState(() => _page = next);
            });
      }
    });
  }

  void _onPageChanged(int i) {
    setState(() => _page = i);
    _startTimer();
  }

  @override
  void initState() {
    super.initState();
    _loadAspect();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _ensureCarousel(_pageCount);
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant _HeroSection old) {
    super.didUpdateWidget(old);
    if (old.pet.avatarPath != widget.pet.avatarPath) {
      _aspect = null;
      _loadAspect();
    }
    if (old.pet.id != widget.pet.id) {
      _page = 0;
      _pageController?.jumpToPage(0);
    }
    _ensureCarousel(_pageCount);
    if (!_carouselActive && _timer != null) {
      _timer?.cancel();
      _timer = null;
      _pageController?.dispose();
      _pageController = null;
      _page = 0;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pageController?.dispose();
    super.dispose();
  }

  Future<void> _loadAspect() async {
    final path = widget.pet.avatarPath;
    if (path == null) return;
    final cached = _aspectCache[path];
    if (cached != null) {
      if (mounted) setState(() => _aspect = cached);
      return;
    }
    try {
      final bytes = await io.File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      _aspectCache[path] = image.height / image.width;
      image.dispose();
      if (mounted && widget.pet.avatarPath == path) {
        setState(() => _aspect = _aspectCache[path]);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final statusTop = MediaQuery.paddingOf(context).top;
    final screenH = MediaQuery.sizeOf(context).height;
    final screenW = MediaQuery.sizeOf(context).width;
    final pet = widget.pet;
    final hasAvatar =
        pet.avatarPath != null && ImageStore.exists(pet.avatarPath!);
    final hasPhotoContent = widget.images.isNotEmpty || hasAvatar;
    final fallback = LinearGradient(
      colors: dark ? AppTheme.sceneGradientDark : AppTheme.sceneGradientLight,
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );

    final targetH = hasPhotoContent
        ? (screenH * 0.49).clamp(336.0, 464.0)
        : (statusTop + 224.0);
    final photoH = hasPhotoContent && hasAvatar && _aspect != null
        ? (screenW * _aspect!).clamp(targetH * 0.92, screenH * 0.55)
        : targetH;
    final hasParallax = widget.images.isNotEmpty;
    final maxShift = photoH * 0.16;
    final photoLayerH = hasParallax ? photoH * 1.16 : photoH;

    return SizedBox(
      height: photoH,
      child: Stack(
        children: [
          Positioned(
            top: hasParallax ? -maxShift : 0.0,
            left: 0,
            right: 0,
            height: photoLayerH,
            child: hasParallax && widget.scrollController != null
                ? AnimatedBuilder(
                    animation: widget.scrollController!,
                    child: _buildPhotoPages(hasAvatar, fallback, pet),
                    builder: (context, child) => Transform.translate(
                      offset: Offset(
                        0,
                        (widget.scrollController!.offset * 0.35)
                            .clamp(0.0, maxShift),
                      ),
                      child: child,
                    ),
                  )
                : _buildPhotoPages(hasAvatar, fallback, pet),
          ),
          if (hasPhotoContent)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: dark ? 0.06 : 0.08),
                ),
              ),
            ),
          // 底部暗纱，让液态玻璃托盘与轮播点清晰可读。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: hasPhotoContent ? 190 : 120,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0x00000000),
                      Color(0x28000000),
                      Color(0x7A000000),
                    ],
                    stops: [0, 0.5, 1],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ),
          ),
          // 顶部暗纱。
          if (hasPhotoContent)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: screenH * 0.26,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Color(0x68000000),
                        Color(0x1F000000),
                        Color(0x00000000),
                      ],
                      stops: [0, 0.5, 1],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                ),
              ),
            ),
          // 顶部导航 + 问候 + 无图轻引导。
          Positioned(
            top: statusTop + 6,
            left: 20,
            right: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PetSwitcherChip(
                        pet: pet,
                        pets: widget.pets,
                        onPhoto: true,
                        onSelect: (id) =>
                            ref.read(currentPetIdProvider.notifier).select(id),
                        onAddPet: () => context.push('/pet/new'),
                      ),
                    ),
                    const SyncButtonLight(),
                    IconButton(
                      icon: const Icon(
                        PhosphorIconsDuotone.sparkle,
                        color: Colors.white,
                        shadows: AppTheme.bannerShadow,
                      ),
                      tooltip: 'AI 助手',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => context.push('/ai/chat'),
                    ),
                    IconButton(
                      icon: const Icon(
                        PhosphorIconsDuotone.gear,
                        color: Colors.white,
                        shadows: AppTheme.bannerShadow,
                      ),
                      tooltip: '设置',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => context.push('/settings'),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 12, 0),
                  child: _Greeting(pet: pet, onPhoto: true),
                ),
                if (!hasPhotoContent)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, top: 10),
                    child: InkWell(
                      onTap: () => context.push('/moment/new'),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.24),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              PhosphorIconsDuotone.cameraPlus,
                              size: 14,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '记录一张生活照，点亮它的专属封面 →',
                              style: AppTheme.captionSm(Colors.white).copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // 轮播指示点（位于玻璃托盘上方）。
          if (_carouselActive)
            Positioned(
              right: 22,
              bottom: 112,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.30),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var d = 0; d < _pageCount; d++) ...[
                      if (d > 0) const SizedBox(width: 4),
                      AnimatedContainer(
                        duration: Motion.fast,
                        curve: Motion.curve,
                        width: d == _page ? 12 : 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: d == _page
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          // 底部液态玻璃核心指标托盘（体重 · BCS · 下次到期）。
          Positioned(
            left: 16,
            right: 16,
            bottom: 14,
            child: _HeroGlassTray(
              weight: widget.weight,
              weightDelta: widget.weightDelta,
              weightDeltaTone: widget.weightDeltaTone,
              bcs: widget.bcs,
              nextDue: widget.nextDue,
              onWeightTap: () => showQuickMetricSheet(context),
              onBcsTap: () => showQuickMetricSheet(context, initialBcs: true),
              onDueTap: () => context.go('/health'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhotoPages(bool hasAvatar, Gradient fallback, Pet pet) {
    return _pageCount > 1 || widget.images.isNotEmpty
        ? PageView.builder(
            controller: _pageController,
            itemCount: _pageCount,
            onPageChanged: _onPageChanged,
            itemBuilder: (context, i) {
              final path = widget.images.isNotEmpty
                  ? widget.images[i]
                  : widget.pet.avatarPath!;
              return ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ImageFiltered(
                      imageFilter: ImageFilter.blur(
                        sigmaX: 26,
                        sigmaY: 26,
                        tileMode: TileMode.clamp,
                      ),
                      child: Image.file(
                        io.File(path),
                        fit: BoxFit.cover,
                        cacheWidth: 220,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                    ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) {
                        return const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black,
                            Colors.black,
                            Colors.transparent,
                          ],
                          stops: [0, 0.24, 0.76, 1],
                        ).createShader(rect);
                      },
                      child: Center(
                        child: Image.file(
                          io.File(path),
                          fit: BoxFit.fitWidth,
                          errorBuilder: (_, __, ___) => DecoratedBox(
                            decoration: BoxDecoration(gradient: fallback),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          )
        : hasAvatar
            ? Align(
                alignment: Alignment.topCenter,
                child: Image.file(
                  io.File(pet.avatarPath!),
                  fit: BoxFit.fitWidth,
                  cacheWidth: 1080,
                  errorBuilder: (_, __, ___) =>
                      DecoratedBox(decoration: BoxDecoration(gradient: fallback)),
                ),
              )
            : DecoratedBox(decoration: BoxDecoration(gradient: fallback));
  }
}

class _HeroGlassTray extends StatelessWidget {
  const _HeroGlassTray({
    required this.weight,
    required this.weightDelta,
    this.weightDeltaTone = DeltaSemanticTone.neutral,
    required this.bcs,
    required this.nextDue,
    required this.onWeightTap,
    required this.onBcsTap,
    required this.onDueTap,
  });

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
                          Text(
                            '当前体重',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.8,
                              color: Colors.white.withValues(alpha: 0.78),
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
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              weight == null ? '—' : weight!.toStringAsFixed(1),
                              style: AppTheme.displayNumber(
                                Colors.white,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              'kg',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                          ],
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
                        '体型 BCS',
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
                      const SizedBox(height: 8),
                      Text(
                        nextDue == null
                            ? '近期无'
                            : '${nextDue!.title.replaceAll('到期', '')} · ${nextDue!.daysLeft < 0 ? '已过期' : nextDue!.daysLeft == 0 ? '今天' : '${nextDue!.daysLeft}天后'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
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
                PhosphorIconsDuotone.caretRight,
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
          AppSectionHeader(
            title: '今日照护',
            icon: PhosphorIconsDuotone.bowlFood,
            iconColor: p.success,
            badge: totalTasks > 0 ? '$doneTasks/$totalTasks' : null,
            trailing: InkWell(
              onTap: () => context.go('/diet'),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  '饮食计划 →',
                  style: AppTheme.footnote(p.accentText).copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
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
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < meals.length; i++)
                          _MealCheckPill(
                            label:
                                '${meals[i].time.isEmpty ? '' : '${meals[i].time} '}${meals[i].name}',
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
                      ],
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
                          child: Text(
                            '饮水 ${care.waterMl} / $waterGoal ml'
                            '${care.updatedBy.isEmpty ? '' : ' · ${care.updatedBy}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.footnote(p.textPrimary).copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        _WaterAddBtn(
                          label: '+50',
                          onTap: () async {
                            HapticFeedback.selectionClick();
                            if (!await ensureWritable(ref, context, pet.id)) {
                              return;
                            }
                            await ref
                                .read(dailyCareProvider.notifier)
                                .addWater(pet.id, 50, today);
                            autoPushIfNeeded(ref, pet.id);
                          },
                        ),
                        const SizedBox(width: 6),
                        _WaterAddBtn(
                          label: '+100',
                          onTap: () async {
                            HapticFeedback.selectionClick();
                            if (!await ensureWritable(ref, context, pet.id)) {
                              return;
                            }
                            await ref
                                .read(dailyCareProvider.notifier)
                                .addWater(pet.id, 100, today);
                            autoPushIfNeeded(ref, pet.id);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: waterProgress,
                        minHeight: 6,
                        backgroundColor: p.surfaceAlt,
                        color: waterProgress >= 1.0 ? p.success : p.info,
                      ),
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
                                Padding(
                                  padding: EdgeInsets.only(
                                    left: slot == 0 ? 8 : 6,
                                  ),
                                  child: InkWell(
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
                                    borderRadius: BorderRadius.circular(12),
                                    child: Semantics(
                                      label:
                                          '${plan.name} 第${slot + 1}次用药${takenSet.contains(slot) ? '已打卡' : '未打卡'}',
                                      button: true,
                                      child: AnimatedScale(
                                        scale: takenSet.contains(slot)
                                            ? 1.08
                                            : 1.0,
                                        duration: Motion.normal,
                                        curve: Curves.easeOutBack,
                                        child: Container(
                                          width: 26,
                                          height: 26,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: takenSet.contains(slot)
                                                ? p.gold
                                                : p.surfaceAlt,
                                            border: Border.all(
                                              color: takenSet.contains(slot)
                                                  ? p.gold
                                                  : p.divider,
                                              width: 0.9,
                                            ),
                                          ),
                                          child: Icon(
                                            PhosphorIconsBold.check,
                                            size: 13,
                                            color: takenSet.contains(slot)
                                                ? Colors.white
                                                : p.textTertiary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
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

class _MealCheckPill extends StatelessWidget {
  const _MealCheckPill({
    required this.label,
    required this.checked,
    required this.onTap,
    this.meta,
  });

  final String label;
  final bool checked;
  final VoidCallback onTap;
  final String? meta;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PressScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: checked ? p.successSoft : p.surfaceAlt,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: checked ? p.success.withValues(alpha: 0.45) : p.divider,
              width: 0.9,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                checked
                    ? PhosphorIconsFill.checkCircle
                    : PhosphorIconsDuotone.circle,
                size: 15,
                color: checked ? p.success : p.textTertiary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  meta == null || meta!.isEmpty ? label : '$label · $meta',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.footnote(
                    checked ? p.success : p.textPrimary,
                  ).copyWith(
                    fontWeight: checked ? FontWeight.w700 : FontWeight.w500,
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

class _WaterAddBtn extends StatelessWidget {
  const _WaterAddBtn({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: p.infoSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: AppTheme.captionSm(p.info).copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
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
        : '，我们的${pet.name} ${HealthCalculator.ageText(pet.birthday)}啦';
    return Text(
      '${helloNow()}，今天是${now.month}月${now.day}日 星期${weekdays[now.weekday - 1]}$tail',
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
                height: 94,
                width: double.infinity,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: color.withValues(alpha: 0.16),
                  border: Border.all(color: p.divider, width: 0.6),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasPhoto
                    ? Image.file(
                        io.File(moment.imagePaths.first),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _coverPlaceholder(color),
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
                  '${due.date.month}月${due.date.day}日 到期',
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
            _CompleteButton(onTap: () => _confirmComplete(context, ref, due)),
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

/// 「已完成」小圆钮：到期行尾一键闭环。
class _CompleteButton extends StatelessWidget {
  const _CompleteButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PressScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.accentSoft.withValues(alpha: 0.4),
            border: Border.all(
              color: p.accentText.withValues(alpha: 0.5),
              width: 1.3,
            ),
          ),
          child: Icon(
            PhosphorIconsDuotone.check,
            size: 15,
            color: p.accentText,
          ),
        ),
      ),
    );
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
                        '问 AI →',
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
