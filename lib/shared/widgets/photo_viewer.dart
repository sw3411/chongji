import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/theme.dart';

/// 全屏大图查看器（支持定位到第 initialIndex 张 + 左右切换 + 双指缩放）。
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
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            onPageChanged: (i) => setState(() => _page = i),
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
          Positioned(
            top: pad.top + 10,
            right: 14,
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
          if (widget.paths.isNotEmpty)
            Positioned(
              bottom: pad.bottom + 18,
              left: 0,
              right: 0,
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
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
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
}
