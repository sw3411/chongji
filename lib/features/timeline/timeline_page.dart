import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/collar.dart';
import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_social.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';
import 'memory_flashback.dart';

/// 时刻：按月翻的相册。照片铺满，角上写日期；没有照片的时刻排在月末成行。
class TimelinePage extends ConsumerStatefulWidget {
  const TimelinePage({super.key});

  @override
  ConsumerState<TimelinePage> createState() => _TimelinePageState();
}

/// 一个月的时刻，已按版面排好。
class AlbumMonth {
  AlbumMonth(this.year, this.month, List<Moment> items)
    : photos = [
        for (final m in items)
          if (m.imagePaths.isNotEmpty) m,
      ],
      notes = [
        for (final m in items)
          if (m.imagePaths.isEmpty) m,
      ];

  final int year;
  final int month;
  final List<Moment> photos;
  final List<Moment> notes;

  /// 照片分行：第一张独占一行，其余两两一行，落单的也独占一行。
  List<List<Moment>> get rows => [
    if (photos.isNotEmpty) [photos.first],
    for (var i = 1; i < photos.length; i += 2)
      photos.sublist(i, i + 2 > photos.length ? photos.length : i + 2),
  ];
}

/// 按日期从新到旧分月；同一天的保持原有先后。
List<AlbumMonth> groupAlbum(List<Moment> newestFirst) {
  final groups = <(int, int), List<Moment>>{};
  for (final m in newestFirst) {
    groups.putIfAbsent((m.date.year, m.date.month), () => []).add(m);
  }
  return [
    for (final e in groups.entries) AlbumMonth(e.key.$1, e.key.$2, e.value),
  ];
}

