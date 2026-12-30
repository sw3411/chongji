import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/features.dart';
import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_social.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import 'memory_flashback.dart';
import 'moment_hero.dart';

/// 时刻：单列杂志 / 双列画廊切换 + 粘性月份头 + 宠物/类型/关键词筛选 + 回忆横幅 + 动态圈。
class TimelinePage extends ConsumerStatefulWidget {
  const TimelinePage({super.key});

  @override
  ConsumerState<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends ConsumerState<TimelinePage> {
  static const _pageSize = 20;

  final _scrollController = ScrollController();
  final _searchCtl = TextEditingController();
  final _flip = GlobalKey<FlipScopeState>();
  int _limit = _pageSize;
  bool _loadingMore = false;
  bool _twoColumn = false;
  bool _showSearch = false;
  String _searchQuery = '';
  String? _petFilter;
  MomentType? _filter;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchCtl.dispose();
    super.dispose();
  }

  /// 改排布或筛选：每张卡从旧位置走到新位置。
  void _relayout(VoidCallback change) {
    HapticFeedback.selectionClick();
    _flip.currentState?.capture();
    setState(change);
  }

  void _onScroll() {
    if (_loadingMore || !_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 600) {
      _loadMore();
    }
  }

  void _loadMore() {
    final moments =
        ref.read(allMomentsProvider).valueOrNull ?? const <Moment>[];
    if (_limit >= moments.length) return;
    setState(() => _loadingMore = true);
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) {
        setState(() {
          _limit += _pageSize;
          _loadingMore = false;
        });
      }
    });
  }

  List<(String, List<Moment>)> _groupMonths(List<Moment> items) {
    final groups = <String, List<Moment>>{};
    for (final m in items) {
      groups.putIfAbsent('${m.date.year}年${m.date.month}月', () => []).add(m);
    }
    return [for (final e in groups.entries) (e.key, e.value)];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final moments =
        ref.watch(allMomentsProvider).valueOrNull ?? const <Moment>[];
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final sorted = [...moments]..sort((a, b) => b.date.compareTo(a.date));
    final presentTypes = {for (final m in sorted) m.type};

    final q = _searchQuery.trim().toLowerCase();
    final filtered = sorted.where((m) {
      if (_petFilter != null && m.petId != _petFilter) return false;
      if (_filter != null && m.type != _filter) return false;
      if (q.isEmpty) return true;
      final hay = [m.title, m.notes ?? '', m.location ?? '']
          .join(' ')
          .toLowerCase();
      return hay.contains(q);
    }).toList();

    final visible = filtered.take(_limit).toList();
    final hasMore = _limit < filtered.length;
    final groups = _groupMonths(visible);
    final flashbacks = findMemoryFlashbacks(sorted);

    String petName(String id) {
      for (final pet in pets) {
        if (pet.id == id) return pet.name;
      }
      return '';
    }

    return PageScaffold(
      title: '时刻',
      actions: [
        const SyncButton(),
        IconButton(
          tooltip: '搜索时刻',
          icon: Icon(
            PhosphorIconsDuotone.magnifyingGlass,
            color: _showSearch ? p.accentText : p.textSecondary,
          ),
          onPressed: () {
            setState(() {
              _showSearch = !_showSearch;
              if (!_showSearch) {
                _searchCtl.clear();
                _searchQuery = '';
              }
            });
          },
        ),
        IconButton(
          tooltip: _twoColumn ? '切换大图流' : '切换双列画廊',
          icon: Icon(
            _twoColumn
                ? PhosphorIconsDuotone.rows
                : PhosphorIconsDuotone.squaresFour,
            color: p.textSecondary,
          ),
          onPressed: () => _relayout(() => _twoColumn = !_twoColumn),
        ),
        const SizedBox(width: 4),
      ],
      floatingActionButton: PressScale(
        child: FloatingActionButton(
          onPressed: () => context.push('/moment/new'),
          tooltip: '记录时刻',
          child: const Icon(PhosphorIconsDuotone.plus),
        ),
      ),
      body: sorted.isEmpty
          ? EmptyView(
              icon: PhosphorIconsDuotone.camera,
              title: '还没有时刻',
              subtitle: '生日、游玩、美容、纪念日…\n用照片记录值得纪念的日子',
              action: FilledButton.icon(
                onPressed: () => context.push('/moment/new'),
                icon: const Icon(PhosphorIconsDuotone.plus),
                label: const Text('记录第一个时刻'),
              ),
            )
          : RefreshIndicator.adaptive(
              onRefresh: () => manualSyncCurrentPet(ref, context),
              child: FlipScope(
                key: _flip,
                child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (_showSearch)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: TextField(
                          controller: _searchCtl,
                          autofocus: true,
                          onChanged: (v) => setState(() {
                            _searchQuery = v;
                            _limit = _pageSize;
                          }),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '搜索标题、地点或记录内容…',
                            prefixIcon: const Icon(
                              PhosphorIconsDuotone.magnifyingGlass,
                              size: 18,
                            ),
                            suffixIcon: _searchQuery.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(
                                      PhosphorIconsDuotone.x,
                                      size: 16,
                                    ),
                                    onPressed: () {
                                      _searchCtl.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  ),
                          ),
                          style: AppTheme.subhead(p.textPrimary),
                        ),
                      ),
                    ),
                  if (kSocialEnabled)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 6, 16, 8),
                      child: _SocialEntry(),
                    ),
                  ),
                  if (flashbacks.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                        child: _TimelineFlashbackCard(
                          moment: flashbacks.first,
                          petName: petName(flashbacks.first.petId),
                        ),
                      ),
                    ),
                  if (pets.length > 1)
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                          children: [
                            SelectChip(
                              '全部宠物',
                              selected: _petFilter == null,
                              onSelected: (_) => _relayout(() {
                                _petFilter = null;
                                _limit = _pageSize;
                              }),
                            ),
                            const SizedBox(width: 8),
                            for (final pet in pets) ...[
                              SelectChip(
                                pet.name,
                                selected: _petFilter == pet.id,
                                onSelected: (_) => _relayout(() {
                                  _petFilter =
                                      _petFilter == pet.id ? null : pet.id;
                                  _limit = _pageSize;
                                }),
                              ),
                              const SizedBox(width: 8),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (presentTypes.length > 1 || _filter != null)
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                          children: [
                            SelectChip(
                              '全部',
                              selected: _filter == null,
                              onSelected: (_) => _relayout(() {
                                _filter = null;
                                _limit = _pageSize;
                              }),
                            ),
                            const SizedBox(width: 8),
                            for (final t in MomentType.values)
                              if (presentTypes.contains(t)) ...[
                                SelectChip(
                                  t.label,
                                  icon: momentTypeIcon(t),
                                  selected: _filter == t,
                                  color: momentTypeColor(t, p),
                                  onSelected: (_) => _relayout(() {
                                    _filter = _filter == t ? null : t;
                                    _limit = _pageSize;
                                  }),
                                ),
                                const SizedBox(width: 8),
                              ],
                          ],
                        ),
                      ),
                    ),
                  if (groups.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyView(
                        icon: PhosphorIconsDuotone.magnifyingGlass,
                        title: '没有找到匹配的时刻',
                        subtitle: '换个筛选条件或关键词试试',
                      ),
                    )
                  else
                    for (final (label, items) in groups) ...[
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _MonthHeaderDelegate(label),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                        sliver: SliverMasonryGrid.count(
                          crossAxisCount: _twoColumn ? 2 : 1,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 12,
                          childCount: items.length,
                          itemBuilder: (context, i) => FlipItem(
                            id: items[i].id,
                            child: _MomentCell(
                              entranceIndex: i,
                              moment: items[i],
                              petName: petName(items[i].petId),
                              compact: _twoColumn,
                            ),
                          ),
                        ),
                      ),
                    ],
                  if (hasMore || _loadingMore)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: _LoadMoreCell(
                          loading: _loadingMore,
                          onTap: _loadMore,
                        ),
                      ),
                    ),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 104)),
                ],
                ),
              ),
            ),
    );
  }
}

