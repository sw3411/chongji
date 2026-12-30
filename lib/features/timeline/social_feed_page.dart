import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_client.dart';
import '../../core/cloud/cb_social.dart';
import '../../shared/widgets/common.dart';

/// 社交动态页：好友/全网双频道 + 分页无限加载 + 点赞评论。
/// 家庭时刻仍走时间线页（E2E）；本页展示社交层（朋友/全网公开）。
class SocialFeedPage extends ConsumerStatefulWidget {
  const SocialFeedPage({super.key, this.ownerSub, this.ownerName});

  /// 好友主页模式：只看该用户的动态（null=正常 feed）。
  final String? ownerSub;
  final String? ownerName;

  @override
  ConsumerState<SocialFeedPage> createState() => _SocialFeedPageState();
}

class _SocialFeedPageState extends ConsumerState<SocialFeedPage> {
  static const _pageSize = 20;

  final _scrollCtl = ScrollController();
  int _tab = 0; // 0=好友 1=全网
  List<Map<String, dynamic>>? _feed;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _offset = 0;
  String? _error;

  /// 错误是否源于「未登录」——决定是否追加「手机号登录后即可使用」引导。
  /// 服务端故障（如环境到期隔离）不该把锅甩给登录态。
  bool _errorNeedsLogin = false;
  int _pendingCount = 0;

  CbSocial get _social => CbSocial(ref.read(cbClientProvider));
  bool get _isProfile => widget.ownerSub != null;

