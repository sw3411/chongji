import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/photo_viewer.dart';

/// 时刻详情：上图下文，上下滑切换前后的时刻，多图左右滑。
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
        title: '时刻',
        showBack: true,
        body: EmptyView(
          icon: PhosphorIconsDuotone.camera,
          title: '这条时刻不存在',
          subtitle: '可能已被删除',
        ),
      );
    }
    if (_controller == null) {
      _controller = PageController(initialPage: initialIndex);
      _current = initialIndex;
    }

    String petName(String id) {
      for (final p in pets) {
        if (p.id == id) return p.name;
      }
      return '';
    }

    return PageScaffold(
      title: _dateText(sorted[_current.clamp(0, sorted.length - 1)].date),
      subtitle: sorted.length > 1 ? '上下滑看前后的时刻' : null,
      showBack: true,
      actions: [
        IconButton(
          icon: const Icon(PhosphorIconsRegular.pencilSimple),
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

String _dateText(DateTime d) =>
    '${d.year == DateTime.now().year ? '' : '${d.year}年'}${d.month}月${d.day}日';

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
    final photos = moment.imagePaths;
    final seen = switch (moment.visibility) {
      'friends' => '好友可见',
      'public' => '所有人可见',
      'private' => '只有自己可见',
      _ => '家人可见',
    };
    final facts = [
      if (widget.petName.isNotEmpty) ('主角', widget.petName),
      ('类型', moment.type.label),
      if (moment.location?.trim().isNotEmpty ?? false)
        ('地点', moment.location!.trim()),
      ('谁能看', seen),
    ];

    return Column(
      children: [
        if (photos.isNotEmpty)
          Expanded(
            flex: 6,
            child: photos.length == 1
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
                              builder: (_) =>
                                  PhotoViewer(paths: photos, initialIndex: i),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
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
                        right: 12,
                        bottom: 12,
                        child: Container(
                          decoration: const ShapeDecoration(
                            color: Colors.black45,
                            shape: StadiumBorder(),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          child: Text(
                            '${_photoPage + 1} / ${photos.length}',
                            style: AppTheme.bigNumber(Colors.white, size: 15),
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
                Text(
                  moment.title,
                  style: AppTheme.largeTitle(p.textPrimary, size: 24),
                ),
                if (moment.notes?.trim().isNotEmpty ?? false) ...[
                  const SizedBox(height: 8),
                  Text(
                    moment.notes!.trim(),
                    style: AppTheme.body(
                      p.textPrimary,
                    ).copyWith(fontSize: 16, height: 1.6),
                  ),
                ],
                const SizedBox(height: 16),
                SoftCard(
                  children: [
                    for (final (label, text) in facts)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(minWidth: 72),
                              child: Text(
                                label,
                                style: AppTheme.subhead(p.textSecondary),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                text,
                                style: AppTheme.subhead(p.textPrimary),
                              ),
                            ),
                          ],
                        ),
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
        cacheWidth:
            (MediaQuery.sizeOf(context).width *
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
