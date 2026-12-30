import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/photo_viewer.dart';
import 'moment_hero.dart';

/// 时刻详情：照片从列表原位放大进来；按住照片往下拉就放回去，往上推看下一条。
class MomentDetailPage extends ConsumerStatefulWidget {
  const MomentDetailPage({super.key, required this.momentId});

  final String momentId;

  @override
  ConsumerState<MomentDetailPage> createState() => _MomentDetailPageState();
}

class _MomentDetailPageState extends ConsumerState<MomentDetailPage>
    with TickerProviderStateMixin {
  PageController? _controller;
  int? _current;

  late final SpringValue _dx = SpringValue(vsync: this, spring: Springs.smooth);
  late final SpringValue _dy = SpringValue(vsync: this, spring: Springs.smooth);
  late final _drag = Listenable.merge([_dx, _dy]);
  double _raw = 0;

  @override
  void dispose() {
    _controller?.dispose();
    _dx.dispose();
    _dy.dispose();
    super.dispose();
  }

  void _go(int index) {
    if (reduceMotion(context)) {
      _controller?.jumpToPage(index);
      return;
    }
    _controller?.animateToPage(
      index,
      duration: const Duration(milliseconds: 460),
      curve: Curves.easeInOutCubicEmphasized,
    );
  }

  void _panUpdate(DragUpdateDetails d) {
    _raw += d.delta.dy;
    _dy.follow(_raw >= 0 ? _raw : _raw * 0.25);
    _dx.follow(_raw > 0 ? _dx.value + d.delta.dx * 0.8 : 0);
  }

  void _panEnd(DragEndDetails d, int index, int count) {
    final v = d.velocity.pixelsPerSecond;
    if (_raw > 110 || (v.dy > 650 && _raw > 10)) {
      // 保持当前位置退出，照片会从手指松开的地方飞回列表。
      Navigator.of(context).pop();
      return;
    }
    if ((_raw < -70 || v.dy < -650) && index < count - 1) _go(index + 1);
    _raw = 0;
    _dx.to(0, velocity: v.dx);
    _dy.to(0, velocity: _dy.value < 0 ? 0 : v.dy);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final moments =
        ref.watch(allMomentsProvider).valueOrNull ?? const <Moment>[];
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final sorted = [...moments]..sort((a, b) => b.date.compareTo(a.date));

    final initialIndex = sorted.indexWhere((m) => m.id == widget.momentId);
    if (initialIndex < 0) {
      return const PageScaffold(
        title: '时刻详情',
        showBack: true,
        body: EmptyView(
          icon: PhosphorIconsDuotone.camera,
          title: '这条时刻不存在',
          subtitle: '可能已被删除',
        ),
      );
    }
    _controller ??= PageController(initialPage: initialIndex);
    final current = (_current ?? initialIndex).clamp(0, sorted.length - 1);

    String petName(String id) {
      for (final p in pets) {
        if (p.id == id) return p.name;
      }
      return '';
    }

    final route = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    final content = route.drive(
      CurveTween(curve: const Interval(0.35, 1, curve: Curves.easeOutCubic)),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: Listenable.merge([route, _dy]),
              builder: (_, __) => ColoredBox(
                color: p.canvas.withValues(
                  alpha: (route.value * 1.4).clamp(0.0, 1.0) *
                      (1 - _dy.value / 280).clamp(0.0, 1.0),
                ),
              ),
            ),
          ),
          PageView.builder(
            controller: _controller,
            scrollDirection: Axis.vertical,
            // 上下换条由照片手势和底部按钮触发，不和下拉关闭抢手势。
            physics: const NeverScrollableScrollPhysics(),
            onPageChanged: (i) => setState(() => _current = i),
            itemCount: sorted.length,
            itemBuilder: (context, index) => _DetailPage(
              moment: sorted[index],
              petName: petName(sorted[index].petId),
              dx: _dx,
              dy: _dy,
              drag: _drag,
              content: content,
              onDragStart: () => _raw = _dy.value,
              onDragUpdate: _panUpdate,
              onDragEnd: (d) => _panEnd(d, index, sorted.length),
              onNewer: index > 0 ? () => _go(index - 1) : null,
              onOlder: index < sorted.length - 1 ? () => _go(index + 1) : null,
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 6,
            left: 14,
            right: 14,
            child: FadeTransition(
              opacity: content,
              child: AnimatedBuilder(
                animation: _dy,
                builder: (_, child) => Opacity(
                  opacity: (1 - _dy.value.abs() / 90).clamp(0.0, 1.0),
                  child: child,
                ),
                child: Row(
                  children: [
                    _GlassButton(
                      icon: PhosphorIconsBold.caretLeft,
                      tooltip: '返回',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const Spacer(),
                    _GlassButton(
                      icon: PhosphorIconsBold.pencilSimple,
                      tooltip: '编辑这条时刻',
                      onTap: () =>
                          context.push('/moment/${sorted[current].id}/edit'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 照片上的圆形玻璃按钮。
class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          child: PressScale(
            scale: 0.86,
            child: GestureDetector(
              onTap: onTap,
              child: ClipOval(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0x661E140E),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.28),
                        width: 0.8,
                      ),
                    ),
                    child: Icon(icon, size: 19, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _DetailPage extends StatefulWidget {
  const _DetailPage({
    required this.moment,
    required this.petName,
    required this.dx,
    required this.dy,
    required this.drag,
    required this.content,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.onNewer,
    this.onOlder,
  });

  final Moment moment;
  final String petName;
  final Animation<double> dx;
  final Animation<double> dy;
  final Listenable drag;

  /// 正文随页面进出的淡入进度。
  final Animation<double> content;
  final VoidCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final VoidCallback? onNewer;
  final VoidCallback? onOlder;

  @override
  State<_DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<_DetailPage> {
  int _photoPage = 0;

  void _view(int i) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PhotoViewer(
            paths: widget.moment.imagePaths,
            initialIndex: i,
          ),
        ),
      );

  Widget _photos(Color color) {
    final moment = widget.moment;
    final photos = moment.imagePaths;
    if (photos.isEmpty) {
      return ColoredBox(
        color: color.withValues(alpha: 0.16),
        child: Center(
          child: Icon(
            momentTypeIcon(moment.type),
            size: 72,
            color: color.withValues(alpha: 0.6),
          ),
        ),
      );
    }
    return MomentHero(
      id: moment.id,
      flightChild:
          _BigImage(path: photos[_photoPage.clamp(0, photos.length - 1)]),
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            itemCount: photos.length,
            onPageChanged: (i) => setState(() => _photoPage = i),
            itemBuilder: (context, i) => GestureDetector(
              onTap: () => _view(i),
              child: _BigImage(path: photos[i]),
            ),
          ),
          if (photos.length > 1)
            Positioned(
              right: 16,
              bottom: 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Text(
                      '${_photoPage + 1} / ${photos.length}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final moment = widget.moment;
    final color = momentTypeColor(moment.type, p);
    final (visLabel, visIcon) = switch (moment.visibility) {
      'friends' => ('好友可见', PhosphorIconsDuotone.users),
      'public' => ('全网公开', PhosphorIconsDuotone.globeHemisphereWest),
      'private' => ('仅自己', PhosphorIconsDuotone.lockSimple),
      _ => ('家庭', PhosphorIconsDuotone.house),
    };

    return Column(
      children: [
        Expanded(
          flex: 11,
          child: GestureDetector(
            onVerticalDragStart: (_) => widget.onDragStart(),
            onVerticalDragUpdate: widget.onDragUpdate,
            onVerticalDragEnd: widget.onDragEnd,
            onVerticalDragCancel: () {},
            child: AnimatedBuilder(
              animation: widget.drag,
              child: _photos(color),
              builder: (context, child) {
                final dy = widget.dy.value;
                final down = dy > 0 ? dy : 0.0;
                return Transform.translate(
                  offset: Offset(widget.dx.value, dy),
                  child: Transform.scale(
                    scale: 1 - (down / 900).clamp(0.0, 0.42),
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.circular((down / 4).clamp(0.0, 26.0)),
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Expanded(
          flex: 9,
          child: AnimatedBuilder(
            animation: Listenable.merge([widget.content, widget.dy]),
            builder: (context, child) {
              final c = widget.content.value;
              final down = widget.dy.value > 0 ? widget.dy.value : 0.0;
              return Opacity(
                opacity: c * (1 - down / 130).clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, 46 * (1 - c) + down * 0.6),
                  child: child,
                ),
              );
            },
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    moment.title,
                    style: AppTheme.largeTitle(p.textPrimary, size: 24),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TypeChip(
                        moment.type.label,
                        icon: momentTypeIcon(moment.type),
                        color: color,
                      ),
                      DatePill(
                        '${moment.date.year}/${moment.date.month}/${moment.date.day}',
                        color: color,
                        compact: true,
                      ),
                      TypeChip(
                        visLabel,
                        icon: visIcon,
                        color: p.textSecondary,
                        compact: true,
                      ),
                      if (widget.petName.isNotEmpty)
                        TypeChip(
                          widget.petName,
                          icon: PhosphorIconsDuotone.pawPrint,
                          color: p.textSecondary,
                          compact: true,
                        ),
                    ],
                  ),
                  if (moment.location != null &&
                      moment.location!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          PhosphorIconsDuotone.mapPin,
                          size: 16,
                          color: p.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            moment.location!,
                            style: AppTheme.subhead(p.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (moment.notes != null && moment.notes!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      moment.notes!,
                      style: AppTheme.body(p.textPrimary).copyWith(height: 1.7),
                    ),
                  ],
                  if (widget.onNewer != null || widget.onOlder != null) ...[
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: _StepButton(
                            label: '更新一条',
                            icon: PhosphorIconsBold.caretUp,
                            onTap: widget.onNewer,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _StepButton(
                            label: '更早一条',
                            icon: PhosphorIconsBold.caretDown,
                            onTap: widget.onOlder,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.label, required this.icon, this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = onTap == null ? p.textTertiary : p.textPrimary;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: PressScale(
        scale: onTap == null ? 1 : 0.95,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null ? 0.5 : 1,
            child: Container(
              constraints: const BoxConstraints(minHeight: 46),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.footnote(color)
                          .copyWith(fontWeight: FontWeight.w600),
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

class _BigImage extends StatelessWidget {
  const _BigImage({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (!ImageStore.exists(path)) {
      return Container(
        color: p.surfaceAlt,
        child: Center(
          child: Icon(
            PhosphorIconsDuotone.image,
            size: 40,
            color: p.textTertiary,
          ),
        ),
      );
    }
    return SizedBox.expand(
      child: Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(64, 1600),
        errorBuilder: (_, __, ___) => Container(
          color: p.surfaceAlt,
          child: Center(
            child: Icon(
              PhosphorIconsDuotone.image,
              size: 40,
              color: p.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}