class _TimelinePageState extends ConsumerState<TimelinePage> {
  final _searchCtl = TextEditingController();
  bool _searching = false;
  String _query = '';
  String? _petId;
  MomentType? _type;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  void _closeSearch() => setState(() {
    _searching = false;
    _searchCtl.clear();
    _query = '';
    _petId = null;
    _type = null;
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final moments =
        ref.watch(allMomentsProvider).valueOrNull ?? const <Moment>[];
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final sorted = [...moments]..sort((a, b) => b.date.compareTo(a.date));

    final q = _query.trim().toLowerCase();
    final shown = sorted.where((m) {
      if (_petId != null && m.petId != _petId) return false;
      if (_type != null && m.type != _type) return false;
      return q.isEmpty ||
          [
            m.title,
            m.notes,
            m.location,
          ].whereType<String>().join(' ').toLowerCase().contains(q);
    }).toList();
    final months = groupAlbum(shown);
    final flashback = _searching
        ? null
        : findMemoryFlashbacks(sorted).firstOrNull;
    final names = {for (final pet in pets) pet.id: pet.name};
    // 只有一只宠物时不必用颜色区分。
    final colorful = pets.length > 1;

    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (_searching)
              _SearchPanel(
                controller: _searchCtl,
                pets: pets,
                types: {for (final m in sorted) m.type},
                petId: _petId,
                type: _type,
                onQuery: (v) => setState(() => _query = v),
                onPet: (v) => setState(() => _petId = v),
                onType: (v) => setState(() => _type = v),
                onClose: _closeSearch,
              ),
            Expanded(
              child: Stack(
                children: [
                  RefreshIndicator.adaptive(
                    onRefresh: () => manualSyncCurrentPet(ref, context),
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        if (months.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: _searching
                                ? const EmptyView(
                                    icon: PhosphorIconsDuotone.magnifyingGlass,
                                    title: '没有找到',
                                    subtitle: '换个词，或者少选一个条件',
                                  )
                                : EmptyView(
                                    icon: PhosphorIconsDuotone.camera,
                                    title: '还没有照片',
                                    subtitle: '拍一张它现在的样子，相册从今天开始',
                                    action: FilledButton(
                                      onPressed: () =>
                                          context.push('/record?type=photo'),
                                      child: const Text('记第一张'),
                                    ),
                                  ),
                          ),
                        for (final (i, month) in months.indexed)
                          SliverMainAxisGroup(
                            slivers: [
                              SliverPersistentHeader(
                                pinned: true,
                                delegate: _MonthHeader(
                                  month,
                                  MediaQuery.textScalerOf(context),
                                ),
                              ),
                              if (i == 0 && flashback != null)
                                SliverToBoxAdapter(
                                  child: _FlashbackRow(
                                    moment: flashback,
                                    petName: names[flashback.petId] ?? '',
                                  ),
                                ),
                              _MonthBody(month: month, colorful: colorful),
                            ],
                          ),
                        const SliverPadding(
                          padding: EdgeInsets.only(bottom: 32),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 16,
                    child: Row(
                      children: [
                        if (!_searching && sorted.isNotEmpty) ...[
                          IconButton(
                            style: IconButton.styleFrom(
                              backgroundColor: p.surface,
                              fixedSize: const Size(44, 44),
                              shape: const CircleBorder(),
                            ),
                            tooltip: '搜索时刻',
                            icon: Icon(
                              PhosphorIconsBold.magnifyingGlass,
                              size: 20,
                              color: p.textPrimary,
                            ),
                            onPressed: () => setState(() => _searching = true),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (!_searching) const _FriendsPill(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 搜索与筛选；收起时一并清空，不留看不见的条件。
class _SearchPanel extends StatelessWidget {
  const _SearchPanel({
    required this.controller,
    required this.pets,
    required this.types,
    required this.petId,
    required this.type,
    required this.onQuery,
    required this.onPet,
    required this.onType,
    required this.onClose,
  });

  final TextEditingController controller;
  final List<Pet> pets;
  final Set<MomentType> types;
  final String? petId;
  final MomentType? type;
  final ValueChanged<String> onQuery;
  final ValueChanged<String?> onPet;
  final ValueChanged<MomentType?> onType;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget chips(List<Widget> children) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        children: [
          for (final c in children)
            Padding(padding: const EdgeInsets.only(right: 8), child: c),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: onQuery,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '搜标题、地点或内容',
                    prefixIcon: Icon(
                      PhosphorIconsRegular.magnifyingGlass,
                      size: 20,
                    ),
                  ),
                  style: AppTheme.body(p.textPrimary),
                ),
              ),
              TextButton(onPressed: onClose, child: const Text('取消')),
            ],
          ),
        ),
        if (pets.length > 1)
          chips([
            for (final pet in pets)
              SelectChip(
                pet.name,
                selected: petId == pet.id,
                onSelected: (_) => onPet(petId == pet.id ? null : pet.id),
              ),
          ]),
        if (types.length > 1)
          chips([
            for (final t in MomentType.values)
              if (types.contains(t))
                SelectChip(
                  t.label,
                  selected: type == t,
                  onSelected: (_) => onType(type == t ? null : t),
                ),
          ]),
        const SizedBox(height: 4),
      ],
    );
  }
}

/// 停在顶上的月份，翻到哪月就是哪月。
class _MonthHeader extends SliverPersistentHeaderDelegate {
  _MonthHeader(this.month, this.scaler);

  final AlbumMonth month;
  final TextScaler scaler;

  @override
  double get minExtent => scaler.scale(44) + 16;

  @override
  double get maxExtent => minExtent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final p = context.palette;
    return Container(
      color: p.canvas,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: 20),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${month.month}',
              style: AppTheme.displayNumber(p.textPrimary, size: 40),
            ),
            TextSpan(
              text: month.year == DateTime.now().year
                  ? ' 月'
                  : ' 月  ${month.year}',
              style: AppTheme.cardTitle(p.textPrimary),
            ),
          ],
        ),
        maxLines: 1,
        semanticsLabel: '${month.year}年${month.month}月',
      ),
    );
  }

  @override
  bool shouldRebuild(_MonthHeader old) =>
      old.month.year != month.year ||
      old.month.month != month.month ||
      old.scaler != scaler;
}

class _MonthBody extends StatelessWidget {
  const _MonthBody({required this.month, required this.colorful});

  final AlbumMonth month;
  final bool colorful;

  static const double _gap = 10;
  static const double _side = 16;

