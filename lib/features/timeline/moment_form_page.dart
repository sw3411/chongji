import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/features.dart';
import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_social.dart';
import '../../core/utils/photo_exif.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// 添加 / 编辑时刻。
class MomentFormPage extends ConsumerStatefulWidget {
  const MomentFormPage({super.key, this.existingId, this.initialDate});

  final String? existingId;

  /// 新建时预填的日期（日历页带入）。
  final DateTime? initialDate;

  @override
  ConsumerState<MomentFormPage> createState() => _MomentFormPageState();
}

class _MomentFormPageState extends ConsumerState<MomentFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _notesController = TextEditingController();
  final _locationController = TextEditingController();

  String _snapText = '';
  String _snapState = '';

  String _visibility = 'family';
  String? _socialPostId;

  /// 打开表单时已发布的图片（动态圈只展示前 3 张）。
  List<String> _publishedImages = const [];
  MomentType _type = MomentType.custom;
  DateTime _date = DateTime.now();
  List<String> _imagePaths = [];
  String _petId = '';
  bool _loading = true;
  bool _saving = false;

  bool get _isEdit => widget.existingId != null;
  bool get _wantsSocial => _visibility == 'friends' || _visibility == 'public';

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate ?? DateTime.now();
    _load();
  }

  static String _safeVisibility(String v) =>
      const {'family', 'friends', 'public', 'private'}.contains(v)
          ? v
          : 'family';

  String _textSnap() => FormExitGuard.snapshot(
        [_titleController, _notesController, _locationController],
      );

  String _stateSnap() =>
      '$_petId|$_visibility|${_type.name}|${_date.year}-${_date.month}-${_date.day}|${_imagePaths.join('\u0000')}';

  Future<void> _load() async {
    final pet = ref.read(currentPetProvider);
    _petId = pet?.id ?? '';
    if (widget.existingId != null) {
      final m = await ref.read(momentRepoProvider).getById(widget.existingId!);
      if (m != null && mounted) {
        _petId = m.petId;
        _type = m.type;
        _date = m.date;
        _imagePaths = [...m.imagePaths];
        _publishedImages = m.imagePaths.take(3).toList();
        _visibility = _safeVisibility(m.visibility);
        _socialPostId =
            (m.socialPostId?.isEmpty ?? true) ? null : m.socialPostId;
        _titleController.text = m.title;
        _notesController.text = m.notes ?? '';
        _locationController.text = m.location ?? '';
      }
    }
    if (mounted) {
      _snapText = _textSnap();
      _snapState = _stateSnap();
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

  Future<void> _pickCamera() async {
    final path = await ImageStore.pickFromCamera();
    if (path != null && mounted) {
      setState(() => _imagePaths.add(path));
    }
  }

  Future<void> _pickImages() async {
    final picked = await ImageStore.pickFromGalleryWithExif(
      maxCount: 9 - _imagePaths.length,
    );
    if (picked.isEmpty) return;
    setState(() => _imagePaths.addAll(picked.map((e) => e.$1)));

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
        showAutoToast(
          context,
          '照片里没有拍摄时间/位置信息（截图、微信图片常见），请手动确认日期',
        );
      }
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    if (!await ensureWritable(ref, context, _petId)) return;
    if (!mounted) return;

    if (_petId.isEmpty) {
      showAutoToast(context, '请先添加宠物');
      return;
    }
    setState(() => _saving = true);
    try {
      final (socialPostId, socialError) = await _syncSocialPost();
      await ref.read(momentRepoProvider).upsert(
            Moment(
              id: widget.existingId ?? '',
              petId: _petId,
              type: _type,
              date: DateTime(_date.year, _date.month, _date.day),
              title: _titleController.text.trim().isEmpty
                  ? _type.label
                  : _titleController.text.trim(),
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
            ),
          );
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

  String get _socialText => [
        _titleController.text.trim(),
        _notesController.text.trim(),
      ].where((s) => s.isNotEmpty).join('\n');

  Future<(String?, String?)> _syncSocialPost() async {
    final oldPostId = (_socialPostId?.isEmpty ?? true) ? null : _socialPostId;
    if (!_wantsSocial && oldPostId == null) return (null, null);
    var postId = oldPostId;
    try {
      final social = CbSocial(ref.read(cbClientProvider));
      // 图片没变就原地更新：重发会丢掉已有的点赞和评论。
      if (postId != null &&
          _wantsSocial &&
          listEquals(_publishedImages, _imagePaths.take(3).toList())) {
        final pet = await ref.read(petRepoProvider).getById(_petId);
        if (await social.updateMoment(
          postId,
          text: _socialText,
          petName: pet?.name ?? '',
          visibility: _visibility,
        )) {
          return (postId, null);
        }
        postId = null; // 云端那条已不在，下面重新发布
      }
      if (postId != null) {
        try {
          await social.deleteMoment(postId);
          postId = null;
        } catch (_) {
          return (postId, '已保存，但撤回旧动态失败');
        }
      }
      if (!_wantsSocial) return (null, null);
      try {
        final pet = await ref.read(petRepoProvider).getById(_petId);
        postId = await social.publishMomentWithImages(
          text: _socialText,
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

    final confirmed = await showConfirmDialog(
      context,
      title: '删除这个时刻？',
      content: '照片记录删除后不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    var socialWithdrawFailed = false;
    if (_socialPostId != null && _socialPostId!.isNotEmpty) {
      try {
        await CbSocial(ref.read(cbClientProvider)).deleteMoment(_socialPostId!);
      } catch (_) {
        socialWithdrawFailed = true;
      }
    }
    await ref.read(momentRepoProvider).delete(widget.existingId!);
    autoPushIfNeeded(ref, _petId);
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
    final p = context.palette;
    if (_loading) return Scaffold(body: loadingView);
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];

    return FormExitGuard(
      dirty: () => _textSnap() != _snapText || _stateSnap() != _snapState,
      child: PageScaffold(
        title: _isEdit ? '编辑时刻' : '记录时刻',
        showBack: true,
        titleWidget: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: momentTypeColor(_type, p).withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                momentTypeIcon(_type),
                size: 16,
                color: momentTypeColor(_type, p),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _isEdit ? '编辑时刻' : '记录时刻',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.largeTitle(p.textPrimary, size: 19),
              ),
            ),
          ],
        ),
        actions: [
          if (_isEdit)
            IconButton(
              icon: Icon(
                PhosphorIconsDuotone.trashSimple,
                color: p.danger,
              ),
              tooltip: '删除时刻',
              onPressed: () {
                HapticFeedback.heavyImpact();
                _delete();
              },
            ),
        ],
        bottomNavigationBar: FormSaveBar(
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            children: [
              // 先选照片：拍摄日期与地点会自动带出，后面少填两项。
              FormSection(
                label:
                    '照片（${_imagePaths.length}/9${_wantsSocial && _imagePaths.length > 3 ? ' · 动态圈前 3 张' : ''}）',
                child: PhotoPickerStrip(
                  paths: _imagePaths,
                  maxCount: 9,
                  onPickGallery: _pickImages,
                  onPickCamera: _pickCamera,
                  onRemove: (path) => setState(() => _imagePaths.remove(path)),
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label: '这一刻',
                child: Column(
                  children: [
                    TextFormField(
                      controller: _titleController,
                      maxLength: 100,
                      decoration: InputDecoration(
                        labelText: '标题（可选）',
                        hintText: '不填则记为「${_type.label}」',
                        counterText: '',
                      ),
                      style: AppTheme.body(p.textPrimary),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _locationController,
                      maxLength: 100,
                      decoration: const InputDecoration(
                        labelText: '地点（可选）',
                        hintText: '如 青岛金沙滩',
                        counterText: '',
                      ),
                      style: AppTheme.body(p.textPrimary),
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
                      style: AppTheme.body(p.textPrimary),
                    ),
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
                          .map(
                            (t) => SelectChip(
                              t.label,
                              icon: momentTypeIcon(t),
                              selected: _type == t,
                              color: momentTypeColor(t, p),
                              onSelected: (_) => setState(() => _type = t),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 16),
                    FormDateField(
                      label: '日期',
                      value: _date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      onChanged: (d) => setState(() => _date = d),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (pets.length > 1) ...[
                FormSection(
                  label: '属于',
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: pets
                        .map(
                          (pet) => SelectChip(
                            pet.name,
                            selected: pet.id == _petId,
                            onSelected: (_) => setState(() => _petId = pet.id),
                          ),
                        )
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
                          // 社交隐藏期间不提供新发布；已发布的仍显示，方便改回家庭或撤下。
                          if (kSocialEnabled || _visibility == 'friends')
                            ('friends', '朋友'),
                          if (kSocialEnabled || _visibility == 'public')
                            ('public', '全网公开'),
                          ('private', '仅自己'),
                        ])
                          SelectChip(
                            label,
                            selected: _visibility == v,
                            color: (v == 'friends' || v == 'public')
                                ? p.goldText
                                : null,
                            onSelected: (_) => setState(() => _visibility = v),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _visibility == 'family'
                          ? '家人同步后可以看到'
                          : _visibility == 'private'
                              ? '只保存在本机，任何人都看不到'
                              : _visibility == 'friends'
                                  ? '发布到动态圈「好友」页——你的好友可见'
                                  : '发布到动态圈「全网」页——所有用户可见',
                      style: AppTheme.footnote(
                        (_visibility == 'family' || _visibility == 'private')
                            ? p.textSecondary
                            : p.goldText,
                      ),
                    ),
                    if (_wantsSocial && _imagePaths.length > 3) ...[
                      const SizedBox(height: 8),
                      StatusBanner(
                        message:
                            '动态圈只展示前 3 张照片，其余 ${_imagePaths.length - 3} 张不会出现在动态圈',
                        tone: StatusBannerTone.gold,
                      ),
                    ],
                  ],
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