class _TimelineFlashbackCard extends StatelessWidget {
  const _TimelineFlashbackCard({
    required this.moment,
    required this.petName,
  });

  final Moment moment;
  final String petName;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final yearsAgo = DateTime.now().year - moment.date.year;
    final thumb = moment.imagePaths.firstOrNull;
    return InkWell(
      onTap: () => context.push('/moment/${moment.id}/detail'),
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.goldSoft,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          border: Border.all(
            color: p.gold.withValues(alpha: 0.35),
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            if (thumb != null && ImageStore.exists(thumb))
              LocalImage(thumb, size: 48, borderRadius: 10)
            else
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.gold.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(PhosphorIconsDuotone.sparkle, color: p.goldText),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$yearsAgo 年前的今天${petName.isEmpty ? '' : ' · $petName'}',
                    style: AppTheme.captionSm(p.goldText).copyWith(
                      fontWeight: FontWeight.w700,
                    ),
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
            Icon(PhosphorIconsBold.caretRight, size: 16, color: p.goldText),
          ],
        ),
      ),
    );
  }
}

class _MonthHeaderDelegate extends SliverPersistentHeaderDelegate {
  _MonthHeaderDelegate(this.text);

  final String text;

  @override
  double get minExtent => 36;

  @override
  double get maxExtent => 36;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final p = context.palette;
    return Container(
      color: p.canvas,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
      child: Text(
        text,
        style: AppTheme.label(p.textSecondary).copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_MonthHeaderDelegate oldDelegate) =>
      oldDelegate.text != text;
}

class _LoadMoreCell extends StatelessWidget {
  const _LoadMoreCell({required this.loading, this.onTap});

  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Center(
          child: loading
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.accentText,
                  ),
                )
              : Text('加载更多', style: AppTheme.footnote(p.textSecondary)),
        ),
      ),
    );
  }
}

final _entrancePlayed = <String>{};
const _entranceCacheLimit = 200;

class _MomentCell extends StatefulWidget {
  const _MomentCell({
    required this.moment,
    required this.petName,
    this.entranceIndex = 0,
    this.compact = false,
  });

