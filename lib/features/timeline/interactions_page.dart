import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_client.dart';
import '../../core/cloud/cb_social.dart';
import '../../shared/widgets/common.dart';

/// 互动通知页：我的动态被谁赞了/评了（近 7 天，按时间倒序）。
class InteractionsPage extends ConsumerStatefulWidget {
  const InteractionsPage({super.key});

  @override
  ConsumerState<InteractionsPage> createState() => _InteractionsPageState();
}

class _InteractionsPageState extends ConsumerState<InteractionsPage> {
  List<Map<String, dynamic>>? _items;
  bool _loading = true;
  String? _error;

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
    try {
      final list = await CbSocial(ref.read(cbClientProvider)).interactions();
      if (mounted) setState(() => _items = list);
    } catch (e) {
      // 不要把异常吞成空列表：离线/未登录时「没有新互动」是误导。
      if (mounted) {
        final message =
            e is CbException ? e.message : '加载失败，请检查网络后重试';
        setState(() => _error = message);
        showAutoToast(context, '互动通知加载失败：$message');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = _items;

    final Widget body;
    if (_error != null && (items == null || items.isEmpty)) {
      // 出错：明确说明 + 可重试，不再伪装成空列表。
      body = ListView(children: [
        const SizedBox(height: 120),
        EmptyView(
          icon: PhosphorIconsDuotone.wifiSlash,
          title: '互动通知加载失败',
          subtitle: _error,
          action: FilledButton(
            onPressed: _load,
            child: const Text('重试'),
          ),
        ),
      ]);
    } else if (_loading && items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items == null || items.isEmpty) {
      body = ListView(children: const [
        SizedBox(height: 120),
        EmptyView(
          icon: PhosphorIconsDuotone.bellSlash,
          title: '近 7 天没有新互动',
          subtitle: '发布「朋友/全网」可见的动态后\n点赞和评论会出现在这里',
        ),
      ]);
    } else {
      body = ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final it = items[i];
          final isLike = it['kind'] == 'like';
          final at = DateTime.tryParse('${it['at']}');
          final timeText = at == null
              ? ''
              : '${at.month}/${at.day} '
                  '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              leading: CircleAvatar(
                radius: 17,
                backgroundColor: (isLike ? AppTheme.sakura : AppTheme.green)
                    .withValues(alpha: 0.14),
                child: Icon(
                  isLike
                      ? PhosphorIconsFill.heart
                      : PhosphorIconsDuotone.chatsCircle,
                  size: 17,
                  color: isLike ? AppTheme.sakura : AppTheme.green,
                ),
              ),
              title: Text(
                isLike
                    ? '${it['actorName']} 赞了你的动态'
                    : '${it['actorName']} 评论：${it['text']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.cardTitle(p.textPrimary),
              ),
              subtitle: Text(
                '「${it['momentText']}」· $timeText',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.captionSm(p.textTertiary),
              ),
            ),
          );
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('互动通知')),
      body: RefreshIndicator.adaptive(onRefresh: _load, child: body),
    );
  }
}