  @override
  void initState() {
    super.initState();
    _scrollCtl.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollCtl
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtl.hasClients) return;
    final pos = _scrollCtl.position;
    if (pos.pixels >= pos.maxScrollExtent - 280) {
      _loadMore();
    }
  }

  Future<void> _loadPending() async {
    try {
      final list = await _social.pendingRequests();
      if (mounted) setState(() => _pendingCount = list.length);
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> _fetchPage(int offset) {
    if (_isProfile) {
      return _social.momentsOf(
        widget.ownerSub!,
        limit: _pageSize,
        offset: offset,
      );
    }
    return _social.feed(
      _tab == 0 ? 'friends' : 'public',
      limit: _pageSize,
      offset: offset,
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _offset = 0;
      _hasMore = true;
    });
    if (!_isProfile) unawaited(_loadPending());
    try {
      final rows = await _fetchPage(0);
      if (!mounted) return;
      setState(() {
        _feed = rows;
        _offset = rows.length;
        _hasMore = rows.length >= _pageSize;
      });
    } catch (e) {
      if (mounted) {
        final cbErr = e is CbException ? e : null;
        setState(() {
          _error = cbErr?.message ?? '加载失败，请检查网络后重试';
          _errorNeedsLogin =
              cbErr != null && (cbErr.code == 'unauthorized' || cbErr.code == null && cbErr.message.contains('未登录'));
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _error != null) return;
    final current = _feed;
    if (current == null || current.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final next = await _fetchPage(_offset);
      if (!mounted) return;
      final seen = {for (final r in current) r['id']};
      final appended = [
        for (final r in next)
          if (seen.add(r['id'])) r,
      ];
      setState(() {
        _feed = [...current, ...appended];
        _offset += next.length;
        _hasMore = next.length >= _pageSize;
      });
    } catch (_) {
      // 翻页失败静默保底，用户可继续下拉刷新或滚到底重试。
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    if (_isProfile) {
      return PageScaffold(
        title: widget.ownerName ?? 'TA 的动态',
        showBack: true,
        body: _buildFeedBody(p),
      );
    }

    return PageScaffold(
      title: '动态圈',
      showBack: true,
      actions: [
        IconButton(
          tooltip: '互动通知',
          icon: const Icon(PhosphorIconsDuotone.bell),
          onPressed: () => context.push('/social/interactions'),
        ),
        Stack(
          alignment: Alignment.center,
          children: [
            IconButton(
              tooltip: '好友',
              icon: const Icon(PhosphorIconsDuotone.usersThree),
              onPressed: () async {
                await context.push('/social/friends');
                _loadPending();
              },
            ),
            if (_pendingCount > 0)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.all(3.5),
                  decoration: BoxDecoration(
                    color: p.danger,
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/moment/new'),
        icon: const Icon(PhosphorIconsDuotone.plus),
        label: const Text('发动态'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: AppSegmentedControl<int>(
              expand: true,
              value: _tab,
              items: const [
                (value: 0, label: '好友', icon: PhosphorIconsDuotone.usersThree),
                (value: 1, label: '全网', icon: PhosphorIconsDuotone.globeHemisphereEast),
              ],
              onChanged: (i) {
                setState(() {
                  _tab = i;
                  _feed = null;
                });
                _load();
              },
            ),
          ),
          Expanded(child: _buildFeedBody(p)),
        ],
      ),
    );
  }

  Widget _buildFeedBody(ChongjiPalette p) {
    if (_error != null) {
      return EmptyView(
        icon: PhosphorIconsDuotone.wifiSlash,
        title: _isProfile ? '暂时看不了' : '暂时看不了动态',
        subtitle: _isProfile || !_errorNeedsLogin
            ? '$_error'
            : '$_error\n手机号登录后即可使用社交功能',
        action: FilledButton(
          onPressed: _load,
          child: const Text('重试'),
        ),
      );
    }

    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: _loading && _feed == null
          ? const Center(child: CircularProgressIndicator())
          : (_feed?.isEmpty ?? true)
              ? ListView(
                  children: [
                    const SizedBox(height: 110),
                    EmptyView(
                      icon: PhosphorIconsDuotone.cat,
                      title: _isProfile ? 'TA 还没有公开动态' : '还没有动态',
                      subtitle: _isProfile
                          ? null
                          : (_tab == 0
                              ? '发一条「朋友」或「全网」可见的时刻\n或先加几个好友'
                              : '发一条「全网公开」的时刻\n就会出现在这里'),
                      action: !_isProfile && _tab == 0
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
                  controller: _scrollCtl,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 92),
                  itemCount: _feed!.length + 1,
                  itemBuilder: (_, i) {
                    if (i == _feed!.length) {
                      if (_loadingMore) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        );
                      }
                      if (!_hasMore) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Center(
                            child: Text(
                              '已显示全部动态',
                              style: AppTheme.captionSm(p.textTertiary),
                            ),
                          ),
                        );
                      }
                      return const SizedBox(height: 16);
                    }
                    return _MomentCard(row: _feed![i], onChanged: _load);
                  },
                ),
    );
  }
}

/// 单条动态卡：作者/宠物名/正文/图片/点赞/评论。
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
  bool? _liked;
  bool _expanded = false;
  bool _busy = false;
  List<Map<String, dynamic>>? _comments;
  final _commentCtl = TextEditingController();

  /// 预先在拉取时完成 base64 解码，避免 build 期间重复解码阻塞 UI 线程。
  List<Uint8List>? _imageBytes;

  @override
  void initState() {
    super.initState();
    _syncRowCounters();
    _checkLiked();
    _loadImages();
  }

  @override
  void dispose() {
    _commentCtl.dispose();
    super.dispose();
  }

  void _syncRowCounters() {
    _likeCount = (widget.row['likeCount'] as num?)?.toInt() ?? 0;
    _commentCount = (widget.row['commentCount'] as num?)?.toInt() ?? 0;
  }

  @override
  void didUpdateWidget(covariant _MomentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row['id'] != widget.row['id']) {
      _liked = null;
      _comments = null;
      _expanded = false;
      _imageBytes = null;
      _syncRowCounters();
      _checkLiked();
      _loadImages();
    } else if (oldWidget.row['likeCount'] != widget.row['likeCount'] ||
        oldWidget.row['commentCount'] != widget.row['commentCount']) {
      _syncRowCounters();
    }
  }

  Future<void> _loadImages() async {
    final targetId = widget.row['id'];
    try {
      final imgs = await CbSocial(
        ref.read(cbClientProvider),
      ).imagesOf(targetId as String);
      if (!mounted || widget.row['id'] != targetId || imgs.isEmpty) return;
      final decoded = <Uint8List>[];
      for (final b64 in imgs) {
        try {
          decoded.add(base64Decode(b64));
        } catch (_) {}
      }
      if (mounted && decoded.isNotEmpty) {
        setState(() => _imageBytes = decoded);
      }
    } catch (_) {}
  }

  void _openGallery(BuildContext context, List<Uint8List> images, int initial) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, __, ___) =>
            _GalleryViewer(images: images, initial: initial),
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
      showAutoToast(context, '正在加载，请稍候再试');
      return;
    }
    setState(() => _busy = true);
    try {
      HapticFeedback.selectionClick();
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
      HapticFeedback.lightImpact();
      await _loadComments();
    } catch (e) {
      if (mounted) {
        showAutoToast(context, e is CbException ? e.message : '评论失败');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showConfirmDialog(
      context,
      title: '删除这条动态？',
      content: '点赞和评论会一并删除。',
      confirmLabel: '删除',
      destructive: true,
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
                GestureDetector(
                  onTap: () => context.push(
                    '/social/profile',
                    extra: {
                      'sub': widget.row['ownerSub'],
                      'name': widget.row['ownerName'],
                    },
                  ),
                  child: _GlazedInitialAvatar(
                    name: '${widget.row['ownerName'] ?? ''}',
                    seed: '${widget.row['ownerSub'] ?? widget.row['ownerName'] ?? ''}',
                    radius: 18,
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
                          style: AppTheme.cardTitle(p.textPrimary),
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
            AnimatedSize(
              duration: Motion.normal,
              curve: Motion.curve,
              alignment: Alignment.topCenter,
              child: (_imageBytes != null && _imageBytes!.isNotEmpty)
                  ? Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: _AdaptiveFeedImages(
                        images: _imageBytes!,
                        onTapImage: (i) =>
                            _openGallery(context, _imageBytes!, i),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                InkWell(
                  onTap: _toggleLike,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: (_liked == true) ? p.dangerSoft : p.surfaceAlt,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _liked == true
                              ? PhosphorIconsFill.heart
                              : PhosphorIconsDuotone.heart,
                          size: 17,
                          color: _liked == true ? p.danger : p.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$_likeCount',
                          style: AppTheme.footnote(
                            _liked == true ? p.danger : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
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
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          PhosphorIconsDuotone.chatsCircle,
                          size: 17,
                          color: p.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$_commentCount',
                          style: AppTheme.footnote(p.textSecondary),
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
                      color: p.goldSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text('全网', style: AppTheme.captionSm(p.goldText)),
                  ),
              ],
            ),
            if (_expanded) ...[
              Divider(height: 22, color: p.divider),
              Row(
                children: [
                  Icon(
                    PhosphorIconsDuotone.chatsCircle,
                    size: 14,
                    color: p.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '评论 $_commentCount',
                    style: AppTheme.footnote(p.textSecondary)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => setState(() => _expanded = false),
                    child: Text('收起', style: AppTheme.captionSm(p.textTertiary)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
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
                        counterText: '',
                        suffixIcon: IconButton(
                          onPressed: _busy ? null : _sendComment,
                          icon: Icon(
                            PhosphorIconsDuotone.paperPlaneTilt,
                            size: 18,
                            color: p.accent,
                          ),
                        ),
                      ),
                      onSubmitted: (_) => _sendComment(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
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
              for (final c in _comments ?? const [])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: _GlazedInitialAvatar(
                          name: '${c['authorName'] ?? ''}',
                          seed: '${c['authorSub'] ?? c['authorName'] ?? ''}',
                          radius: 10,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${c['authorName']}：',
                        style: AppTheme.footnote(p.textSecondary)
                            .copyWith(fontWeight: FontWeight.w600),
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

/// 昵称首字暖色釉彩头像：基于用户标识确定性着色，告别全员同款爪印。
class _GlazedInitialAvatar extends StatelessWidget {
  const _GlazedInitialAvatar({
    required this.name,
    required this.seed,
    this.radius = 18,
  });

  final String name;
  final String seed;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tones = <Color>[
      p.catTerracotta,
      p.catSage,
      p.catMauve,
      p.catSteel,
      p.catOchre,
      p.catRose,
    ];
    final hash = (seed.isEmpty ? name : seed).codeUnits.fold<int>(
          0,
          (acc, c) => (acc * 31 + c) & 0x7fffffff,
        );
    final tint = tones[hash % tones.length];
    final trimmed = name.trim();
    final initial =
        trimmed.isEmpty ? '' : String.fromCharCode(trimmed.runes.first).toUpperCase();

    return Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tint.withValues(alpha: 0.16),
        border: Border.all(
          color: tint.withValues(alpha: 0.30),
          width: 0.9,
        ),
      ),
      alignment: Alignment.center,
      child: initial.isEmpty
          ? Icon(
              PhosphorIconsDuotone.pawPrint,
              size: radius,
              color: tint,
            )
          : Text(
              initial,
              style: TextStyle(
                color: tint,
                fontSize: radius * 0.82,
                fontWeight: FontWeight.w700,
                height: 1.05,
              ),
            ),
    );
  }
}

/// 1 / 2 / 3 图自适应 Bento 拼图网格。
class _AdaptiveFeedImages extends StatelessWidget {
  const _AdaptiveFeedImages({
    required this.images,
    required this.onTapImage,
  });

  final List<Uint8List> images;
  final ValueChanged<int> onTapImage;

  Widget _buildTile(
    BuildContext context,
    int index, {
    int? extraCount,
  }) {
    final p = context.palette;
    return GestureDetector(
      onTap: () => onTapImage(index),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: p.surfaceAlt,
            child: Image.memory(
              images[index],
              fit: BoxFit.cover,
              frameBuilder: (_, child, frame, sync) {
                if (sync) return child;
                return AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: Motion.fast,
                  child: child,
                );
              },
              errorBuilder: (_, __, ___) => Center(
                child: Icon(
                  PhosphorIconsDuotone.imageBroken,
                  size: 28,
                  color: p.textTertiary,
                ),
              ),
            ),
          ),
          if (extraCount != null && extraCount > 0)
            Container(
              color: Colors.black.withValues(alpha: 0.42),
              alignment: Alignment.center,
              child: Text(
                '+$extraCount',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: switch (images.length) {
        1 => SizedBox(
            height: 212,
            width: double.infinity,
            child: _buildTile(context, 0),
          ),
        2 => SizedBox(
            height: 168,
            child: Row(
              children: [
                Expanded(child: _buildTile(context, 0)),
                const SizedBox(width: 4),
                Expanded(child: _buildTile(context, 1)),
              ],
            ),
          ),
        _ => SizedBox(
            height: 208,
            child: Row(
              children: [
                Expanded(flex: 3, child: _buildTile(context, 0)),
                const SizedBox(width: 4),
                Expanded(
                  flex: 2,
                  child: Column(
                    children: [
                      Expanded(child: _buildTile(context, 1)),
                      const SizedBox(height: 4),
                      Expanded(
                        child: _buildTile(
                          context,
                          2,
                          extraCount: images.length - 3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      },
    );
  }
}

/// 全屏图片浏览器：黑底 + 双指缩放 + 左右翻页 + 单指下滑退出。
class _GalleryViewer extends StatefulWidget {
  const _GalleryViewer({required this.images, this.initial = 0});

  final List<Uint8List> images;
  final int initial;

  @override
  State<_GalleryViewer> createState() => _GalleryViewerState();
}

class _GalleryViewerState extends State<_GalleryViewer> {
  late final PageController _ctl;
  double _dragOffsetY = 0;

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
    final progress = (_dragOffsetY.abs() / 240).clamp(0.0, 1.0);
    final bgAlpha = (0.94 * (1 - progress * 0.55)).clamp(0.25, 0.94);
    final scale = 1.0 - progress * 0.14;

    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: bgAlpha),
      body: GestureDetector(
        onVerticalDragUpdate: (d) {
          setState(() => _dragOffsetY += d.delta.dy);
        },
        onVerticalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (_dragOffsetY.abs() > 96 || v.abs() > 750) {
            Navigator.of(context).pop();
          } else {
            setState(() => _dragOffsetY = 0);
          }
        },
        child: Stack(
          children: [
            Transform.translate(
              offset: Offset(0, _dragOffsetY),
              child: Transform.scale(
                scale: scale,
                child: PageView.builder(
                  controller: _ctl,
                  itemCount: widget.images.length,
                  itemBuilder: (_, i) => InteractiveViewer(
                    maxScale: 5,
                    child: Center(
                      child: Image.memory(
                        widget.images[i],
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(
                          PhosphorIconsDuotone.imageBroken,
                          color: Colors.white38,
                          size: 56,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: safe.top + 8,
              right: 12,
              child: IconButton(
                icon: const Icon(
                  PhosphorIconsDuotone.x,
                  color: Colors.white70,
                  size: 28,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            if (widget.images.length > 1)
              Positioned(
                bottom: safe.bottom + 16,
                left: 0,
                right: 0,
                child: AnimatedBuilder(
                  animation: _ctl,
                  builder: (_, __) => Text(
                    '${(_ctl.page?.round() ?? widget.initial) + 1} / '
                    '${widget.images.length}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
