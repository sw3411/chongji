import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/photo_exif.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';
import '../../core/cloud/cb_social.dart';

/// 添加 / 编辑时刻。
class MomentFormPage extends ConsumerStatefulWidget {
  const MomentFormPage({super.key, this.existingId});

  final String? existingId;

  @override
  ConsumerState<MomentFormPage> createState() => _MomentFormPageState();
}

class _MomentFormPageState extends ConsumerState<MomentFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _notesController = TextEditingController();
  final _locationController = TextEditingController();
  String _snap = '';
  int _snapImages = 0;

  String _visibility = 'family'; // family/friends/public/private
  String? _socialPostId; // 已发布的社交动态 id（撤回用）
  MomentType _type = MomentType.custom;
  DateTime _date = DateTime.now();
  List<String> _imagePaths = [];
  String _petId = '';
  bool _loading = true;
  bool _saving = false;

  bool get _isEdit => widget.existingId != null;

  /// 朋友 / 全网可见才进入社交明文层；家庭 / 仅自己绝不出家庭加密层。
  bool get _wantsSocial => _visibility == 'friends' || _visibility == 'public';

  @override
  void initState() {
    super.initState();
    _load();
  }

  static const _momentIcons = <MomentType, IconData>{
    MomentType.birthday: PhosphorIconsDuotone.cake,
    MomentType.outing: PhosphorIconsDuotone.airplaneTakeoff,
    MomentType.grooming: PhosphorIconsDuotone.scissors,
    MomentType.adoption: PhosphorIconsDuotone.houseLine,
    MomentType.anniversary: PhosphorIconsDuotone.heart,
    MomentType.custom: PhosphorIconsDuotone.pawPrint,
  };
  static IconData _momentIcon(MomentType t) =>
      _momentIcons[t] ?? PhosphorIconsDuotone.camera;

  static String _safeVisibility(String v) =>
      const {'family', 'friends', 'public', 'private'}.contains(v)
          ? v
          : 'family';

  Future<void> _load() async {
    final pet = ref.read(currentPetProvider);
    _petId = pet?.id ?? '';
    if (widget.existingId != null) {
      final m = await ref.read(momentRepoProvider).getById(widget.existingId!);
      if (m != null && mounted) {
        _petId = m.petId;
        _type = m.type;
        _date = m.date;
        _imagePaths = m.imagePaths;
        // 编辑态回填可见范围与社交动态关联（v7 前的旧行兜底 family/null）。
        _visibility = _safeVisibility(m.visibility);
        _socialPostId =
            (m.socialPostId?.isEmpty ?? true) ? null : m.socialPostId;
        _titleController.text = m.title;
        _notesController.text = m.notes ?? '';
        _locationController.text = m.location ?? '';
      }
    }
    if (mounted) {
      _snap = FormExitGuard.snapshot(
          [_titleController, _notesController, _locationController]);
      _snapImages = _imagePaths.length;
      setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickImages() async {
    final picked = await ImageStore.pickFromGalleryWithExif(
        maxCount: 9 - _imagePaths.length);
    if (picked.isEmpty) return;
    setState(() => _imagePaths.addAll(picked.map((e) => e.$1)));

    // 按第一张有信息的照片自动填日期与位置（多张不一致以第一张为准）。
    PhotoExif? firstWithDate;
    PhotoExif? firstWithGps;
    for (final (_, exif) in picked) {
      firstWithDate ??= exif.takenAt != null ? exif : null;
      firstWithGps ??= (exif.lat != null && exif.lng != null) ? exif : null;
      if (firstWithDate != null && firstWithGps != null) break;
    }
    final tips = <String>[];
    final date = firstWithDate?.takenAt;
    if (date != null) {
      setState(() => _date = DateTime(date.year, date.month, date.day));
      tips.add('日期 ${date.month}月${date.day}日');
    }
    final gps = firstWithGps;
    if (gps?.lat != null && gps?.lng != null) {
      final place = await PhotoExifReader.placeName(gps!.lat!, gps.lng!);
      if (place != null && place.isNotEmpty) {
        setState(() => _locationController.text = place);
        tips.add('位置 $place');
      }
    }
    if (mounted) {
      if (tips.isNotEmpty) {
        showAutoToast(context, '已按照片自动填写：${tips.join('，')}');
      } else {
        // 一张照片都没读出时间/位置：明确告知原因，避免“没反应”的困惑。
        showAutoToast(context,
            '照片里没有拍摄时间/位置信息（截图、微信图片常见），请手动确认日期');
      }
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (!await ensureWritable(ref, context, _petId)) return;
    if (!mounted) return;

    if (_petId.isEmpty) {
      showAutoToast(context, '请先添加宠物');
      return;
    }
    setState(() => _saving = true);
    try {
      // 社交联动：朋友/全网 → 发布（编辑时先撤旧再重发）；家庭/仅自己 →
      // 撤回已发动态。云端失败不阻塞本地保存，但必须 toast 告知。
      final (socialPostId, socialError) = await _syncSocialPost();
      await ref.read(momentRepoProvider).upsert(Moment(
            id: widget.existingId ?? '',
            petId: _petId,
            type: _type,
            date: DateTime(_date.year, _date.month, _date.day),
            title: _titleController.text.trim(),
            notes: _notesController.text.trim().isEmpty
                ? null
                : _notesController.text.trim(),
            location: _locationController.text.trim().isEmpty
                ? null
                : _locationController.text.trim(),
            imagePaths: _imagePaths,
            visibility: _visibility,
            socialPostId: socialPostId,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ));
      autoPushIfNeeded(ref, _petId);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, socialError ?? '已保存 📸');
        context.pop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 同步社交层，返回（本地应记录的云端动态 id，失败提示文案）。
  ///
  /// - 新建 + 朋友/全网 → 发布并记录 id；
  /// - 编辑且已发布 + 朋友/全网 → 先撤回旧动态再重发（文本/图片都可能变，
  ///   重新发布最简单可靠）；
  /// - 编辑且已发布 + 家庭/仅自己 → 撤回旧动态，id 置空；
  /// - 家庭/仅自己且从未发布 → 完全不碰社交层（绝不外泄）。
  Future<(String?, String?)> _syncSocialPost() async {
    final oldPostId = (_socialPostId?.isEmpty ?? true) ? null : _socialPostId;
    if (!_wantsSocial && oldPostId == null) return (null, null);
    var postId = oldPostId;
    try {
      final social = CbSocial(ref.read(cbClientProvider));
      if (postId != null) {
        try {
          await social.deleteMoment(postId);
          postId = null;
        } catch (_) {
          // 旧动态没撤掉就不要再发，否则一条时刻会出现两条动态。
          return (postId, '已保存，但撤回旧动态失败');
        }
      }
      if (!_wantsSocial) return (null, null);
      try {
        final pet = await ref.read(petRepoProvider).getById(_petId);
        postId = await social.publishMomentWithImages(
          text: [
            _titleController.text.trim(),
            _notesController.text.trim(),
          ].where((s) => s.isNotEmpty).join('\n'),
          localImagePaths: _imagePaths,
          petName: pet?.name ?? '',
          visibility: _visibility,
        );
      } catch (_) {
        return (null, '已保存，但发布到动态圈失败');
      }
    } catch (_) {
      return (postId, '已保存，但同步到动态圈失败');
    }
    return (postId, null);
  }

  Future<void> _delete() async {
    if (!await ensureWritable(ref, context, _petId)) return;
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个时刻？'),
        content: const Text('照片记录删除后不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.warnRed),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // 已发布到动态圈 → 先撤回云端动态（失败不阻塞本地删除，但要 toast，
    // 否则用户会以为动态也跟着没了）。
    var socialWithdrawFailed = false;
    if (_socialPostId != null && _socialPostId!.isNotEmpty) {
      try {
        await CbSocial(ref.read(cbClientProvider))
            .deleteMoment(_socialPostId!);
      } catch (_) {
        socialWithdrawFailed = true;
      }
    }
    await ref.read(momentRepoProvider).delete(widget.existingId!);
    if (mounted) {
      showAutoToast(
        context,
        socialWithdrawFailed ? '已删除本地记录，但动态圈撤回失败' : '已删除',
      );
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) return Scaffold(body: loadingView);
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];

    return FormExitGuard(
      dirty: () =>
          FormExitGuard.snapshot(
                  [_titleController, _notesController, _locationController]) !=
              _snap ||
              _imagePaths.length != _snapImages,
      child: Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? '编辑时刻' : '记录时刻'),
        // 时刻类型身份芯片：随选中类型联动（与各表单同语言）。
        leading: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _momentIcon(_type),
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ),
        leadingWidth: 52,
        actions: [
          if (_isEdit)
            IconButton(
              icon: const Icon(PhosphorIconsDuotone.trashSimple),
              tooltip: '删除时刻',
              onPressed: () {
                HapticFeedback.heavyImpact();
                _delete();
              },
            ),
        ],
      ),
      bottomNavigationBar: FormSaveBar(
        loading: _saving,
        onPressed: _saving ? null : _save,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (pets.length > 1) ...[
              FormSection(
                label: '属于',
                child: Wrap(
                  spacing: 8,
                  children: pets
                      .map((p) => SelectChip(
                            p.name,
                            selected: p.id == _petId,
                            onSelected: (_) => setState(() => _petId = p.id),
                          ))
                      .toList(),
                ),
              ),
              const SizedBox(height: 12),
            ],
            FormSection(
              label: '可见范围',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (v, label) in [
                        ('family', '家庭'),
                        ('friends', '朋友'),
                        ('public', '全网公开'),
                        ('private', '仅自己'),
                      ])
                        SelectChip(
                          label,
                          selected: _visibility == v,
                          onSelected: (_) => setState(() => _visibility = v),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _visibility == 'family'
                        ? '仅家庭内可见（家人同步查看），不会出现在动态圈'
                        : _visibility == 'private'
                            ? '只保存在本机，任何人都看不到'
                            : _visibility == 'friends'
                                ? '发布到动态圈「好友」页——你的好友可见'
                                : '发布到动态圈「全网」页——所有用户可见',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _visibility == 'family' || _visibility == 'private'
                              ? null
                              : AppTheme.goldText,
                        ),
                  ),
                  // 社交层图片上限 3 张：明确告知，不能让用户以为全发出去了。
                  if (_wantsSocial && _imagePaths.length > 3) ...[
                    const SizedBox(height: 6),
                    Text(
                      '动态圈只展示前 3 张照片，其余 ${_imagePaths.length - 3} 张不会出现在动态圈',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppTheme.goldText,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            FormSection(
              label: '类型与日期',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: MomentType.values
                        .map((t) => SelectChip(
                              t.label,
                              selected: _type == t,
                              color: momentTypeColor(t),
                              onSelected: (_) => setState(() => _type = t),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 16),
                  InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: '日期',
                        suffixIcon: Icon(PhosphorIconsDuotone.calendarBlank,
                            size: 20, color: cs.primary),
                      ),
                      child: Text(
                        '${_date.year}年${_date.month}月${_date.day}日',
                        style: AppTheme.body(cs.onSurface).copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FormSection(
              label: '这一刻',
              child: Column(
                children: [
                  TextFormField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: '标题',
                      hintText: '如 去海边玩水啦',
                    ),
                    style: AppTheme.body(cs.onSurface),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? '写个标题吧' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _locationController,
                    decoration: const InputDecoration(
                      labelText: '地点（可选）',
                      hintText: '如 青岛金沙滩',
                    ),
                    style: AppTheme.body(cs.onSurface),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _notesController,
                maxLength: 2000,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: '记录（可选）',
                      hintText: '今天发生了什么？',
                    ),
                    style: AppTheme.body(cs.onSurface),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FormSection(
              label: '照片（$_imagePaths.length/9'
                  '${_wantsSocial && _imagePaths.length > 3 ? ' · 动态圈前 3 张' : ''}）',
              child: SizedBox(
                height: 86,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final path in _imagePaths)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Stack(
                          children: [
                            LocalImage(path, size: 80, borderRadius: 10),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: GestureDetector(
                                onTap: () =>
                                    setState(() => _imagePaths.remove(path)),
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  decoration: const BoxDecoration(
                                    color: Colors.black54,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(PhosphorIconsDuotone.x,
                                      size: 16, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_imagePaths.length < 9)
                      GestureDetector(
                        onTap: _pickImages,
                        child: Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color:
                              cs.surfaceContainerHighest.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: cs.outlineVariant),
                        ),
                        child: Icon(PhosphorIconsDuotone.plusCircle,
                            color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    ),
    );
  }
}
