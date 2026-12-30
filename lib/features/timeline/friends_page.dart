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

/// 好友页：搜索手机号添加好友 + 申请列表 + 好友列表。
class FriendsPage extends ConsumerStatefulWidget {
  const FriendsPage({super.key});

  @override
  ConsumerState<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends ConsumerState<FriendsPage> {
  final _phoneCtl = TextEditingController();
  bool _busy = false;
  List<Map<String, dynamic>>? _friends;
  List<Map<String, dynamic>>? _pending;

  CbSocial get _social => CbSocial(ref.read(cbClientProvider));

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    try {
      final f = await _social.friends();
      final pending = await _social.pendingRequests();
      for (final pr in pending) {
        // CbClient 已把列名转成驼峰。
        pr['requester_name'] = await _social.nameOf('${pr['requesterSub']}');
      }
      if (mounted) {
        setState(() {
          _friends = f;
          _pending = pending;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _friends = []);
        showAutoToast(
          context,
          e is CbException ? e.message : '请先手机号登录后使用好友功能',
        );
      }
    }
  }

  Future<void> _addFriend() async {
    final phone = _phoneCtl.text.trim();
    if (phone.length != 11) {
      showAutoToast(context, '请输入 11 位手机号');
      return;
    }
    setState(() => _busy = true);
    try {
      final err = await _social.requestFriend(phone);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      showAutoToast(context, err ?? '申请已发送 🐾');
      if (err == null) {
        _phoneCtl.clear();
        await _loadAll();
      }
    } catch (e) {
      if (mounted) {
        showAutoToast(context, e is CbException ? e.message : '发送失败');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handle(String id, bool accept) async {
    try {
      HapticFeedback.selectionClick();
      await _social.handleRequest(id, accept);
      await _loadAll();
    } catch (_) {}
  }

  @override
  void dispose() {
    _phoneCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PageScaffold(
      title: '好友',
      showBack: true,
      body: RefreshIndicator.adaptive(
        onRefresh: _loadAll,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            FormSection(
              label: '添加好友（手机号）',
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _phoneCtl,
                      keyboardType: TextInputType.phone,
                      maxLength: 11,
                      decoration: const InputDecoration(
                        isDense: true,
                        counterText: '',
                        hintText: '对方注册时用的手机号',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _busy ? null : _addFriend,
                    child: Text(_busy ? '发送中…' : '添加'),
                  ),
                ],
              ),
            ),
            if (_pending?.isNotEmpty ?? false) ...[
              AppSectionHeader(
                title: '好友申请',
                icon: PhosphorIconsDuotone.userPlus,
                iconColor: p.goldText,
                badge: '${_pending!.length}',
              ),
              GroupedCard(
                dividerIndent: 64,
                children: [
                  for (final pr in _pending!)
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: p.goldSoft,
                        child: Icon(
                          PhosphorIconsDuotone.userPlus,
                          size: 20,
                          color: p.goldText,
                        ),
                      ),
                      title: Text(
                        '${pr['requester_name']} 请求加你为好友',
                        style: AppTheme.cardTitle(p.textPrimary),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => _handle(pr['id'] as String, true),
                            child: const Text('接受'),
                          ),
                          TextButton(
                            onPressed: () => _handle(pr['id'] as String, false),
                            child: Text(
                              '拒绝',
                              style: TextStyle(color: p.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            AppSectionHeader(
              title: '我的好友',
              icon: PhosphorIconsDuotone.usersThree,
              badge: _friends == null ? null : '${_friends!.length}',
            ),
            if (_friends == null)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_friends!.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      '还没有好友——用手机号把养宠的朋友加进来吧',
                      style: AppTheme.subhead(p.textSecondary),
                    ),
                  ),
                ),
              )
            else
              GroupedCard(
                dividerIndent: 64,
                children: [
                  for (final f in _friends!)
                    ListTile(
                      onTap: () => context.push('/social/profile', extra: f),
                      leading: CircleAvatar(
                        backgroundColor: p.accentSoft,
                        child: Icon(
                          PhosphorIconsDuotone.pawPrint,
                          size: 20,
                          color: p.accentText,
                        ),
                      ),
                      title: Text(
                        '${f['name']}',
                        style: AppTheme.cardTitle(p.textPrimary),
                      ),
                      subtitle: Text(
                        '点看 TA 的公开动态',
                        style: AppTheme.captionSm(p.textTertiary),
                      ),
                      trailing: Icon(
                        PhosphorIconsDuotone.caretRight,
                        size: 16,
                        color: p.textTertiary,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
