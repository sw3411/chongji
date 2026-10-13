import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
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
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await CbSocial(ref.read(cbClientProvider)).interactions();
      if (mounted) setState(() => _items = list);
    } catch (_) {
      if (mounted) setState(() => _items = []);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('互动通知')),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: _loading && _items == null
            ? const Center(child: CircularProgressIndicator())
            : (_items?.isEmpty ?? true)
                ? ListView(children: const [
                    SizedBox(height: 120),
                    EmptyView(
                      icon: PhosphorIconsDuotone.bellSlash,
                      title: '近 7 天没有新互动',
                      subtitle: '发布「朋友/全网」可见的动态后\n点赞和评论会出现在这里',
                    ),
                  ])
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _items!.length,
                    itemBuilder: (_, i) {
                      final it = _items![i];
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
                  ),
      ),
    );
  }
}
