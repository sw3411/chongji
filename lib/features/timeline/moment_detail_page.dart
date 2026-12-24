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

/// 时刻详情：全屏图文流，上下滑切换上一条/下一条，多图带毛玻璃页码胶囊。
class MomentDetailPage extends ConsumerStatefulWidget {
  const MomentDetailPage({super.key, required this.momentId});

  final String momentId;

  @override
  ConsumerState<MomentDetailPage> createState() => _MomentDetailPageState();
}

class _MomentDetailPageState extends ConsumerState<MomentDetailPage> {
  PageController? _controller;
  int _current = 0;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
    if (_current == 0) _current = initialIndex;

    String petName(String id) {
      for (final p in pets) {
        if (p.id == id) return p.name;
      }
      return '';
    }

    return PageScaffold(
      title: '时刻详情',
      subtitle: sorted.length > 1
          ? '第 ${_current + 1}/${sorted.length} 条 · 上下滑切换'
          : null,
      showBack: true,
      actions: [
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.pencilSimple),
          tooltip: '编辑这条时刻',
          onPressed: _current >= 0 && _current < sorted.length
              ? () => context.push('/moment/${sorted[_current].id}/edit')
              : null,
        ),
      ],
      body: PageView.builder(
        controller: _controller,
        scrollDirection: Axis.vertical,
        onPageChanged: (i) => setState(() => _current = i),
        itemCount: sorted.length,
        itemBuilder: (context, index) => _DetailPage(
          moment: sorted[index],
          petName: petName(sorted[index].petId),
        ),
      ),
    );
  }
}

class _DetailPage extends StatefulWidget {
  const _DetailPage({required this.moment, required this.petName});

  final Moment moment;
  final String petName;

  @override
  State<_DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<_DetailPage> {
  int _photoPage = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final moment = widget.moment;
    final color = momentTypeColor(moment.type, p);
    final photos = moment.imagePaths;
    final (visLabel, visIcon) = switch (moment.visibility) {
      'friends' => ('好友可见', PhosphorIconsDuotone.users),
      'public' => ('全网公开', PhosphorIconsDuotone.globeHemisphereWest),
      'private' => ('仅自己', PhosphorIconsDuotone.lockSimple),
      _ => ('家庭', PhosphorIconsDuotone.house),
    };

    return Column(
      children: [
        Expanded(
          flex: 5,
          child: photos.isEmpty
              ? Container(
                  width: double.infinity,
                  color: color.withValues(alpha: 0.12),
                  child: Icon(
                    momentTypeIcon(moment.type),
                    size: 72,
                    color: color.withValues(alpha: 0.6),
                  ),
                )
              : photos.length == 1
                  ? GestureDetector(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PhotoViewer(paths: photos),
                        ),
                      ),
                      child: Hero(
                        tag: 'moment-cover-${moment.id}',
                        child: _BigImage(path: photos.first),
                      ),
                    )
                  : Stack(
                      children: [
                        PageView.builder(
                          itemCount: photos.length,
                          onPageChanged: (i) => setState(() => _photoPage = i),
                          itemBuilder: (context, i) => GestureDetector(
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => PhotoViewer(
                                  paths: photos,
                                  initialIndex: i,
                                ),
                              ),
                            ),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 2),
                              child: i == 0
                                  ? Hero(
                                      tag: 'moment-cover-${moment.id}',
                                      child: _BigImage(path: photos[i]),
                                    )
                                  : _BigImage(path: photos[i]),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 14,
                          bottom: 14,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.16),
                                  ),
                                ),
                                child: Text(
                                  '${_photoPage + 1} / ${photos.length}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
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
        ),
        Expanded(
          flex: 4,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            PhosphorIconsDuotone.pawPrint,
                            size: 13,
                            color: p.textSecondary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            widget.petName,
                            style: AppTheme.footnote(p.textSecondary),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(moment.title, style: AppTheme.title(p.textPrimary)),
                if (moment.location != null &&
                    moment.location!.isNotEmpty) ...[
                  const SizedBox(height: 8),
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
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      PhosphorIconsDuotone.caretUp,
                      size: 14,
                      color: p.textTertiary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '上滑看更早 · 下滑看更新',
                      style: AppTheme.captionSm(p.textTertiary),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      PhosphorIconsDuotone.caretDown,
                      size: 14,
                      color: p.textTertiary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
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
