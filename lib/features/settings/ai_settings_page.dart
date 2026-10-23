import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_config.dart';
import '../../core/ai/ai_vendors.dart';
import '../../shared/widgets/common.dart';

/// AI 助手设置：**选服务商 → 粘贴 API Key → 测试连接**（地址与模型自动）。
///
/// 模型列表优先实时拉取（`GET {baseUrl}/models`），失败回退预置清单；
/// 自定义自建服务可在「自定义」里手填地址与模型名。
class AiSettingsPage extends ConsumerStatefulWidget {
  const AiSettingsPage({super.key});

  @override
  ConsumerState<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends ConsumerState<AiSettingsPage> {
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  late final TextEditingController _model;

  bool _enabled = false;
  bool _touchedSwitch = false;
  bool _testing = false;
  bool _saving = false;
  bool _obscureKey = true;

  /// '' = 自定义服务。
  String _provider = '';
  List<String> _models = const [];
  bool _loadingModels = false;
  String? _modelHint;

  String? _testMsg;
  bool _testOk = false;

  AiVendor? get _vendor => aiVendorById(_provider);
  bool get _isLocal => _vendor?.requiresKey == false;

  /// 实际使用的接口地址：选了厂商就用预置地址，自定义才用输入框。
  String get _effectiveBaseUrl {
    final v = _vendor;
    return normalizeBaseUrl(v?.baseUrl ?? _baseUrl.text);
  }

  bool get _fieldsComplete =>
      _effectiveBaseUrl.isNotEmpty &&
      _model.text.trim().isNotEmpty &&
      (_apiKey.text.trim().isNotEmpty || _isLocal);

  AiConfig _draft({bool forceEnabled = false}) => AiConfig(
        // 从没动过开关时，字段填全即视为启用（少一步操作）。
        enabled: forceEnabled || (_touchedSwitch ? _enabled : _fieldsComplete),
        provider: _provider,
        baseUrl: _effectiveBaseUrl,
        apiKey: _apiKey.text.trim(),
        model: _model.text.trim(),
        temperature: ref.read(aiConfigProvider).temperature,
      );

  @override
  void initState() {
    super.initState();
    final config = ref.read(aiConfigProvider);
    _baseUrl = TextEditingController(text: config.baseUrl);
    _apiKey = TextEditingController(text: config.apiKey);
    _model = TextEditingController(text: config.model);
    _enabled = config.enabled;
    _provider = config.provider.isNotEmpty
        ? config.provider
        : (aiVendorByUrl(config.baseUrl)?.id ?? '');
    _syncModelList();
    if (_apiKey.text.trim().isNotEmpty || _isLocal) {
      unawaited(_refreshModels(silent: true));
    }
  }

  /// 按当前厂商把模型候选重置为「预置清单 + 当前模型」。
  void _syncModelList() {
    final v = _vendor;
    final list = <String>[
      if (v != null && v.defaultModel.isNotEmpty) v.defaultModel,
      ...?v?.fallbackModels,
      if (_model.text.trim().isNotEmpty) _model.text.trim(),
    ];
    _models = list.toSet().toList();
    _modelHint = null;
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    _model.dispose();
    super.dispose();
  }

  // ---------- 交互 ----------

  void _selectVendor(String id) {
    final v = aiVendorById(id);
    setState(() {
      _provider = v?.id ?? '';
      _testMsg = null;
      if (v != null) {
        _baseUrl.text = v.baseUrl;
        // 从别的厂商切过来时，把模型切到该厂商的默认模型。
        if (!v.fallbackModels.contains(_model.text.trim()) ||
            _model.text.trim().isEmpty) {
          _model.text = v.defaultModel;
        }
      }
      _syncModelList();
    });
    HapticFeedback.selectionClick();
    if (_apiKey.text.trim().isNotEmpty || _isLocal) {
      unawaited(_refreshModels());
    }
  }

  /// 拉取实时模型列表（失败保留预置清单 + 展示原因，不阻塞）。
  Future<void> _refreshModels({bool silent = false}) async {
    if (_loadingModels) return;
    final draft = _draft();
    if (draft.needsKey && draft.apiKey.trim().isEmpty) {
      setState(() => _modelHint = '填入 API Key 后可实时获取模型列表');
      return;
    }
    setState(() {
      _loadingModels = true;
      if (!silent) _modelHint = null;
    });
    try {
      final list = await AiClient(draft).listModels();
      if (!mounted) return;
      setState(() {
        _models = list;
        _modelHint = '已实时获取 ${list.length} 个模型';
        // 当前模型不在列表里时保留不动：用户可能是手填的接入点名/微调名。
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (_models.isEmpty) {
          _models = [...?_vendor?.fallbackModels];
        }
        _modelHint = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _modelHint = '获取模型列表失败：$e');
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  Future<void> _pickModel() async {
    if (_models.isEmpty) {
      showAutoToast(context, '暂无模型候选，请在下方手动填写模型名');
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _ModelSheet(
        models: _models,
        current: _model.text.trim(),
        title: _vendor?.name ?? '选择模型',
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == _ModelSheet.manualSentinel) {
      final ctl = TextEditingController(text: _model.text.trim());
      final manual = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('手动填写模型名'),
          content: TextField(
            controller: ctl,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '模型名',
              hintText: '如 deepseek-chat / ep-2024xxxx',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('确定'),
            ),
          ],
        ),
      );
      if (manual != null && manual.isNotEmpty) {
        setState(() => _model.text = manual);
      }
      return;
    }
    setState(() => _model.text = picked);
  }

  Future<void> _copyConsoleUrl() async {
    final url = _vendor?.consoleUrl;
    if (url == null || url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) showAutoToast(context, '已复制申请地址，去浏览器打开即可');
  }

  Future<void> _save() async {
    if (_saving) return;
    final draft = _draft();
    final err = _validate(draft);
    if (err != null) {
      showAutoToast(context, err);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(aiConfigProvider.notifier).save(draft);
      if (!mounted) return;
      setState(() => _enabled = draft.enabled);
      showAutoToast(context, '已保存');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    if (_testing) return;
    final draft = _draft(forceEnabled: true);
    final err = _validate(draft);
    if (err != null) {
      showAutoToast(context, err);
      return;
    }
    setState(() {
      _testing = true;
      _testMsg = null;
    });
    final sw = Stopwatch()..start();
    try {
      final reply = await AiClient(draft).testConnection();
      sw.stop();
      // 测试通过即自动保存，避免「测试成功但忘了保存」。
      await ref.read(aiConfigProvider.notifier).save(draft);
      if (!mounted) return;
      setState(() {
        _enabled = true;
        _testOk = true;
        _testMsg = '连接成功 · ${sw.elapsedMilliseconds} ms'
            '${reply.trim().isEmpty ? '' : ' · 模型回复「${_clip(reply.trim())}」'}';
      });
      HapticFeedback.mediumImpact();
      unawaited(_refreshModels(silent: true));
    } on AiException catch (e) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testMsg = '连接失败：${e.message}';
      });
    } catch (e) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testMsg = '连接失败：$e';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  String? _validate(AiConfig draft) {
    if (draft.baseUrl.trim().isEmpty) return '请选择服务商或填写 API 地址';
    if (draft.model.trim().isEmpty) return '请选择或填写模型';
    if (draft.needsKey && draft.apiKey.trim().isEmpty) return '请填写 API Key';
    return null;
  }

  static String _clip(String s) {
    final oneLine = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 24 ? oneLine : '${oneLine.substring(0, 24)}…';
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 助手设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _intro(cs),
          const SizedBox(height: 12),
          FormSection(
            label: '选择服务商',
            subtitle: '选好后地址与默认模型会自动填好',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in aiVendors)
                  SelectChip(
                    v.name,
                    selected: _provider == v.id,
                    color: cs.primary,
                    onSelected: (_) => _selectVendor(v.id),
                  ),
                SelectChip(
                  '自定义',
                  selected: _provider.isEmpty,
                  color: cs.primary,
                  icon: PhosphorIconsDuotone.slidersHorizontal,
                  onSelected: (_) => _selectVendor(''),
                ),
              ],
            ),
          ),
          if (_vendor == null) ...[
            const SizedBox(height: 12),
            FormSection(
              label: '自定义接口',
              subtitle: '任意 OpenAI 兼容服务（自建网关 / 代理 / 中转）',
              child: Column(
                children: [
                  TextFormField(
                    controller: _baseUrl,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'API 地址',
                      hintText: 'https://example.com/v1',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _model,
                    textInputAction: TextInputAction.done,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: '模型名',
                      hintText: 'deepseek-chat / gpt-4o-mini',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          FormSection(
            label: 'API Key',
            subtitle: _isLocal ? '本地服务无需 Key，留空即可' : '只需粘贴 Key 即可完成配置',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _apiKey,
                  obscureText: _obscureKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: 'API Key',
                    hintText: _vendor?.keyPrefix ?? 'sk-…',
                    helperText: _isLocal ? '本地 Ollama 不校验 Key' : _vendor?.keyHint,
                    suffixIcon: IconButton(
                      tooltip: _obscureKey ? '显示' : '隐藏',
                      icon: Icon(
                        _obscureKey
                            ? PhosphorIconsDuotone.eye
                            : PhosphorIconsDuotone.eyeSlash,
                        size: 18,
                      ),
                      onPressed: () =>
                          setState(() => _obscureKey = !_obscureKey),
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                  onFieldSubmitted: (_) => _test(),
                ),
                if (!_isLocal) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _vendor == null
                              ? 'Key 只存本机钥匙串，不上传'
                              : '还没有 Key？复制申请地址到浏览器创建',
                          style: AppTheme.caption(p.textTertiary),
                        ),
                      ),
                      if ((_vendor?.consoleUrl ?? '').isNotEmpty)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                          ),
                          onPressed: _copyConsoleUrl,
                          icon: const Icon(
                            PhosphorIconsDuotone.copy,
                            size: 15,
                          ),
                          label: const Text('复制申请地址'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          FormSection(
            label: '模型',
            subtitle: _vendor == null ? null : '点按选择，或点右上刷新重新获取',
            child: _modelField(cs),
          ),
          if (_vendor != null) ...[
            const SizedBox(height: 8),
            _endpointRow(p),
          ],
          const SizedBox(height: 16),
          if (_testMsg != null) ...[
            _testBanner(p),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(AppTheme.fieldHeight),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
                    ),
                  ),
                  onPressed: _testing ? null : _test,
                  child: _testing
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text('测试中…'),
                            ],
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(PhosphorIconsDuotone.plugsConnected, size: 18),
                            SizedBox(width: 6),
                            Text('测试连接'),
                          ],
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: LoadingButton(
                  onPressed: _save,
                  loading: _saving,
                  label: '保存',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '隐私说明：AI 功能会把相关宠物数据发送到你配置的 API 服务商；'
            '不配置则完全不发送，一句话记录会自动使用本地规则解析。',
            style: AppTheme.caption(cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _intro(ColorScheme cs) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '三步完成：选服务商 → 粘贴 API Key → 测试连接（通过后自动保存）',
            style: AppTheme.footnote(cs.onSurfaceVariant),
          ),
        ),
        Switch(
          value: _enabled,
          onChanged: (v) => setState(() {
            _enabled = v;
            _touchedSwitch = true;
          }),
        ),
      ],
    );
  }

  Widget _modelField(ColorScheme cs) {
    final p = context.palette;
    final current = _model.text.trim();
    return InkWell(
      onTap: _loadingModels ? null : _pickModel,
      borderRadius: BorderRadius.circular(AppTheme.fieldRadius),
      child: InputDecorator(
        isEmpty: false,
        decoration: InputDecoration(
          labelText: '模型',
          helperText: _modelHint ?? '当前：${current.isEmpty ? '未选择' : current}',
          helperMaxLines: 2,
          suffixIcon: IconButton(
            tooltip: '刷新模型列表',
            icon: _loadingModels
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(PhosphorIconsDuotone.arrowsClockwise, size: 18),
            onPressed: _loadingModels ? null : _refreshModels,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                current.isEmpty ? '点按选择模型' : current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.body(p.textPrimary).copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Icon(
              PhosphorIconsDuotone.caretDown,
              size: 16,
              color: p.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _endpointRow(ChongjiPalette p) {
    return Row(
      children: [
        Icon(
          PhosphorIconsDuotone.linkSimple,
          size: 14,
          color: p.textTertiary,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _effectiveBaseUrl,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.caption(p.textTertiary),
          ),
        ),
      ],
    );
  }

  Widget _testBanner(ChongjiPalette p) {
    final ok = _testOk;
    final color = ok ? AppTheme.okGreen : AppTheme.warnRed;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok
                ? PhosphorIconsDuotone.checkCircle
                : PhosphorIconsDuotone.warningCircle,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _testMsg ?? '',
              style: AppTheme.footnote(p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 模型选择弹层：搜索 + 列表 + 手动填写入口。
class _ModelSheet extends StatefulWidget {
  const _ModelSheet({
    required this.models,
    required this.current,
    required this.title,
  });

  static const String manualSentinel = '__manual__';

  final List<String> models;
  final String current;
  final String title;

  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = context.palette;
    final list = _q.isEmpty
        ? widget.models
        : widget.models
            .where((m) => m.toLowerCase().contains(_q.toLowerCase()))
            .toList();
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.title} · 模型',
                      style: AppTheme.cardTitle(cs.onSurface),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(PhosphorIconsDuotone.x, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: false,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索模型…',
                  prefixIcon: Icon(PhosphorIconsDuotone.magnifyingGlass,
                      size: 18),
                ),
                onChanged: (v) => setState(() => _q = v.trim()),
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '没有匹配的模型',
                        style: AppTheme.subhead(p.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final m = list[i];
                        final selected = m == widget.current;
                        return ListTile(
                          dense: true,
                          title: Text(
                            m,
                            style: AppTheme.subhead(
                              selected ? cs.primary : cs.onSurface,
                            ),
                          ),
                          trailing: selected
                              ? Icon(PhosphorIconsDuotone.check,
                                  size: 18, color: cs.primary)
                              : null,
                          onTap: () => Navigator.pop(context, m),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(PhosphorIconsDuotone.pencilSimple,
                  size: 18, color: p.textSecondary),
              title: Text('手动填写模型名', style: AppTheme.subhead(cs.onSurface)),
              onTap: () =>
                  Navigator.pop(context, _ModelSheet.manualSentinel),
            ),
          ],
        ),
      ),
    );
  }
}
