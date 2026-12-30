import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';

/// AI 对近况的一段判断：可更新、可继续追问。
class InsightSection extends ConsumerStatefulWidget {
  const InsightSection({super.key, required this.pet, required this.records});

  final Pet pet;
  final List<HealthRecord> records;

  @override
  ConsumerState<InsightSection> createState() => _InsightSectionState();
}

class _InsightSectionState extends ConsumerState<InsightSection> {
  static const _cacheKey = 'homeInsight';
  String? _text;
  DateTime? _at;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  @override
  void didUpdateWidget(covariant InsightSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pet.id != widget.pet.id) {
      _text = null;
      _at = null;
      _error = null;
      _loadCache();
    }
  }

  Future<void> _loadCache() async {
    final json = await ref.read(settingsRepoProvider).getJson(_cacheKey);
    if (json == null || !mounted) return;
    if (json['petId'] != widget.pet.id) return;
    setState(() {
      _text = json['text'] as String?;
      _at = json['at'] == null ? null : DateTime.tryParse(json['at'] as String);
    });
  }

  Future<void> _saveCache(String text) async {
    await ref.read(settingsRepoProvider).setJson(_cacheKey, {
      'text': text,
      'at': DateTime.now().toIso8601String(),
      'petId': widget.pet.id,
    });
  }

  Future<void> _generate() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dues = buildDueItems(widget.pet, widget.records);
      final text = await ref
          .read(aiServiceProvider)
          .homeInsight(widget.pet, widget.records, dues);
      await _saveCache(text);
      if (mounted) {
        setState(() {
          _text = text;
          _at = DateTime.now();
        });
      }
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '生成失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _updatedLabel() {
    final at = _at;
    if (at == null) return '已更新';
    final now = DateTime.now();
    return at.month == now.month && at.day == now.day
        ? '今天更新'
        : '${at.month}/${at.day} 更新';
  }

  Widget _card(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: SoftCard(children: children),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = _text;
    final failed = _error;

    if (!ref.watch(aiConfigProvider).isReady) {
      return _card([
        LineRow(
          '让 AI 看看近况',
          icon: PhosphorIconsFill.sparkle,
          detail: '先填好 AI 设置',
          onTap: () => context.push('/settings/ai'),
        ),
      ]);
    }
    if (text == null && _loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '正在看${widget.pet.name}的近况…',
                style: AppTheme.body(p.textSecondary),
              ),
            ),
          ],
        ),
      );
    }
    if (text == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _card([
            LineRow(
              '让 AI 看看近况',
              icon: PhosphorIconsFill.sparkle,
              detail: '体重、症状和到期事项',
              onTap: _generate,
            ),
          ]),
          if (failed != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: StatusBanner(
                message: failed,
                tone: StatusBannerTone.danger,
                actionLabel: '重试',
                onAction: _generate,
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(
          title: 'AI 看近况',
          badge: _updatedLabel(),
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          trailing: _loading
              ? const Padding(
                  padding: EdgeInsets.all(13),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                )
              : SectionLink(
                  '更新',
                  icon: PhosphorIconsBold.arrowClockwise,
                  onTap: _generate,
                ),
        ),
        SoftCard(
          padding: const EdgeInsets.all(16),
          children: [
            MarkdownBody(
              data: text,
              styleSheet: digestMarkdownStyle(context),
              selectable: true,
            ),
          ],
        ),
        if (failed != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('没更新成功：$failed', style: AppTheme.subhead(p.danger)),
          ),
        SectionLink('继续问', onTap: () => context.push('/ai/chat')),
      ],
    );
  }
}
