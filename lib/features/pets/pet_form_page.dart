import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/collar.dart';
import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/breeds.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// 添加 / 编辑宠物。新建时可选填初始体重（自动生成一条体重记录）。
class PetFormPage extends ConsumerStatefulWidget {
  const PetFormPage({super.key, this.existingId});

  final String? existingId;

  @override
  ConsumerState<PetFormPage> createState() => _PetFormPageState();
}

class _PetFormPageState extends ConsumerState<PetFormPage> {
  static const _uuid = Uuid();

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _breedController = TextEditingController();
  final _weightController = TextEditingController();
  final _targetWeightController = TextEditingController();
  final _notesController = TextEditingController();
  String _snap = '';
  String _snapState = '';

  PetSpecies _species = PetSpecies.dog;
  PetGender _gender = PetGender.unknown;
  bool _neutered = false;
  DateTime? _birthday;
  DateTime? _adoptionDate;
  String? _avatarPath;
  CollarColor? _collar;
  bool _saving = false;
  bool _loaded = false;

  bool get _isEdit => widget.existingId != null;

  @override
  void initState() {
    super.initState();
    if (_isEdit) {
      _loadExisting();
    } else {
      // 新建态必须立即拍初始快照，避免用户未填任何内容直接返回时误触发放弃提示。
      _snap = _controllersSnapshot();
      _snapState = _stateSnapshot();
      _loaded = true;
    }
  }

  Future<void> _loadExisting() async {
    final pet = await ref.read(petRepoProvider).getById(widget.existingId!);
    if (pet != null && mounted) {
      _nameController.text = pet.name;
      if (pet.targetWeight != null) {
        _targetWeightController.text = pet.targetWeight!.toStringAsFixed(1);
      }
      _breedController.text = pet.breed ?? '';
      _notesController.text = pet.notes ?? '';
      setState(() {
        _species = pet.species;
        _gender = pet.gender;
        _neutered = pet.neutered;
        _birthday = pet.birthday;
        _adoptionDate = pet.adoptionDate;
        _avatarPath = pet.avatarPath;
        _collar = ref.read(petCollarProvider(pet.id));
        _loaded = true;
      });
      _snap = _controllersSnapshot();
      _snapState = _stateSnapshot();
    }
  }

  String _controllersSnapshot() => FormExitGuard.snapshot([
        _nameController,
        _breedController,
        _weightController,
        _targetWeightController,
        _notesController,
      ]);

  String _stateSnapshot() =>
      '$_species|$_gender|$_neutered|$_birthday|$_adoptionDate|$_avatarPath|$_collar';

  /// 新宠物没手动选时会自动分到的颜色。
  CollarColor _suggestedCollar() {
    final count =
        (ref.watch(petsProvider).valueOrNull ?? const <Pet>[]).length;
    return CollarColor.values[count % CollarColor.values.length];
  }

