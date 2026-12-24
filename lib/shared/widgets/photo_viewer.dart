import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/theme.dart';

/// 全屏大图查看器（支持定位到第 initialIndex 张 + 左右切换 + 双指缩放 + 单指垂直下滑关闭）。
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.paths,
    this.initialIndex = 0,
  });

  final List<String> paths;
  final int initialIndex;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late int _page;
  late final PageController _controller;
  final _transformController = TransformationController();
  double _dragOffsetY = 0;
  bool _dragging = false;

  bool get _isZoomed =>
      _transformController.value.getMaxScaleOnAxis() > 1.04;

  @override
  void initState() {
    super.initState();
    _page = widget.paths.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.paths.length - 1);
    _controller = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _transformController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_isZoomed) return;
    setState(() {
      _dragging = true;
      _dragOffsetY += details.delta.dy;
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffsetY.abs() > 96 || velocity.abs() > 680) {
      if (Navigator.of(context).canPop()) {
        context.pop();
      }
      return;
    }
    setState(() {
      _dragging = false;
      _dragOffsetY = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pad = MediaQuery.paddingOf(context);
    final progress = (_dragOffsetY.abs() / 260).clamp(0.0, 1.0);
    final bgAlpha = (1.0 - progress * 0.65).clamp(0.25, 1.0);
    final scale = 1.0 - progress * 0.14;

    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: bgAlpha),
      body: GestureDetector(
        onVerticalDragUpdate: _onVerticalDragUpdate,
        onVerticalDragEnd: _onVerticalDragEnd,
        onVerticalDragCancel: () => setState(() {
          _dragging = false;
          _dragOffsetY = 0;
        }),
        child: Stack(
          children: [
            AnimatedContainer(
              duration: _dragging ? Duration.zero : Motion.fast,
              curve: Motion.curve,
              transform: Matrix4.identity()
                ..translateByDouble(0.0, _dragOffsetY, 0.0, 1.0)
                ..scaleByDouble(scale, scale, 1.0, 1.0),
              transformAlignment: Alignment.center,
              child: PageView.builder(
                controller: _controller,
                onPageChanged: (i) {
                  _transformController.value = Matrix4.identity();
                  setState(() => _page = i);
                },
                itemCount: widget.paths.length,
                itemBuilder: (context, index) {
                  final path = widget.paths[index];
                  if (!ImageStore.exists(path)) {
                    return Center(
                      child: Icon(
                        PhosphorIconsDuotone.image,
                        size: 64,
                        color: cs.outline,
                      ),
                    );
                  }
                  return InteractiveViewer(
                    transformationController:
                        index == _page ? _transformController : null,
                    maxScale: 4,
                    child: Center(
                      child: Image.file(
                        File(path),
                        cacheWidth: 1200,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Icon(
                          PhosphorIconsDuotone.image,
                          size: 64,
                          color: cs.outline,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Positioned(
              top: pad.top + 10,
              right: 14,
              child: AnimatedOpacity(
                duration: Motion.fast,
                opacity: _dragging ? 0.0 : 1.0,
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: IconButton(
                      tooltip: '关闭',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.45),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(PhosphorIconsDuotone.x, size: 20),
                      onPressed: () => context.pop(),
                    ),
                  ),
                ),
              ),
            ),
            if (widget.paths.isNotEmpty)
              Positioned(
                bottom: pad.bottom + 18,
                left: 0,
                right: 0,
                child: AnimatedOpacity(
                  duration: Motion.fast,
                  opacity: _dragging ? 0.0 : 1.0,
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: Text(
                            '${_page + 1} / ${widget.paths.length}',
                            style: AppTheme.caption(Colors.white).copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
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
}
