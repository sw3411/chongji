import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_service.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/diet_profile.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// AI 对话助手：AI 主动调工具读本地数据；思考与回答分区，支持快捷提问与复制回复。
class AiChatPage extends ConsumerStatefulWidget {
  const AiChatPage({super.key});

  @override
  ConsumerState<AiChatPage> createState() => _AiChatPageState();
}

class _ChatMsg {
  _ChatMsg.user(this.answer)
      : isUser = true,
        loading = false;
  _ChatMsg.assistant({this.loading = false}) : isUser = false;

  bool isUser;
  String answer = '';
  String thinking = '';

  /// 生成中（三点/状态提示）。
  bool loading;

  /// 工具查询状态（如“正在查询：体重趋势”）。
  String? toolStatus;
}

class _AiChatPageState extends ConsumerState<AiChatPage> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  static const _greeting = '你好呀！我会主动查阅你记录的数据来回答问题，比如：\n'
      '· 最近体重趋势怎么样？\n· 驱虫该做了吗？\n· 这几个月花了多少钱？';
  static const _quickPrompts = [
    '评估最近体重趋势',
    '下次疫苗/驱虫是什么时候',
    '帮我安排今日饮食建议',
    '最近记录有没有异常',
  ];

  final _messages = <_ChatMsg>[
    _ChatMsg.assistant()..answer = _greeting,
  ];
  bool _busy = false;
  PetDataPort? _port;

  // ---- 会话持久化 ----
  static const _uuid = Uuid();
  String? _sessionId;
  DateTime? _sessionCreatedAt;

  @override
  void initState() {
    super.initState();
    _restoreLatest();
  }

  /// 启动时恢复最近一次会话（对话记录保留）。
  Future<void> _restoreLatest() async {
    final latest = await ref.read(chatSessionRepoProvider).getLatest();
    if (!mounted || latest == null) return;
    setState(() => _loadMessages(latest));
  }

  void _loadMessages(ChatSession session) {
    _messages
      ..clear()
      ..addAll(
        session.messages.map(
          (m) => m.isUser
              ? _ChatMsg.user(m.answer)
              : (_ChatMsg.assistant()
                ..answer = m.answer
                ..thinking = m.thinking),
        ),
      );
    if (_messages.isEmpty) {
      _messages.add(_ChatMsg.assistant()..answer = _greeting);
    }
    _sessionId = session.id;
    _sessionCreatedAt = session.createdAt;
  }

  /// 新建会话（当前会话已自动保存）。
  void _newSession() {
    if (_busy) return;
    setState(() {
      _messages
        ..clear()
        ..add(_ChatMsg.assistant()..answer = '我们开始新对话吧，想问点什么？');
      _sessionId = null;
      _sessionCreatedAt = null;
    });
  }

  /// 持久化当前会话（存在用户消息才存）。
  Future<void> _persist() async {
    final msgs = [
      for (final m in _messages)
        if (!m.loading &&
            (m.isUser || m.answer.isNotEmpty || m.thinking.isNotEmpty))
          ChatMessage(isUser: m.isUser, answer: m.answer, thinking: m.thinking),
    ];
    if (!msgs.any((m) => m.isUser)) return;
    String title = '';
    for (final m in msgs) {
      if (m.isUser) {
        title = m.answer.trim();
        break;
      }
    }
    if (title.length > 24) title = '${title.substring(0, 24)}…';
    final pet = ref.read(currentPetProvider);
    _sessionId ??= _uuid.v4();
    _sessionCreatedAt ??= DateTime.now();
    await ref.read(chatSessionRepoProvider).upsert(
          ChatSession(
            id: _sessionId!,
            title: title.isEmpty ? '对话' : title,
            petId: pet?.id ?? '',
            petName: pet?.name ?? '',
            messages: msgs,
            createdAt: _sessionCreatedAt!,
            updatedAt: DateTime.now(),
          ),
        );
  }

  static const _toolLabels = {
    'get_health_records': '健康记录',
    'get_weight_trend': '体重趋势',
    'get_expense_summary': '消费统计',
    'get_diet_info': '饮食信息',
  };

  Future<void> _ensurePort() async {
    if (_port != null) return;
    final pets = await ref.read(petRepoProvider).getAll();
    final petsActive = pets.where((p) => !p.isDeleted).toList();
    final recordsByPet = <String, List<HealthRecord>>{};
    final profilesByPet = <String, DietProfile>{};
    final plansByPet = <String, List<MealPlan>>{};
    for (final p in petsActive) {
      recordsByPet[p.id] = await ref.read(healthRepoProvider).getByPet(p.id);
      final profile = await ref.read(dietRepoProvider).getProfile(p.id);
      if (profile != null) profilesByPet[p.id] = profile;
      plansByPet[p.id] =
          await ref.read(dietRepoProvider).watchPlansByPet(p.id).first;
    }
    final expenses = await ref.read(expenseRepoProvider).getAll();
    _port = PetDataPort(
      pets: petsActive,
      recordsByPet: recordsByPet,
      expenses: expenses,
      profilesByPet: profilesByPet,
      plansByPet: plansByPet,
    );
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _update(int index, void Function(_ChatMsg) mutate) {
    if (!mounted) return;
    setState(() => mutate(_messages[index]));
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _inputController.text).trim();
    if (text.isEmpty || _busy) return;
    final pet = ref.read(currentPetProvider);
    if (pet == null) {
      showAutoToast(context, '先添加一只宠物再聊天吧');
      return;
    }
    _inputController.clear();
    setState(() {
      _messages.add(_ChatMsg.user(text));
      _messages.add(_ChatMsg.assistant(loading: true));
      _busy = true;
    });
    _persist();
    _scrollToBottom();
    final replyIndex = _messages.length - 1;

    try {
      await _ensurePort();
      final port = _port!;
      final convoEnd = _messages.length - 2;
      final convoStart = convoEnd >= 8 ? convoEnd - 8 : 0;
      final history = <AiMessage>[
        for (final m in _messages.sublist(convoStart, convoEnd))
          AiMessage(
            m.isUser ? 'user' : 'assistant',
            m.answer.isNotEmpty ? m.answer : m.thinking,
          ),
      ];

      final reply = await ref.read(aiServiceProvider).chat(
        port,
        pet,
        [...history, AiMessage('user', text)],
        onToolCall: (name) => _update(
          replyIndex,
          (m) => m.toolStatus = _toolLabels[name] ?? name,
        ),
        onThinkingDelta: (delta) =>
            _update(replyIndex, (m) => m.thinking += delta),
        onAnswerDelta: (delta) => _update(replyIndex, (m) {
          m.toolStatus = null;
          m.answer += delta;
        }),
      );
      if (!mounted) return;
      _update(replyIndex, (m) {
        m.loading = false;
        m.toolStatus = null;
        if (m.answer.isEmpty && reply.answer.isNotEmpty) {
          m.answer = reply.answer;
        }
        if (m.thinking.isEmpty && reply.thinking.isNotEmpty) {
          m.thinking = reply.thinking;
        }
      });
    } on AiException catch (e) {
      _fail(replyIndex, e.message);
    } on TimeoutException {
      _fail(replyIndex, '请求超时（网络有点慢），请稍后再试');
    } catch (e) {
      _fail(replyIndex, '出错了：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      _persist();
      _scrollToBottom();
    }
  }

  void _fail(int index, String message) {
    if (!mounted) return;
    setState(() {
      _messages.removeAt(index);
      _messages.add(_ChatMsg.assistant()..answer = message);
    });
  }

  /// 历史会话列表（点选恢复继续聊，可删除）。
  Future<void> _showHistory() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      isScrollControlled: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        builder: (sheetCtx, controller) => Consumer(
          builder: (context, ref, _) {
            final p = context.palette;
            final sessions = ref.watch(chatSessionsProvider).valueOrNull ??
                const <ChatSession>[];
            return ListView(
              controller: controller,
              padding: const EdgeInsets.all(16),
              children: [
                Text('历史会话', style: AppTheme.title(p.textPrimary)),
                const SizedBox(height: 10),
                if (sessions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        '还没有保存的会话',
                        style: AppTheme.subhead(p.textSecondary),
                      ),
                    ),
                  )
                else
                  GroupedCard(
                    dividerIndent: 16,
                    children: [
                      for (final s in sessions)
                        ListTile(
                          dense: true,
                          title: Text(
                            s.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.subhead(p.textPrimary),
                          ),
                          subtitle: Text(
                            '${s.petName.isEmpty ? "" : "${s.petName} · "}${s.messages.length} 条 · ${s.updatedAt.month}/${s.updatedAt.day}',
                            style: AppTheme.captionSm(p.textSecondary),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              PhosphorIconsDuotone.trashSimple,
                              size: 19,
                              color: p.danger,
                            ),
                            tooltip: '删除会话',
                            onPressed: () async {
                              final backup = s;
                              HapticFeedback.lightImpact();
                              await ref
                                  .read(chatSessionRepoProvider)
                                  .delete(s.id);
                              if (_sessionId == s.id && mounted) {
                                _newSession();
                              }
                              if (mounted) {
                                showAutoToast(
                                  this.context,
                                  '已删除会话「${backup.title}」',
                                  actionLabel: '撤销',
                                  onAction: () => ref
                                      .read(chatSessionRepoProvider)
                                      .upsert(backup),
                                );
                              }
                            },
                          ),
                          onTap: () {
                            setState(() => _loadMessages(s));
                            Navigator.pop(sheetCtx);
                          },
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pet = ref.watch(currentPetProvider);
    final config = ref.watch(aiConfigProvider);

    // 切换宠物时失效数据上下文缓存，确保后续提问查到新宠物的数据。
    ref.listen<Pet?>(currentPetProvider, (prev, next) {
      if (prev?.id != next?.id) {
        _port = null;
      }
    });

    final showQuickPrompts = _messages.length <= 1 && !_busy;

    return PageScaffold(
      title: 'AI 助手',
      subtitle: pet == null
          ? '未选择宠物'
          : '${pet.name} · ${config.isReady ? config.model : "未配置 AI"}',
      showBack: true,
      actions: [
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.chartLineUp),
          tooltip: '健康周报',
          onPressed: () => context.push('/ai/weekly'),
        ),
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.chatCircleText),
          tooltip: '新建会话',
          onPressed: _busy ? null : _newSession,
        ),
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.clockCounterClockwise),
          tooltip: '历史会话',
          onPressed: _busy ? null : _showHistory,
        ),
      ],
      body: !config.isReady
          ? EmptyView(
              icon: PhosphorIconsDuotone.key,
              title: 'AI 还没有配置',
              subtitle: '填写 API 地址与 Key 即可启用对话、饮食计划等能力',
              action: FilledButton(
                onPressed: () => context.push('/settings/ai'),
                child: const Text('去配置'),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    children: [
                      for (final msg in _messages) _Bubble(message: msg),
                      if (showQuickPrompts) ...[
                        const SizedBox(height: 12),
                        Text(
                          '快捷提问',
                          style: AppTheme.label(p.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final q in _quickPrompts)
                              SelectChip(
                                q,
                                icon: PhosphorIconsDuotone.sparkle,
                                selected: false,
                                onSelected: (_) => _send(q),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: p.divider, width: 0.9),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _inputController,
                              enabled: !_busy,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _send(),
                              decoration: const InputDecoration(
                                hintText: '问点什么…',
                                isDense: true,
                                filled: false,
                                border: InputBorder.none,
                              ),
                              style: AppTheme.body(p.textPrimary),
                            ),
                          ),
                          const SizedBox(width: 8),
                          PressScale(
                            child: CircleAvatar(
                              radius: 20,
                              backgroundColor: _busy ? p.surfaceAlt : p.accent,
                              child: IconButton(
                                icon: Icon(
                                  PhosphorIconsFill.paperPlaneRight,
                                  color: _busy ? p.textTertiary : Colors.white,
                                  size: 18,
                                ),
                                onPressed: _busy ? null : _send,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 对话气泡：思考区（可折叠）+ 回答区 + 一键复制按钮。
class _Bubble extends StatefulWidget {
  const _Bubble({required this.message});

  final _ChatMsg message;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  bool? _manualExpanded;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final m = widget.message;
    final isUser = m.isUser;
    final bubbleColor = isUser ? p.accentSoft : p.surface;

    final thinkingLive =
        m.thinking.isNotEmpty && m.answer.isEmpty && m.loading;
    final expanded = _manualExpanded ?? thinkingLive;
    final canCopy = !isUser && !m.loading && m.answer.isNotEmpty;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.84),
        decoration: BoxDecoration(
          color: bubbleColor,
          border: isUser ? null : Border.all(color: p.divider, width: 0.7),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(isUser ? 18 : 6),
            bottomRight: Radius.circular(isUser ? 6 : 18),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 思考区（可折叠）。
            if (m.thinking.isNotEmpty)
              GestureDetector(
                onTap: () => setState(() => _manualExpanded = !expanded),
                child: Container(
                  color: Colors.transparent,
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            PhosphorIconsDuotone.brain,
                            size: 16,
                            color: p.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              thinkingLive
                                  ? '思考中…（点击收起）'
                                  : '已深度思考（点击${expanded ? '收起' : '展开'}）',
                              style: AppTheme.captionSm(p.textSecondary)
                                  .copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Icon(
                            expanded
                                ? PhosphorIconsBold.caretUp
                                : PhosphorIconsBold.caretDown,
                            size: 16,
                            color: p.textSecondary,
                          ),
                        ],
                      ),
                      if (expanded)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            m.thinking,
                            style: AppTheme.caption(p.textSecondary)
                                .copyWith(height: 1.5),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            // 工具查询状态。
            if (m.toolStatus != null && m.loading && m.answer.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: p.accent,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在查询：${m.toolStatus}…',
                      style: AppTheme.captionSm(p.textSecondary),
                    ),
                  ],
                ),
              ),
            // 回答区。
            if (m.answer.isNotEmpty)
              MarkdownBody(
                data: m.answer,
                styleSheet: digestMarkdownStyle(context),
                selectable: true,
              ),
            // 纯等待（无思考无工具）：三点跳动。
            if (m.loading &&
                m.answer.isEmpty &&
                m.thinking.isEmpty &&
                m.toolStatus == null)
              const _TypingDots(),
            if (!isUser && !m.loading && m.answer.isEmpty)
              Text('（空回复）', style: AppTheme.caption(p.textSecondary)),
            if (canCopy) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: m.answer));
                    HapticFeedback.lightImpact();
                    if (context.mounted) showAutoToast(context, '已复制回复');
                  },
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          PhosphorIconsDuotone.copy,
                          size: 13,
                          color: p.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '复制',
                          style: AppTheme.captionSm(p.textTertiary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 生成中的三点跳动。
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final t = (_controller.value * 3 - i).clamp(0.0, 1.0);
            final scale = 0.6 + 0.4 * (t < 0.5 ? t * 2 : 2 - t * 2);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: p.textSecondary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}