  @override
  void dispose() {
    _nameController.dispose();
    _breedController.dispose();
    _weightController.dispose();
    _targetWeightController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final p = context.palette;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(PhosphorIconsDuotone.camera),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(sheetCtx, 'camera'),
            ),
            ListTile(
              leading: const Icon(PhosphorIconsDuotone.image),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(sheetCtx, 'gallery'),
            ),
            if (_avatarPath != null)
              ListTile(
                leading: Icon(
                  PhosphorIconsDuotone.trashSimple,
                  color: p.danger,
                ),
                title: Text('移除头像', style: TextStyle(color: p.danger)),
                onTap: () => Navigator.pop(sheetCtx, 'remove'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == 'camera') {
      final path = await ImageStore.pickFromCamera();
      if (path != null && mounted) setState(() => _avatarPath = path);
    } else if (action == 'gallery') {
      final paths = await ImageStore.pickFromGallery(maxCount: 1);
      if (paths.isNotEmpty && mounted) setState(() => _avatarPath = paths.first);
    } else if (action == 'remove') {
      setState(() => _avatarPath = null);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    if (_isEdit && !await ensureWritable(ref, context, widget.existingId)) {
      return;
    }
    if (!mounted) return;
    setState(() => _saving = true);
    final hadPets = (ref.read(petsProvider).valueOrNull ?? const <Pet>[])
        .where((p) => !p.isDeleted)
        .isNotEmpty;
    try {
      final repo = ref.read(petRepoProvider);
      final now = DateTime.now();
      final existing =
          _isEdit ? await repo.getById(widget.existingId!) : null;
      final pet = Pet(
        id: existing?.id ?? _uuid.v4(),
        name: _nameController.text.trim(),
        species: _species,
        breed: _breedController.text.trim().isEmpty
            ? null
            : _breedController.text.trim(),
        birthday: _birthday,
        adoptionDate: _adoptionDate,
        gender: _gender,
        neutered: _neutered,
        avatarPath: _avatarPath,
        targetWeight: double.tryParse(_targetWeightController.text.trim()),
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        deletedAt: existing?.deletedAt,
      );
      await repo.upsert(pet);
      final collar = _collar;
      if (collar != null) {
        await ref.read(collarChoicesProvider.notifier).choose(pet.id, collar);
      }

      if (!_isEdit) {
        final weight = double.tryParse(_weightController.text.trim());
        if (weight != null && weight > 0) {
          await ref.read(healthRepoProvider).upsert(
                HealthRecord(
                  id: '',
                  petId: pet.id,
                  type: HealthRecordType.weight,
                  date: DateTime(now.year, now.month, now.day),
                  value: weight,
                  createdAt: now,
                  updatedAt: now,
                ),
              );
        }
        ref.read(currentPetIdProvider.notifier).select(pet.id);
      }

      autoPushIfNeeded(ref, _isEdit ? widget.existingId : null);
      try {
        final settings = ref.read(appSettingsProvider);
        await NotificationService.syncPetReminders(
          pet,
          await ref.read(healthRepoProvider).getByPet(pet.id),
          enabled: settings.reminderEnabled,
          daysBefore: settings.reminderDaysBefore,
        );
      } catch (_) {}
      try {
        await rescheduleDailyDigest(ref.read);
      } catch (_) {}

      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, _isEdit ? '已保存' : '${pet.name} 已加入家庭 🎉');
        if (!_isEdit && !hadPets) {
          context.go('/home');
        } else {
          context.pop();
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (!_loaded) return Scaffold(body: loadingView);

    return FormExitGuard(
      dirty: () =>
          _controllersSnapshot() != _snap || _stateSnapshot() != _snapState,
      child: PageScaffold(
        title: _isEdit ? '编辑档案' : '添加宠物',
        showBack: true,
        bottomNavigationBar: FormSaveBar(
          label: _isEdit ? '保存修改' : '完成添加',
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            children: [
              Center(
                child: GestureDetector(
                  onTap: _pickAvatar,
                  child: Stack(
                    children: [
                      PetAvatar(
                        path: _avatarPath,
                        speciesIcon: PhosphorIconsDuotone.pawPrint,
                        size: 104,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: p.buttonBg,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.canvas, width: 2.5),
                          ),
                          child: const Icon(
                            PhosphorIconsDuotone.pencilSimple,
                            size: 16,
                            color: AppTheme.onFill,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              FormSection(
                label: '基本信息',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: _nameController,
                      maxLength: 100,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: '名字',
                        hintText: '它叫什么？',
                        counterText: '',
                      ),
                      style: AppTheme.body(p.textPrimary),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? '请填写名字' : null,
                    ),
                    const SizedBox(height: 16),
                    Text('物种', style: AppTheme.fieldLabel(p.textSecondary)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        (
                          PetSpecies.dog,
                          '狗',
                          PhosphorIconsDuotone.pawPrint,
                        ),
                        (
                          PetSpecies.cat,
                          '猫',
                          PhosphorIconsDuotone.cat,
                        ),
                        (
                          PetSpecies.other,
                          '其他',
                          PhosphorIconsDuotone.question,
                        ),
                      ]
                          .map(
                            (e) => SelectChip(
                              e.$2,
                              selected: _species == e.$1,
                              icon: e.$3,
                              onSelected: (_) {
                                setState(() {
                                  _species = e.$1;
                                  _breedController.clear();
                                });
                              },
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 16),
                    _BreedField(
                      controller: _breedController,
                      species: _species,
                    ),
                    const SizedBox(height: 16),
                    Text('性别', style: AppTheme.fieldLabel(p.textSecondary)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        (PetGender.male, '男孩'),
                        (PetGender.female, '女孩'),
                        (PetGender.unknown, '不填'),
                      ]
                          .map(
                            (e) => SelectChip(
                              e.$2,
                              selected: _gender == e.$1,
                              onSelected: (_) => setState(() => _gender = e.$1),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('已绝育', style: AppTheme.body(p.textPrimary)),
                      subtitle: Text(
                        '影响 AI 热量估算',
                        style: AppTheme.caption(p.textSecondary),
                      ),
                      value: _neutered,
                      onChanged: (v) => setState(() => _neutered = v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label: '项圈颜色',
                subtitle: '切到它时，界面就换成这个颜色',
                child: _CollarPicker(
                  value: _collar ?? _suggestedCollar(),
                  onChanged: (c) => setState(() => _collar = c),
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label: '生日与到家',
                subtitle: '都会作为纪念日提醒，可随时清除',
                child: Column(
                  children: [
                    FormDateField(
                      label: '生日',
                      value: _birthday,
                      helperText: '用于年龄与生日提醒',
                      firstDate: DateTime(DateTime.now().year - 30),
                      lastDate: DateTime.now(),
                      onChanged: (d) => setState(() => _birthday = d),
                      onClear: () => setState(() => _birthday = null),
                    ),
                    const SizedBox(height: 12),
                    FormDateField(
                      label: '到家日期',
                      value: _adoptionDate,
                      helperText: '用于「到家纪念日」提醒',
                      firstDate: DateTime(DateTime.now().year - 30),
                      lastDate: DateTime.now(),
                      onChanged: (d) => setState(() => _adoptionDate = d),
                      onClear: () => setState(() => _adoptionDate = null),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (!_isEdit) ...[
                FormSection(
                  label: '当前体重',
                  subtitle: '可选，保存时自动生成一条体重记录',
                  child: UnitInput(
                    controller: _weightController,
                    label: '体重',
                    hint: '如 5.2',
                    unit: 'kg',
                    textInputAction: TextInputAction.next,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              FormSection(
                label: '目标体重',
                subtitle: '可选，体重曲线会显示这条参考线',
                child: UnitInput(
                  controller: _targetWeightController,
                  label: '目标',
                  hint: '如 5.0',
                  unit: 'kg',
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label: '备注',
                subtitle: '可选：性格、习惯、注意事项',
                child: TextFormField(
                  controller: _notesController,
                  maxLength: 2000,
                  maxLines: 3,
                  textInputAction: TextInputAction.newline,
                  decoration: const InputDecoration(
                    hintText: '如 怕打雷、爱拆家、不能吃鸡肉',
                  ),
                  style: AppTheme.body(p.textPrimary),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollarPicker extends StatelessWidget {
  const _CollarPicker({required this.value, required this.onChanged});

  final CollarColor value;
  final ValueChanged<CollarColor> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final c in CollarColor.values)
          Semantics(
            button: true,
            selected: c == value,
            label: c.label,
            onTap: () => onChanged(c),
            excludeSemantics: true,
            child: InkResponse(
              radius: 26,
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged(c);
              },
              child: Container(
                width: 48,
                height: 48,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 2.5,
                    color: c == value ? p.textPrimary : Colors.transparent,
                  ),
                ),
                child: DecoratedBox(
                  decoration:
                      BoxDecoration(shape: BoxShape.circle, color: c.fill),
                  child: c == value
                      ? const Icon(
                          PhosphorIconsBold.check,
                          size: 20,
                          color: AppTheme.onFill,
                        )
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _BreedField extends StatelessWidget {
  const _BreedField({required this.controller, required this.species});

  final TextEditingController controller;
  final PetSpecies species;

  Future<void> _openPicker(BuildContext context) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _BreedPickerSheet(species: species),
    );
    if (picked != null && picked.isNotEmpty) {
      controller.text = picked;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final breeds = breedsFor(species);
    return TextFormField(
      controller: controller,
      readOnly: true,
      onTap: () => _openPicker(context),
      decoration: InputDecoration(
        labelText: '品种',
        hintText: '${breeds.length}+ 常见品种，点此选择或搜索',
        suffixIcon: IconButton(
          icon: const Icon(PhosphorIconsDuotone.magnifyingGlass, size: 18),
          onPressed: () => _openPicker(context),
        ),
      ),
      style: AppTheme.body(p.textPrimary),
    );
  }
}

class _BreedPickerSheet extends StatefulWidget {
  const _BreedPickerSheet({required this.species});

  final PetSpecies species;

  @override
  State<_BreedPickerSheet> createState() => _BreedPickerSheetState();
}

class _BreedPickerSheetState extends State<_BreedPickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final all = breedsFor(widget.species);
    final query = _query.trim();
    final filtered = query.isEmpty
        ? all
        : all
            .where((b) => b.name.split('/').any((seg) => seg.contains(query)))
            .toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.92,
      builder: (context, scrollController) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          children: [
            Text('选择品种', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: '搜索品种，如「可卡」「灵」',
                prefixIcon: const Icon(
                  PhosphorIconsDuotone.magnifyingGlass,
                  size: 18,
                ),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(PhosphorIconsDuotone.x, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
              style: AppTheme.body(p.textPrimary),
            ),
            const SizedBox(height: 10),
            if (query.isNotEmpty && filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Column(
                  children: [
                    Icon(
                      PhosphorIconsDuotone.magnifyingGlass,
                      size: 40,
                      color: p.textTertiary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '库中没有找到「$query」',
                      style: AppTheme.subhead(p.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.tonal(
                      onPressed: () => Navigator.pop(context, query),
                      child: Text('使用自定义品种「$query」'),
                    ),
                  ],
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  controller: scrollController,
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    color: p.divider,
                  ),
                  itemBuilder: (context, index) {
                    final b = filtered[index];
                    return ListTile(
                      dense: true,
                      title: Text(b.name, style: AppTheme.subhead(p.textPrimary)),
                      trailing: Text(
                        b.rangeLabel,
                        style: AppTheme.caption(p.textSecondary),
                      ),
                      onTap: () => Navigator.pop(context, b.name),
                    );
                  },
                ),
              ),
            if (query.isNotEmpty && filtered.isNotEmpty) ...[
              Divider(height: 1, color: p.divider),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: () => Navigator.pop(context, query),
                  icon: const Icon(PhosphorIconsDuotone.pencilSimple, size: 18),
                  label: Text('不在库中？使用「$query」'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