  final Moment moment;
  final String petName;
  final int entranceIndex;
  final bool compact;

  @override
  State<_MomentCell> createState() => _MomentCellState();
}

class _MomentCellState extends State<_MomentCell> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    final id = widget.moment.id;
    if (_entrancePlayed.contains(id)) {
      _shown = true;
    } else {
      if (_entrancePlayed.length >= _entranceCacheLimit) {
        _entrancePlayed.clear();
      }
      _entrancePlayed.add(id);
      Future.delayed(
        Duration(milliseconds: 45 * widget.entranceIndex.clamp(0, 7)),
        () {
          if (mounted) setState(() => _shown = true);
        },
      );
    }
  }

  Moment get moment => widget.moment;
  String get petName => widget.petName;

  (String, IconData, Color) _visibilityBadge(ChongjiPalette p) =>
      switch (moment.visibility) {
        'friends' => ('好友', PhosphorIconsDuotone.users, p.info),
        'public' => ('全网', PhosphorIconsDuotone.globeHemisphereWest, p.goldText),
        'private' => ('仅自己', PhosphorIconsDuotone.lockSimple, p.textTertiary),
        _ => ('家庭', PhosphorIconsDuotone.house, p.textTertiary),
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = momentTypeColor(moment.type, p);
    final photos = moment.imagePaths;
    final (visLabel, visIcon, visColor) = _visibilityBadge(p);

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: _shown ? 1 : 0),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
      child: PressScale(
        scale: 0.97,
        child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/moment/${moment.id}/detail'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (photos.isNotEmpty)
                Stack(
                  children: [
                    MomentHero(
                      id: moment.id,
                      radius: AppTheme.cardRadius,
                      child: _CoverImage(
                        path: photos.first,
                        compact: widget.compact,
                      ),
                    ),
                    if (photos.length > 1)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                PhosphorIconsDuotone.images,
                                size: 12,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '${photos.length}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                )
              else
                Container(
                  height: widget.compact ? 72 : 92,
                  width: double.infinity,
                  color: color.withValues(alpha: 0.14),
                  child: Icon(
                    momentTypeIcon(moment.type),
                    size: widget.compact ? 28 : 34,
                    color: color.withValues(alpha: 0.72),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      moment.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.cardTitle(p.textPrimary).copyWith(
                        fontSize: widget.compact ? 14 : 15.5,
                      ),
                    ),
                    if (moment.notes != null && moment.notes!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        moment.notes!,
                        maxLines: widget.compact ? 2 : 4,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.caption(p.textSecondary),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          momentTypeIcon(moment.type),
                          size: 13,
                          color: color,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${moment.type.label}'
                            '${moment.location != null && moment.location!.isNotEmpty ? " · ${moment.location}" : ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.captionSm(color).copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        DatePill(
                          '${moment.date.month}/${moment.date.day}',
                          color: color,
                          compact: true,
                        ),
                        const SizedBox(width: 6),
                        Icon(visIcon, size: 12, color: visColor),
                        const SizedBox(width: 2),
                        Text(visLabel, style: AppTheme.captionSm(visColor)),
                        const SizedBox(width: 6),
                        if (petName.isNotEmpty)
                          Expanded(
                            child: Text(
                              petName,
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.captionSm(p.textSecondary),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _CoverImage extends StatelessWidget {
  const _CoverImage({required this.path, this.compact = false});

  final String path;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final placeholder = Container(
      height: compact ? 120 : 160,
      color: p.surfaceAlt,
      child: Center(
        child: Icon(PhosphorIconsDuotone.image, color: p.textTertiary),
      ),
    );
    if (!ImageStore.exists(path)) return placeholder;
    final w = MediaQuery.sizeOf(context).width;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: compact ? w * 0.8 : w * 1.4,
      ),
      child: Image.file(
        File(path),
        width: double.infinity,
        fit: BoxFit.cover,
        // 单列双列用同一尺寸解码，切换排布时照片不会闪白。
        cacheWidth: (w * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(64, 1200),
        errorBuilder: (_, __, ___) => placeholder,
      ),
    );
  }
}

/// 动态圈入口：有新申请 / 互动时亮红点并改写副文案。
class _SocialEntry extends ConsumerWidget {
  const _SocialEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final hasNews = ref.watch(socialDotProvider).valueOrNull ?? false;
    return PressScale(
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/social/feed'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Badge(
                  isLabelVisible: hasNews,
                  backgroundColor: p.danger,
                  smallSize: 9,
                  child: Icon(
                    PhosphorIconsDuotone.globeHemisphereWest,
                    size: 22,
                    color: p.accentText,
                  ),
                ),
                const SizedBox(width: 12),
                Text('动态圈', style: AppTheme.cardTitle(p.textPrimary)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hasNews ? '有新的好友申请或互动' : '看看朋友们的宠物时刻',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.footnote(
                      hasNews ? p.danger : p.textSecondary,
                    ),
                  ),
                ),
                Icon(
                  PhosphorIconsBold.caretRight,
                  size: 14,
                  color: p.textTertiary,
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
