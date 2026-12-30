import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../shared/widgets/common.dart';

/// 一份已生成的周报。
class WeeklyEntry {
  WeeklyEntry(this.at, this.text);

  final DateTime at;
  final String text;

  String get timeLabel {
    final h = at.hour.toString().padLeft(2, '0');
    final m = at.minute.toString().padLeft(2, '0');
    return '${at.year}年${at.month}月${at.day}日 $h:$m 生成';
  }

  /// 纯文本预览（剥 Markdown 标记）。
  String get preview =>
      text.replaceAll('#', '').replaceAll('*', '').replaceAll('\n', ' ').trim();

  Map<String, dynamic> toJson() => {'at': at.toIso8601String(), 'text': text};

  static WeeklyEntry fromJson(Map<String, dynamic> j) => WeeklyEntry(
        DateTime.parse(j['at'] as String),
        j['text'] as String,
      );
}

/// AI 健康周报：最近 7 天数据 → Markdown 解读。
/// 历史持久化（每宠最多 30 份），支持复制与历史期数回看。
class WeeklyReportPage extends ConsumerStatefulWidget {
  const WeeklyReportPage({super.key});

  @override
  ConsumerState<WeeklyReportPage> createState() => _WeeklyReportPageState();
}

class _WeeklyReportPageState extends ConsumerState<WeeklyReportPage> {
  static const _storageKey = 'weeklyReports';
  static const _maxPerPet = 30;

  bool _loading = false;
  String? _error;
  List<WeeklyEntry> _history = [];
  int _viewIndex = 0;
  String? _loadedPetId;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pet = ref.watch(currentPetProvider);
    final config = ref.watch(aiConfigProvider);

    // 宠物切换时重载历史。
    if (pet != null && _loadedPetId != pet.id) {
      _loadedPetId = pet.id;
      _loadHistory(pet.id);
    }

    final viewing = _history.isEmpty
        ? null
        : _history[_viewIndex.clamp(0, _history.length - 1)];

