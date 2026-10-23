import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/pet.dart';
import '../../domain/models/enums.dart';
import '../../domain/services/health_calculator.dart';
import '../../core/notifications/notification_service.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';

/// 首页：环境光渐变头部 + 宠物胶囊切换 + 渐变场景卡（大数字）+
/// 单色金刚位 + 白瓷片分区（AI 洞察 / 到期提醒 / 横向时刻流）。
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
              SizedBox(height: MediaQuery.paddingOf(context).top + 16),
              const Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [SyncButton()],
              ),
              Expanded(
                child: EmptyView(
                  icon: PhosphorIconsDuotone.pawPrint,
                  title: '欢迎来到宠迹',
                  subtitle: '添加第一只宠物，开始记录它的健康与日常',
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
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => context.push('/pet/new'),
          icon: const Icon(PhosphorIconsDuotone.plus),
          label: const Text('添加宠物'),
        ),
      );
    }

    final pet = ref.watch(currentPetProvider) ?? pets.first;
    final records = ref.watch(currentPetRecordsProvider);
    final moments =
        ref.watch(allMomentsProvider).valueOrNull ?? const <Moment>[];
    final petMoments = moments.where((m) => m.petId == pet.id).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final dues = buildDueItems(pet, records);
    final weight = HealthCalculator.latestWeight(records);
    final bcs = HealthCalculator.latestBcs(records);
    final weightChange = HealthCalculator.weightChange(records, 30);
    final nextDue = dues.isEmpty
        ? null
        : dues.reduce((a, b) => a.daysLeft <= b.daysLeft ? a : b);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/ai/chat'),
        icon: const Icon(PhosphorIconsFill.sparkle),
        label: const Text('AI 助手'),
        tooltip: 'AI 助手',
      ),
      body: RefreshIndicator.adaptive(
        // 与健康/时刻/账本同语言：下拉即手动同步当前宠物。
        onRefresh: () => manualSyncCurrentPet(ref, context),
        child: ListView(
          controller: _scrollCtrl,
          padding: EdgeInsets.zero,
          children: [
            // 照片英雄区：白字核心信息坐照片上，下方接全局深底信息流。
            _HeroSection(
              scrollController: _scrollCtrl,
              pet: pet,
              pets: pets,
              // 轮播源 = 该宠物的时刻照片（最新在前，上限 30 张）。
              images: [
                for (final m in petMoments)
                  for (final path in m.imagePaths)
                    if (ImageStore.exists(path)) path,
              ].take(30).toList(),
              weight: weight?.value,
              weightDelta: weightChange?.$1,
              bcs: bcs?.value?.toInt(),
              nextDue: nextDue,
            ),
            // 近期关注（AI 判断）。
            Padding(
              padding: const EdgeInsets.only(top: 26),
              child: _InsightCard(pet: pet, records: records),
            ),
            // 今日用药（有进行中计划才显示）。
            _TodayMedsCard(pet: pet),
            // 体重骤变预警（本地规则，无需 AI）。
            if (HealthCalculator.weightAlert(records) case final alertText?)
              Padding(
                padding: const EdgeInsets.only(top: 22, bottom: 10),
                child: _AlertStrip(text: alertText),
              ),
            // 到期提醒。
            _HomeSection(
              title: '到期提醒 ⏰',
              trailing: dues.isEmpty
                  ? null
                  : GestureDetector(
                      onTap: () => context.go('/health'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '全部',
                          style: AppTheme.footnote(
                            context.palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
              child: dues.isEmpty
                  ? _MiniCard(
                      icon: PhosphorIconsDuotone.sealCheck,
                      text: '近期没有疫苗 / 驱虫 / 生日到期，一切都在计划中',
                    )
                  : _DueGroup(
                      dues: dues.take(3).toList(),
                      pet: pet,
                      records: records,
                    ),
            ),
            // 最近时刻。
            if (petMoments.isNotEmpty)
              _HomeSection(
                title: '最近时刻 📸',
                trailing: GestureDetector(
                  onTap: () => context.go('/timeline'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      '全部',
                      style: AppTheme.footnote(context.palette.textSecondary),
                    ),
                  ),
                ),
                child: SizedBox(
                  height: 148,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: petMoments.take(10).length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, index) =>
                        _MomentCard(moment: petMoments[index]),
                  ),
                ),
              ),
            const SizedBox(height: 96),
          ],
        ),
      ),
    );
  }
}

