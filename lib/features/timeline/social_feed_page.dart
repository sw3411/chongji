import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_client.dart';
import '../../core/cloud/cb_social.dart';
import '../../shared/widgets/common.dart';

/// 社交动态页：三档 feed（好友/全网）+ 点赞评论。
/// 家庭时刻仍走原时间线页（E2E）；本页只展示社交层（朋友/全网公开）。
class SocialFeedPage extends ConsumerStatefulWidget {
  const SocialFeedPage({super.key, this.ownerSub, this.ownerName});

  /// 好友主页模式：只看该用户的动态（null=正常 feed）。
  final String? ownerSub;
  final String? ownerName;

  @override
  ConsumerState<SocialFeedPage> createState() => _SocialFeedPageState();
}

class _SocialFeedPageState extends ConsumerState<SocialFeedPage> {
  int _tab = 0; // 0=好友 1=全网
  List<Map<String, dynamic>>? _feed;
  bool _loading = false;
  String? _error;
  int _pendingCount = 0; // 待处理好友申请数（徽标）

  CbSocial get _social => CbSocial(ref.read(cbClientProvider));

  Future<void> _loadPending() async {
    try {
      final list = await _social.pendingRequests();
      if (mounted) setState(() => _pendingCount = list.length);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // 顺带拉好友申请数（徽标显示）。
    unawaited(_loadPending());
    try {
      final rows = _isProfile
          ? await _social.momentsOf(widget.ownerSub!)
          : await _social.feed(_tab == 0 ? 'friends' : 'public');
      if (mounted) setState(() => _feed = rows);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is CbException ? e.message : '加载失败，请先登录');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _isProfile => widget.ownerSub != null;

  @override
  Widget build(BuildContext context) {
    if (_isProfile) {
      // 好友主页：单列表（TA 的全部公开动态）。
      return Scaffold(
        appBar: AppBar(title: Text(widget.ownerName ?? 'TA 的动态')),
        body: _error != null
            ? EmptyView(
                icon: PhosphorIconsDuotone.wifiSlash,
                title: '暂时看不了',
                subtitle: '$_error',
                action: FilledButton(
                  onPressed: () => _load(),
                  child: const Text('重试'),
                ),
              )
            : RefreshIndicator.adaptive(
                onRefresh: _load,
                child: _loading && _feed == null
                    ? const Center(child: CircularProgressIndicator())
                    : (_feed?.isEmpty ?? true)
                    ? ListView(
                        children: const [
                          SizedBox(height: 120),
                          EmptyView(
                            icon: PhosphorIconsDuotone.cat,
                            title: 'TA 还没有公开动态',
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: _feed!.length,
                        itemBuilder: (_, i) =>
                            _MomentCard(row: _feed![i], onChanged: _load),
                      ),
              ),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('动态圈'),
          actions: [
            // 互动通知：被赞/被评。
            IconButton(
              tooltip: '互动通知',
              icon: const Icon(PhosphorIconsDuotone.bell),
              onPressed: () => context.push('/social/interactions'),
            ),
            // 好友入口：有待处理申请时带数字徽标。
            Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  tooltip: '好友',
                  icon: const Icon(PhosphorIconsDuotone.usersThree),
                  onPressed: () async {
                    await context.push('/social/friends');
                    _loadPending(); // 从好友页返回后刷新徽标
                  },
                ),
                if (_pendingCount > 0)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.all(3.5),
                      decoration: const BoxDecoration(
                        color: Color(0xFFE25B55),
                        shape: BoxShape.circle,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      child: Text(
                        '$_pendingCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          bottom: TabBar(
            onTap: (i) {
              _tab = i;
              _load();
            },
            tabs: const [
              Tab(text: '好友'),
              Tab(text: '全网'),
            ],
          ),
        ),
        body: _error != null
            ? EmptyView(
                icon: PhosphorIconsDuotone.wifiSlash,
                title: '暂时看不了动态',
                subtitle: '$_error\n手机号登录后即可使用社交功能',
                action: FilledButton(
                  onPressed: () => _load(),
                  child: const Text('重试'),
                ),
              )
            : RefreshIndicator.adaptive(
                onRefresh: _load,
                child: _loading && _feed == null
                    ? const Center(child: CircularProgressIndicator())
                    : (_feed?.isEmpty ?? true)
                    ? ListView(
                        children: [
                          const SizedBox(height: 120),
                          EmptyView(
                            icon: PhosphorIconsDuotone.cat,
                            title: '还没有动态',
                            subtitle: _tab == 0
                                ? '发一条「朋友」或「全网」可见的时刻\n或先加几个好友'
                                : '发一条「全网公开」的时刻\n就会出现在这里',
                            action: _tab == 0
                                ? OutlinedButton(
                                    onPressed: () async {
                                      await context.push('/social/friends');
                                      _loadPending();
                                      _load();
                                    },
                                    child: const Text('去加好友'),
                                  )
                                : null,
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: _feed!.length,
                        itemBuilder: (_, i) =>
                            _MomentCard(row: _feed![i], onChanged: _load),
                      ),
              ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => context.push('/moment/new'),
          icon: const Icon(PhosphorIconsDuotone.plus),
          label: const Text('发动态'),
        ),
      ),
    );
  }
}

/// 单条动态卡：作者/宠物名/正文/点赞/评论。
class _MomentCard extends ConsumerStatefulWidget {
  const _MomentCard({required this.row, required this.onChanged});

  final Map<String, dynamic> row;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_MomentCard> createState() => _MomentCardState();
}

class _MomentCardState extends ConsumerState<_MomentCard> {
  late int _likeCount;
  late int _commentCount;
  bool? _liked; // null=未查询
  bool _expanded = false; // 评论区展开
  bool _busy = false;
  List<Map<String, dynamic>>? _comments;
  final _commentCtl = TextEditingController();

  List<String>? _imagesB64; // 懒加载的动态图（base64）

  @override
  void initState() {
    super.initState();
    _syncRowCounters();
    _checkLiked();
    _loadImages();
  }

  /// 以列表行数据为准同步计数（点赞/评论数由 feed 拉回）。
  void _syncRowCounters() {
    _likeCount = (widget.row['likeCount'] as num?)?.toInt() ?? 0;
    _commentCount = (widget.row['commentCount'] as num?)?.toInt() ?? 0;
  }

  /// 列表刷新后 ListView 会复用 State：行数据变了要同步。
  /// 换了另一条动态（id 变化）则把本卡的所有异步状态清空重拉，
  /// 否则会显示上一条动态的点赞态/评论/图片。
  @override
  void didUpdateWidget(covariant _MomentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row['id'] != widget.row['id']) {
      _liked = null;
      _comments = null;
      _expanded = false;
      _imagesB64 = null;
      _syncRowCounters();
      _checkLiked();
      _loadImages();
    } else if (oldWidget.row['likeCount'] != widget.row['likeCount'] ||
        oldWidget.row['commentCount'] != widget.row['commentCount']) {
      _syncRowCounters();
    }
  }

  Future<void> _loadImages() async {
    try {
      final imgs = await CbSocial(
        ref.read(cbClientProvider),
      ).imagesOf(widget.row['id'] as String);
      if (mounted && imgs.isNotEmpty) setState(() => _imagesB64 = imgs);
    } catch (_) {}
  }

  /// 全屏大图预览：可双指缩放，左右翻页（base64 图片）。
  void _openGallery(BuildContext context, List<String> urls, int initial) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, __, ___) =>
            _GalleryViewer(urls: urls, initial: initial),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  Future<void> _checkLiked() async {
    try {
      final liked = await CbSocial(
        ref.read(cbClientProvider),
      ).isLiked(widget.row['id'] as String);
      if (mounted) setState(() => _liked = liked);
    } catch (_) {}
  }

  Future<void> _toggleLike() async {
    if (_busy) return;
    if (_liked == null) {
      // 点赞态还没查回来：给个反馈，别让用户以为按钮坏了。
      showAutoToast(context, '正在加载，请稍候再试');
      return;
    }
    setState(() => _busy = true);
    try {
      final liked = await CbSocial(
        ref.read(cbClientProvider),
      ).toggleLike(widget.row['id'] as String, _likeCount);
      if (mounted) {
        setState(() {
          _liked = liked;
          _likeCount += liked ? 1 : -1;
        });
      }
    } catch (e) {
      if (mounted) {
        showAutoToast(context, e is CbException ? e.message : '操作失败');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadComments() async {
    try {
      final list = await CbSocial(
        ref.read(cbClientProvider),
      ).comments(widget.row['id'] as String);
      if (mounted) {
        setState(() {
          _comments = list;
          // 评论数用服务端实际行数校准（列表行里的 commentCount 可能是旧值）。
          _commentCount = list.length;
        });
      }
    } catch (e) {
      if (mounted) {
        showAutoToast(context, e is CbException ? e.message : '评论加载失败');
      }
    }
  }

  Future<void> _sendComment() async {
    final text = _commentCtl.text.trim();
    if (text.isEmpty) return;
    setState(() => _busy = true);
    try {
      await CbSocial(
        ref.read(cbClientProvider),
      ).addComment(widget.row['id'] as String, text);
      _commentCtl.clear();
      await _loadComments();
    } catch (e) {
      if (mounted) {
        showAutoToast(context, e is CbException ? e.message : '评论失败');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 删除自己的动态（二次确认 → 云端级联删除 → 刷新列表）。
  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条动态？'),
        content: const Text('点赞和评论会一并删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await CbSocial(
        ref.read(cbClientProvider),
      ).deleteMoment(widget.row['id'] as String);
      if (mounted) showAutoToast(context, '已删除动态');
      await widget.onChanged();
    } catch (e) {
      if (mounted) {
        showAutoToast(context, e is CbException ? e.message : '删除失败，请稍后重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final created = DateTime.tryParse('${widget.row['createdAt']}');
    final timeText = created == null
        ? ''
        : '${created.month}/${created.day} ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: AppTheme.green.withValues(alpha: 0.15),
                  child: Icon(
                    PhosphorIconsDuotone.pawPrint,
                    size: 18,
                    color: AppTheme.green,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => context.push(
                      '/social/profile',
                      extra: {
                        'sub': widget.row['ownerSub'],
                        'name': widget.row['ownerName'],
                      },
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.row['ownerName']}',
                          style: AppTheme.cardTitle(
                            p.textPrimary,
                          ).copyWith(decoration: TextDecoration.underline),
                        ),
                        if ('${widget.row['petName']}'.isNotEmpty)
                          Text(
                            '与 ${widget.row['petName']}',
                            style: AppTheme.captionSm(p.textTertiary),
                          ),
                      ],
                    ),
                  ),
                ),
                if (widget.row['ownerSub'] == ref.read(cbClientProvider).sub)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '删除动态',
                    icon: Icon(
                      PhosphorIconsDuotone.trash,
                      size: 17,
                      color: p.textTertiary,
                    ),
                    onPressed: _delete,
                  ),
                Text(timeText, style: AppTheme.captionSm(p.textTertiary)),
              ],
            ),
            if ('${widget.row['text']}'.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                '${widget.row['text']}',
                style: AppTheme.subhead(p.textPrimary),
              ),
            ],
            if (_imagesB64 != null && _imagesB64!.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 200,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _imagesB64!.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () => _openGallery(context, _imagesB64!, i),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        base64Decode(_imagesB64![i]),
                        width: 200,
                        height: 200,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 200,
                          height: 200,
                          color: p.surface,
                          child: Icon(
                            PhosphorIconsDuotone.imageBroken,
                            size: 30,
                            color: p.textTertiary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                // 点赞
                InkWell(
                  onTap: _toggleLike,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: (_liked == true)
                          ? AppTheme.sakura.withValues(alpha: 0.15)
                          : p.surface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _liked == true
                              ? PhosphorIconsFill.heart
                              : PhosphorIconsDuotone.heart,
                          size: 17,
                          color: _liked == true
                              ? AppTheme.sakura
                              : p.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$_likeCount',
                          style: AppTheme.footnote(
                            _liked == true ? AppTheme.sakura : p.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                // 评论：点击展开/收起评论区（首次展开加载）。
                InkWell(
                  onTap: () {
                    if (_expanded) {
                      setState(() => _expanded = false);
                    } else {
                      _loadComments();
                      setState(() => _expanded = true);
                    }
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          PhosphorIconsDuotone.chatsCircle,
                          size: 17,
                          color: p.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$_commentCount',
                          style: AppTheme.footnote(p.textTertiary),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                if ('${widget.row['visibility']}' == 'public')
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.gold.withValues(alpha: 0.13),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '全网',
                      style: AppTheme.captionSm(AppTheme.goldText),
                    ),
                  ),
              ],
            ),
            // 评论区：点评论按钮展开；输入框置顶，评论列表在下。
            if (_expanded) ...[
              const Divider(height: 22),
              Row(
                children: [
                  Icon(
                    PhosphorIconsDuotone.chatsCircle,
                    size: 14,
                    color: p.textTertiary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '评论 $_commentCount',
                    style: AppTheme.footnote(
                      p.textTertiary,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => setState(() => _expanded = false),
                    child: Text(
                      '收起',
                      style: AppTheme.captionSm(p.textTertiary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 输入框置顶——一眼看到在哪评论。
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commentCtl,
                      maxLength: 500,
                      autofocus: false,
                      style: AppTheme.subhead(p.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '说点什么…',
                        suffixIcon: IconButton(
                          onPressed: _busy ? null : _sendComment,
                          icon: Icon(
                            PhosphorIconsDuotone.paperPlaneTilt,
                            size: 18,
                            color: AppTheme.green,
                          ),
                        ),
                      ),
                      onSubmitted: (_) => _sendComment(),
                    ),
                  ),
                ],
              ),
              if (_comments == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (_comments!.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '还没有评论，来抢沙发 🛋️',
                    style: AppTheme.footnote(p.textTertiary),
                  ),
                ),
              for (final c in _comments!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${c['authorName']}：',
                        style: AppTheme.footnote(
                          p.textSecondary,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                      Expanded(
                        child: Text(
                          '${c['text']}',
                          style: AppTheme.footnote(p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 全屏图片浏览器：黑底 + 双指缩放 + 左右翻页 + 点击退出。
class _GalleryViewer extends StatefulWidget {
  const _GalleryViewer({required this.urls, this.initial = 0});

  final List<String> urls;
  final int initial;

  @override
  State<_GalleryViewer> createState() => _GalleryViewerState();
}

class _GalleryViewerState extends State<_GalleryViewer> {
  late final PageController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = PageController(initialPage: widget.initial);
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.of(context).padding;
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: 0.94),
      body: Stack(
        children: [
          PageView.builder(
            controller: _ctl,
            itemCount: widget.urls.length,
            itemBuilder: (_, i) => InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: Image.memory(
                  base64Decode(widget.urls[i]),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white38,
                    size: 56,
                  ),
                ),
              ),
            ),
          ),
          // 关闭按钮 + 页码。
          Positioned(
            top: safe.top + 8,
            right: 12,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white70, size: 28),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          if (widget.urls.length > 1)
            Positioned(
              bottom: safe.bottom + 16,
              left: 0,
              right: 0,
              child: AnimatedBuilder(
                animation: _ctl,
                builder: (_, __) => Text(
                  '${(_ctl.page?.round() ?? widget.initial) + 1} / '
                  '${widget.urls.length}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 13),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