    return PageScaffold(
      title: '${pet?.name ?? ""}的健康周报',
      showBack: true,
      actions: [
        if (viewing != null)
          IconButton(
            icon: const Icon(PhosphorIconsDuotone.copy),
            tooltip: '复制周报',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: viewing.text));
              HapticFeedback.lightImpact();
              if (context.mounted) showAutoToast(context, '已复制周报内容');
            },
          ),
        if (_history.length > 1)
          IconButton(
            icon: const Icon(PhosphorIconsDuotone.clockCounterClockwise),
            tooltip: '历史周报',
            onPressed: () => _showHistory(context),
          ),
      ],
      body: !config.isReady
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                StatusBanner(
                  message: '尚未配置 AI 接口，前往配置 API 后即可生成最近 7 天健康解读与养宠建议。',
                  tone: StatusBannerTone.warning,
                  icon: PhosphorIconsDuotone.key,
                  actionLabel: '去配置 AI',
                  onAction: () => context.push('/settings/ai'),
                ),
                const SizedBox(height: 24),
                EmptyView(
                  icon: PhosphorIconsDuotone.chartLineUp,
                  title: 'AI 还没有配置',
                  subtitle: '配置后可自动总结体重、体型、就诊、花费与喂食数据',
                  action: FilledButton(
                    onPressed: () => context.push('/settings/ai'),
                    child: const Text('去配置'),
                  ),
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (viewing == null)
                  FilledButton.icon(
                    onPressed: _loading ? null : _generate,
                    icon: _loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation(Colors.white),
                            ),
                          )
                        : const Icon(PhosphorIconsDuotone.sparkle),
                    label: Text(_loading ? '正在总结最近 7 天…' : '生成本周健康周报'),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _loading ? null : _generate,
                          icon: _loading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(PhosphorIconsDuotone.arrowsClockwise),
                          label: Text(_loading ? '正在总结最近 7 天…' : '重新生成'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: viewing.text),
                          );
                          HapticFeedback.lightImpact();
                          if (context.mounted) showAutoToast(context, '已复制周报');
                        },
                        icon: const Icon(PhosphorIconsDuotone.copy, size: 18),
                        label: const Text('复制'),
                      ),
                    ],
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  StatusBanner(
                    message: _error!,
                    tone: StatusBannerTone.danger,
                  ),
                ],
                if (viewing != null) ...[
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                PhosphorIconsDuotone.clock,
                                size: 14,
                                color: p.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  viewing.timeLabel,
                                  style: AppTheme.captionSm(p.textSecondary),
                                ),
                              ),
                              if (_viewIndex > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.accentSoft,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '历史第 ${_history.length - _viewIndex} 期',
                                    style: AppTheme.captionSm(p.accentText),
                                  ),
                                ),
                            ],
                          ),
                          Divider(height: 22, color: p.divider),
                          MarkdownBody(
                            data: viewing.text,
                            styleSheet: digestMarkdownStyle(context),
                            selectable: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (viewing == null && _error == null && !_loading) ...[
                  const SizedBox(height: 16),
                  StatusBanner(
                    message: '将自动汇总最近 7 天的体重趋势、体型 BCS、健康事件、消费与喂食计划，生成个性化健康建议。',
                    tone: StatusBannerTone.info,
                    icon: PhosphorIconsDuotone.sparkle,
                  ),
                ],
              ],
            ),
    );
  }

  Future<void> _loadHistory(String petId) async {
    final json = await ref.read(settingsRepoProvider).getJson(_storageKey);
    if (!mounted || _loadedPetId != petId) return;
    final list = (json?['reports'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        const <Map<String, dynamic>>[];
    final entries = [
      for (final e in list)
        if (e['petId'] == petId) WeeklyEntry.fromJson(e),
    ]..sort((a, b) => b.at.compareTo(a.at));
    if (!mounted) return;
    setState(() {
      _history = entries;
      _viewIndex = 0;
      _error = null;
    });
  }

  Future<void> _persist(String petId, WeeklyEntry entry) async {
    final repo = ref.read(settingsRepoProvider);
    final json = await repo.getJson(_storageKey);
    final all = (json?['reports'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        <Map<String, dynamic>>[];
    all.insert(0, {'petId': petId, ...entry.toJson()});
    var kept = 0;
    final trimmed = <Map<String, dynamic>>[
      for (final e in all)
        if (e['petId'] != petId || kept++ < _maxPerPet) e,
    ];
    await repo.setJson(_storageKey, {'reports': trimmed});
  }

  Future<void> _generate() async {
    final pet = ref.read(currentPetProvider);
    if (pet == null) {
      showAutoToast(context, '先添加一只宠物吧');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final records = await ref.read(healthRepoProvider).getByPet(pet.id);
      final expenses = await ref.read(expenseRepoProvider).getAll();
      final plans = await ref
          .read(dietRepoProvider)
          .watchPlansByPet(pet.id)
          .first;
      final text = await ref.read(aiServiceProvider).weeklyReport(
            pet,
            records,
            expenses,
            plans.isEmpty ? null : plans.first,
          );
      final entry = WeeklyEntry(DateTime.now(), text);
      await _persist(pet.id, entry);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      setState(() {
        _history.insert(0, entry);
        _viewIndex = 0;
      });
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '生成失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showHistory(BuildContext context) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      constraints: const BoxConstraints(maxHeight: 460),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 8),
              child: Text('历史周报', style: AppTheme.title(p.textPrimary)),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _history.length,
                separatorBuilder: (_, __) =>
                    Divider(height: 1, indent: 52, color: p.divider),
                itemBuilder: (context, i) {
                  final e = _history[i];
                  final selected = i == _viewIndex;
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      PhosphorIconsDuotone.fileText,
                      size: 20,
                      color: selected ? p.accentText : p.textSecondary,
                    ),
                    title: Text(
                      e.timeLabel,
                      style: AppTheme.subhead(p.textPrimary),
                    ),
                    subtitle: Text(
                      e.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.captionSm(p.textSecondary),
                    ),
                    trailing: selected
                        ? Icon(
                            PhosphorIconsDuotone.check,
                            color: p.accentText,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(context);
                      setState(() => _viewIndex = i);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