/// 照片英雄区：照片 fitWidth 自然比例完整显示（绝不放大），顶部是宠物
/// 身份与问候；当前体重与体型 BCS 以高亮白字直接坐在照片底缘
/// （底部仅一层暗化渐变保证可读）。照片下方即全局深底信息流。
class _HeroSection extends StatefulWidget {
  const _HeroSection({
    required this.pet,
    this.scrollController,
    required this.pets,
    required this.images,
    this.weight,
    this.weightDelta,
    this.bcs,
    this.nextDue,
  });

  final Pet pet;
  final List<Pet> pets;

  /// 当前宠物的首页轮播图（全部页）。
  final List<String> images;

  /// 首页滚动控制器（照片视差用）。
  final ScrollController? scrollController;
  final double? weight;
  final double? weightDelta;
  final int? bcs;
  final DueItem? nextDue;

  @override
  State<_HeroSection> createState() => _HeroSectionState();
}

class _HeroSectionState extends State<_HeroSection> {
  /// 照片宽高比缓存（path → height/width）。
  static final _aspectCache = <String, double>{};
  double? _aspect;

  // ---- 轮播：8 秒自动切换，可手动滑动，页数>1 才启用 ----
  static const _carouselInterval = Duration(seconds: 8);
  PageController? _pageController;
  Timer? _timer;
  int _page = 0;