  @override
  Widget build(BuildContext context) {
    final rows = month.rows;
    return SliverList.builder(
      itemCount: rows.length + month.notes.length,
      itemBuilder: (context, i) {
        if (i >= rows.length) {
          return _NoteRow(moment: month.notes[i - rows.length]);
        }
        final row = rows[i];
        final width = MediaQuery.sizeOf(context).width - _side * 2;
        if (row.length == 1) {
          final m = row.first;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _side),
                child: SizedBox(
                  height: width * 0.75,
                  child: _PhotoTile(moment: m, colorful: colorful),
                ),
              ),
              _Caption(moment: m),
            ],
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(_side, 0, _side, _gap),
          child: SizedBox(
            height: (width - _gap) / 2,
            child: Row(
              children: [
                Expanded(
                  child: _PhotoTile(moment: row[0], colorful: colorful),
                ),
                const SizedBox(width: _gap),
                Expanded(
                  child: _PhotoTile(moment: row[1], colorful: colorful),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 一张照片：左下角是日期，几只宠物时用各自的项圈色打底。
class _PhotoTile extends ConsumerWidget {
  const _PhotoTile({required this.moment, required this.colorful});

  final Moment moment;
  final bool colorful;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final tag = colorful
        ? ref.watch(petCollarProvider(moment.petId)).fill
        : p.canvas;
    final count = moment.imagePaths.length;
    void open() => context.push('/moment/${moment.id}/detail');
    return Semantics(
      button: true,
      label:
          '${moment.date.month}月${moment.date.day}日，${moment.title}'
          '${count > 1 ? '，$count 张照片' : ''}',
      onTap: open,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: open,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Hero(
              tag: 'moment-cover-${moment.id}',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                child: _Cover(path: moment.imagePaths.first),
              ),
            ),
            Positioned(
              left: 10,
              bottom: 10,
              child: Container(
                constraints: const BoxConstraints(minWidth: 36),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: ShapeDecoration(
                  color: tag,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  '${moment.date.day}',
                  textAlign: TextAlign.center,
                  style: AppTheme.bigNumber(
                    colorful ? AppTheme.onFill : p.textPrimary,
                  ),
                ),
              ),
            ),
            if (count > 1)
              Positioned(
                right: 10,
                bottom: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: const ShapeDecoration(
                    color: Colors.black45,
                    shape: StadiumBorder(),
                  ),
                  child: Text(
                    '$count 张',
                    style: AppTheme.captionSm(Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final missing = ColoredBox(
      color: p.surfaceAlt,
      child: Center(
        child: Icon(PhosphorIconsRegular.image, color: p.textTertiary),
      ),
    );
    if (!ImageStore.exists(path)) return missing;
    return LayoutBuilder(
      builder: (context, box) => Image.file(
        File(path),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        // 按格子宽度解码，留一点余量给比格子更宽的横图。
        cacheWidth:
            (box.maxWidth * 1.3 * MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(64, 1400),
        errorBuilder: (_, __, ___) => missing,
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({required this.moment});

  final Moment moment;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final notes = moment.notes?.trim() ?? '';
    return InkWell(
      onTap: () => context.push('/moment/${moment.id}/detail'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 10, 22, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(moment.title, style: AppTheme.cardTitle(p.textPrimary)),
            if (notes.isNotEmpty)
              Text(
                notes,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.body(p.textSecondary),
              ),
          ],
        ),
      ),
    );
  }
}

/// 没有照片的时刻：日期加文字。
class _NoteRow extends StatelessWidget {
  const _NoteRow({required this.moment});

  final Moment moment;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final notes = moment.notes?.trim() ?? '';
    return InkWell(
      onTap: () => context.push('/moment/${moment.id}/detail'),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44),
              child: Text(
                '${moment.date.day}',
                style: AppTheme.bigNumber(p.textPrimary),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(moment.title, style: AppTheme.cardTitle(p.textPrimary)),
                  if (notes.isNotEmpty)
                    Text(
                      notes,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.subhead(p.textSecondary),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 往年今天。
class _FlashbackRow extends StatelessWidget {
  const _FlashbackRow({required this.moment, required this.petName});

  final Moment moment;
  final String petName;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final years = DateTime.now().year - moment.date.year;
    return InkWell(
      onTap: () => context.push('/moment/${moment.id}/detail'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                child: _Cover(path: moment.imagePaths.first),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$years 年前的今天',
                    style: AppTheme.cardTitle(p.textPrimary),
                  ),
                  Text(
                    petName.isEmpty ? moment.title : '$petName，${moment.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.subhead(p.textSecondary),
                  ),
                ],
              ),
            ),
            Icon(
              PhosphorIconsBold.caretRight,
              size: 15,
              color: p.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 朋友动态入口；有新申请或互动时前面多一个黄点。
class _FriendsPill extends ConsumerWidget {
  const _FriendsPill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final news = ref.watch(socialDotProvider).valueOrNull ?? false;
    void open() => context.push('/social/feed');
    return Semantics(
      button: true,
      label: news ? '朋友动态，有新消息' : '朋友动态',
      onTap: open,
      excludeSemantics: true,
      child: Material(
        color: p.surfaceAlt,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (news) ...[
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: p.due,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppTheme.ink, width: 1.5),
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Text(
                  '朋友动态',
                  style: AppTheme.body(
                    p.textPrimary,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final socialDotProvider = FutureProvider.autoDispose<bool>((ref) async {
  final cb = ref.watch(cbClientProvider);
  if (!cb.isLoggedIn) return false;
  try {
    final social = CbSocial(cb);
    final pending = await social.pendingRequests();
    if (pending.isNotEmpty) return true;
    final inter = await social.interactions();
    return inter.isNotEmpty;
  } catch (_) {
    return false;
  }
});