  // 轮播只用用户添加的图；一张都没有时回退头像单张。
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
      if (!mounted || _pageController == null || !_pageController!.hasClients) {
        return;
      }
      final next = (_page + 1) % _pageCount;
      // 到末尾回第一张：直接跳回，避免长距离倒滚。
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
    } catch (_) {
      // 解码失败时用默认比例。
    }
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
    final fallback = LinearGradient(
      colors: dark ? AppTheme.sceneGradientDark : AppTheme.sceneGradientLight,
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );

    // 照片自然高度：宽 × 高宽比（完整显示，极长竖图才封顶）；未解码前先估值。
    // 照片区高度：以目标线为基准（有轮播 70% 屏高、仅头像 62%），
    // 头像自然比例能到多高就到多高；不足则至少抬到目标线 92%，
    // 保证区域足够高、轮播图少裁切。
    final targetH = screenH * (widget.images.isNotEmpty ? 0.70 : 0.62);
    final photoH = hasAvatar && _aspect != null
        ? (screenW * _aspect!).clamp(targetH * 0.92, screenH * 0.85)
        : targetH;
    // 照片视差（仅轮播模式：cover 裁切无害）：预留 18% 顶部余量，
    // 内容上滚时照片以 0.65 倍速跟随。视差用 AnimatedBuilder 直读
    // controller.offset 驱动 Transform（paint-only，不 setState 重建
    // PageView 子树）。头像 fitWidth 零裁切是铁律，不参与视差。
    final hasParallax = widget.images.isNotEmpty;
    final maxShift = photoH * 0.18;
    final photoLayerH = hasParallax ? photoH * 1.18 : photoH;
    return SizedBox(
      height: photoH,
      child: Stack(
        children: [
          // ---- 照片轮播：第一张=头像（fitWidth 完整显示），其后为用户
          //      在设置里添加的轮播图（同高度 cover 顶部对齐，高度不跳）。
          //      手动可滑动；多于一张时每 8 秒自动切换。----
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
                        (widget.scrollController!.offset * 0.35).clamp(
                          0.0,
                          maxShift,
                        ),
                      ),
                      child: child,
                    ),
                  )
                : _buildPhotoPages(hasAvatar, fallback, pet),
          ),

          // ---- 整体压暗：降低亮度突出白字（深色模式底色已暗，减半） ----
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(
                  alpha: Theme.of(context).brightness == Brightness.dark
                      ? 0.05
                      : 0.10,
                ),
              ),
            ),
          ),
          // ---- 底部暗纱：核心信息白字可读 ----
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 260,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0x00000000),
                      Color(0x2E000000),
                      Color(0x87000000),
                    ],
                    stops: [0, 0.5, 1],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ),
          ),
          // ---- 轮播指示器：图片最右下角 ----
          if (_carouselActive)
            Positioned(
              right: 20,
              bottom: 4,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var d = 0; d < _pageCount; d++) ...[
                    if (d > 0) const SizedBox(width: 3),
                    AnimatedContainer(
                      duration: Motion.fast,
                      curve: Motion.curve,
                      width: d == _page ? 5 : 3.2,
                      height: d == _page ? 5 : 3.2,
                      decoration: BoxDecoration(
                        color: d == _page
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          // ---- 核心信息：白字坐照片底部（与照片底缘留 14px）----
          Positioned(
            left: 24,
            right: 24,
            bottom: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 点体重 = 快速记一笔体重（与 BCS 块同交互语言）。
                GestureDetector(
                  onTap: () =>
                      context.push('/health/record/new', extra: 'weight'),
                  behavior: HitTestBehavior.opaque,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Spacer(),
                          Text(
                            '当前体重',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 2.5,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            widget.weight == null
                                ? '—'
                                : widget.weight!.toStringAsFixed(1),
                            style: AppTheme.displayNumber(Colors.white),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'kg',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w300,
                              color: Colors.white.withValues(alpha: 0.78),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.22),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 体型 BCS：左半，内部居中
                    Expanded(
                      child: GestureDetector(
                        onTap: () =>
                            context.push('/health/record/new', extra: 'bcs'),
                        behavior: HitTestBehavior.opaque,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              '体型 BCS',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.5,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              widget.bcs == null ? '未评估' : '${widget.bcs!}/9',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w300,
                                color: Colors.white,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 42,
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                    // 下次到期：右半，内部居中（与左半等宽）
                    Expanded(
                      child: GestureDetector(
                        onTap: () => context.go('/health'),
                        behavior: HitTestBehavior.opaque,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              '下次到期',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.5,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              widget.nextDue == null
                                  ? '近期无'
                                  : '${widget.nextDue!.title.replaceAll('到期', '')} · ${widget.nextDue!.daysLeft < 0 ? '已过期' : '${widget.nextDue!.daysLeft}天后'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w300,
                                color: Colors.white.withValues(alpha: 0.95),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // ---- 暗纱：顶部连续渐变（顶栏/问候可读）----
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: screenH * 0.4,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0x6B000000),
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
          // ---- 内容：身份 + 问候（名字右侧接时段问候，同一行同字号）----
          Positioned.fill(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: statusTop + 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: _PetTitle(pet: pet, pets: widget.pets),
                      ),
                      const SyncButtonLight(),
                      IconButton(
                        icon: const Icon(
                          PhosphorIconsDuotone.gear,
                          color: Colors.white,
                        ),
                        tooltip: '设置',
                        onPressed: () => context.push('/settings'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                  child: _Greeting(pet: pet, onPhoto: true),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 照片页组（轮播 PageView / 头像 / 渐变兜底）。
  /// [hasAvatar]/[fallback]/[pet] 来自 build 的局部上下文。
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
              // 毛玻璃底铺满（重度模糊的同图 cover），
              // 原图居中且向上下边缘渐隐——边缘毛玻璃慢慢加重，
              // 中心保持清晰，无硬边界。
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
                        cacheWidth: 220, // 模糊底用低清解码即可
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                    ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) {
                        return LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: const [
                            Colors.transparent,
                            Colors.black,
                            Colors.black,
                            Colors.transparent,
                          ],
                          stops: const [0, 0.26, 0.74, 1],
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

/// 宠物标题：头像 + 名字 + 下拉箭头（与健康页标题同语言，无外框），
/// 点击弹出宠物切换面板。
class _PetTitle extends StatelessWidget {
  const _PetTitle({required this.pet, required this.pets});

  final Pet pet;
  final List<Pet> pets;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _showPicker(context),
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
              style: AppTheme.largeTitle(Colors.white, size: 20),
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            PhosphorIconsDuotone.caretDown,
            color: Colors.white.withValues(alpha: 0.7),
            size: 20,
          ),
        ],
      ),
    );
  }

  void _showPicker(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Consumer(
          builder: (context, ref, _) {
            final cs = Theme.of(context).colorScheme;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: Text(
                    '切换宠物',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                for (final p in pets)
                  ListTile(
                    leading: PetAvatar(path: p.avatarPath, size: 40),
                    title: Text(
                      p.name,
                      style: AppTheme.cardTitle(cs.onSurface),
                    ),
                    subtitle: Text(
                      '${p.speciesLabel} · ${p.breedLabel}',
                      style: AppTheme.caption(cs.onSurfaceVariant),
                    ),
                    trailing: p.id == pet.id
                        ? Icon(
                            PhosphorIconsDuotone.check,
                            color: cs.primary,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      ref.read(currentPetIdProvider.notifier).select(p.id);
                      Navigator.pop(context);
                    },
                  ),
                const Divider(height: 1),
                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(PhosphorIconsDuotone.plus, color: cs.primary),
                  ),
                  title: Text('添加宠物', style: AppTheme.cardTitle(cs.primary)),
                  onTap: () {
                    Navigator.pop(context);
                    context.push('/pet/new');
                  },
                ),
                const SizedBox(height: 8),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 问候语：时段问候 + 宠物名（照片头上为白色）。
class _Greeting extends StatelessWidget {
  const _Greeting({required this.pet, this.onPhoto = false});

  final Pet pet;
  final bool onPhoto;

  /// 时段问候（拼进日期行开头）。语气词直接带在问候里，
  /// 避免与句尾「…啦/呀」叠出「好呀…XX呀」的双语气词。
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
    final subColor = onPhoto
        ? Colors.white70
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    // 无生日时不硬凑年龄，句尾也不再补语气词（问候已带「呀」）。
    final tail = pet.birthday == null
        ? ''
        : '，我们的${pet.name} ${HealthCalculator.ageText(pet.birthday)}啦';
    return Text(
      '${helloNow()}，今天是${now.month}月${now.day}日 星期${weekdays[now.weekday - 1]}$tail',
      style: AppTheme.subhead(subColor),
    );
  }
}

/// 首页分区：小标题 + 内容（统一 16 边距与节律）。
class _HomeSection extends StatelessWidget {
  const _HomeSection({required this.title, this.trailing, required this.child});

  final String title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: AppTheme.cardTitle(context.palette.textPrimary),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// 轻提示小卡（白瓷片）。
class _MiniCard extends StatelessWidget {
  const _MiniCard({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: context.palette.textSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AppTheme.subhead(context.palette.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 横向时刻卡：圆角照片 + 悬浮文字（去盒子感，照片即卡片）。
class _MomentCard extends StatelessWidget {
  const _MomentCard({required this.moment});

  final Moment moment;

  @override
  Widget build(BuildContext context) {
    final color = momentTypeColor(moment.type);
    final hasPhoto =
        moment.imagePaths.isNotEmpty &&
        ImageStore.exists(moment.imagePaths.first);
    return InkWell(
      onTap: () => context.push('/moment/${moment.id}/detail'),
      borderRadius: BorderRadius.circular(AppTheme.cardRadius - 4),
      child: SizedBox(
        width: 118,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 88,
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
                color: color.withValues(alpha: 0.16),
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
                    style: AppTheme.footnote(
                      context.palette.textPrimary,
                    ).copyWith(fontWeight: FontWeight.w600, fontSize: 12),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${moment.date.month}/${moment.date.day} · ${moment.type.label}',
                    style: AppTheme.captionSm(context.palette.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverPlaceholder(Color color) => Center(
    child: Icon(
      PhosphorIconsDuotone.image,
      size: 24,
      color: color.withValues(alpha: 0.6),
    ),
  );
}

/// 到期提醒组：一张白瓷片内多行细分隔线；图标单色，颜色只留给状态徽标。
class _DueGroup extends ConsumerWidget {
  const _DueGroup({
    required this.dues,
    required this.pet,
    required this.records,
  });

  final List<DueItem> dues;
  final Pet pet;
  final List<HealthRecord> records;

  /// 支持「一键完成」的到期类型：做完即续排下一轮。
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
    return Container(
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      ),
      child: Column(
        children: [
          for (var i = 0; i < dues.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 60,
                endIndent: 14,
                color: context.palette.divider,
              ),
            _dueRow(context, ref, dues[i]),
          ],
        ],
      ),
    );
  }

  Widget _dueRow(BuildContext context, WidgetRef ref, DueItem due) {
    final dark = Theme.of(context).brightness == Brightness.dark;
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
              color: context.palette.accentSoft.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Icon(icon, size: 20, color: context.palette.accentText),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  due.title,
                  style: AppTheme.cardTitle(context.palette.textPrimary),
                ),
                const SizedBox(height: 1),
                Text(
                  '${due.date.month}月${due.date.day}日 到期',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: dark ? Colors.white38 : AppTheme.inkSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          DueBadge(daysLeft: due.daysLeft),
          if (canComplete) ...[
            const SizedBox(width: 6),
            _CompleteButton(onTap: () => _confirmComplete(context, ref, due)),
          ],
        ],
      ),
    );
  }

  /// 一键完成：确认后写入今天完成的记录（继承上次周期），提醒自动续排。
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
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '今天完成「${due.title}」？',
                style: AppTheme.title(context.palette.textPrimary),
              ),
              const SizedBox(height: 8),
              Text(
                '会记一条今天的记录${cycle == null ? '' : '，周期沿用每 $cycle 天'}$nextText',
                style: AppTheme.subhead(context.palette.textSecondary),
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
      ),
    );
    if (ok != true) return;
    if (!context.mounted) return;
    // 写前守卫（与健康表单保存一致）：只读家庭成员直接提示，不写本地。
    if (!await ensureWritable(ref, context, pet.id)) return;
    final now = DateTime.now();
    await ref
        .read(healthRepoProvider)
        .upsert(
          HealthRecord(
            id: '',
            petId: pet.id,
            type: type,
            date: DateTime(now.year, now.month, now.day),
            cycleDays: cycle,
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 记录变化后重排本地提醒（与表单保存同一条链路）。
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
    // 保存后自动推送（与表单页同一链路，有家庭且可写才推）。
    autoPushIfNeeded(ref, pet.id);
    if (context.mounted) {
      HapticFeedback.mediumImpact();
      showAutoToast(
        context,
        cycle == null ? '已记录 🐾' : '已记录，下次 ${next.month}月${next.day}日 🐾',
      );
    }
  }
}

/// 本地体重预警条：琥珀左条 + 图标 + 文案（出现即值得注意，无预警零占位）。
class _AlertStrip extends StatelessWidget {
  const _AlertStrip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final amber = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFE0A84F)
        : AppTheme.ochre;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: amber.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(PhosphorIconsDuotone.warningCircle, size: 20, color: amber),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AppTheme.subhead(context.palette.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「已完成」小圆钮：到期行尾一键闭环。
class _CompleteButton extends StatelessWidget {
  const _CompleteButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: context.palette.accentText.withValues(alpha: 0.45),
              width: 1.4,
            ),
          ),
          child: Icon(
            PhosphorIconsDuotone.check,
            size: 16,
            color: context.palette.accentText,
          ),
        ),
      ),
    );
  }
}

/// 首页 AI 综合判断卡：白瓷片 + 小强调图标 + Markdown 正文。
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

  /// 更新时间文案：缓存里只有 text 没有 at 时安全兜底（不空断言）。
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
    final inkSec = context.palette.textSecondary;
    final aiReady = ref.watch(aiConfigProvider).isReady;

    // 无卡片容器：内容直接嵌入画布（与英雄区数据区同语言）。
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!aiReady)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '配置 AI 后，会根据近期到期、体重与症状给出综合建议',
                    style: AppTheme.subhead(inkSec),
                  ),
                ),
                TextButton(
                  onPressed: () => context.push('/settings/ai'),
                  child: const Text('去配置'),
                ),
              ],
            )
          else if (_loading && _text == null)
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text('AI 正在分析近期情况…', style: AppTheme.subhead(inkSec)),
              ],
            )
          else if (_error != null && _text == null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_error!, style: AppTheme.footnote(AppTheme.warnRed)),
                TextButton(onPressed: _generate, child: const Text('重试')),
              ],
            )
          else if (_text != null)
            MarkdownBody(
              data: _text!,
              styleSheet: digestMarkdownStyle(context),
              selectable: true,
            )
          else
            Row(
              children: [
                Expanded(
                  child: Text(
                    '让 AI 结合近期情况给出判断与建议',
                    style: AppTheme.subhead(inkSec),
                  ),
                ),
                InkWell(
                  onTap: _generate,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: context.palette.accentSoft,
                      borderRadius: BorderRadius.circular(
                        AppTheme.cardRadius - 6,
                      ),
                    ),
                    child: Text(
                      '生成',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.palette.accentText,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          if (_text != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(_updatedLabel(), style: AppTheme.captionSm(inkSec)),
                const Spacer(),
                if (_loading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  GestureDetector(
                    onTap: aiReady ? _generate : null,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.green.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(
                          AppTheme.cardRadius - 6,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            PhosphorIconsDuotone.arrowClockwise,
                            size: 13,
                            color: AppTheme.green,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '更新',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (_error != null && _text != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '（刷新失败：$_error）',
                style: AppTheme.captionSm(AppTheme.warnRed),
              ),
            ),
        ],
      ),
    );
  }
}

/// 首页「今日用药」打卡卡：进行中计划 × 时段圆点，点按即打卡。
class _TodayMedsCard extends ConsumerWidget {
  const _TodayMedsCard({required this.pet});

  final Pet pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final plans =
        (ref.watch(medicationPlansProvider(pet.id)).valueOrNull ??
                const <MedicationPlan>[])
            .where((x) => x.isOngoing)
            .toList();
    if (plans.isEmpty) return const SizedBox.shrink();
    final logs =
        ref.watch(medLogsProvider(pet.id)).valueOrNull ??
        const <String, Set<int>>{};

    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text('今日用药 💊', style: AppTheme.cardTitle(p.textPrimary)),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < plans.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 52, color: p.divider),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: AppTheme.gold.withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              PhosphorIconsDuotone.pill,
                              size: 20,
                              color: AppTheme.goldText,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${plans[i].name}${plans[i].dose.isEmpty ? '' : ' · ${plans[i].dose}'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.cardTitle(p.textPrimary),
                            ),
                          ),
                          for (
                            var slot = 0;
                            slot < plans[i].timesPerDay;
                            slot++
                          )
                            Padding(
                              padding: EdgeInsets.only(left: slot == 0 ? 8 : 6),
                              child: InkWell(
                                onTap: () async {
                                  HapticFeedback.selectionClick();
                                  final takenSet =
                                      logs[plans[i].id] ?? const <int>{};
                                  if (takenSet.contains(slot)) {
                                    await ref
                                        .read(medicationRepoProvider)
                                        .untake(plans[i].id, slot);
                                  } else {
                                    await ref
                                        .read(medicationRepoProvider)
                                        .take(plans[i].id, slot);
                                  }
                                  ref.invalidate(medLogsProvider(pet.id));
                                },
                                borderRadius: BorderRadius.circular(12),
                                child: Semantics(
                                  label: plans[i].slotTimesLabel.isNotEmpty
                                      ? '${plans[i].name} 第${slot + 1}次用药${(logs[plans[i].id] ?? const <int>{}).contains(slot) ? '已打卡，点按撤销' : '未打卡，点按打卡'}'
                                      : '${plans[i].name} 用药打卡',
                                  button: true,
                                  // 打卡状态切换时的过冲弹跳（手感反馈）。
                                  child: AnimatedScale(
                                    scale:
                                        (logs[plans[i].id] ?? const <int>{})
                                            .contains(slot)
                                        ? 1.12
                                        : 1.0,
                                    duration: Motion.normal,
                                    curve: Curves.easeOutBack,
                                    child: Container(
                                      width: 24,
                                      height: 24,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color:
                                            (logs[plans[i].id] ?? const <int>{})
                                                .contains(slot)
                                            ? AppTheme.gold
                                            : p.textTertiary.withValues(
                                                alpha: 0.14,
                                              ),
                                      ),
                                      child: Icon(
                                        PhosphorIconsFill.check,
                                        size: 13,
                                        color:
                                            (logs[plans[i].id] ?? const <int>{})
                                                .contains(slot)
                                            ? Colors.white
                                            : p.textTertiary,
                                      ),
                                    ),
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
            ),
          ),
        ],
      ),
    );
  }
}
