import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/diet_profile.dart';
import '../../domain/models/enums.dart';
import '../../shared/widgets/common.dart';

/// 饮食偏好：主食类型 / 品牌 / 每日餐数 / 爱吃 / 不爱吃 / 过敏源。
class DietPreferencesPage extends ConsumerStatefulWidget {
  const DietPreferencesPage({super.key});

  @override
  ConsumerState<DietPreferencesPage> createState() =>
      _DietPreferencesPageState();
}

class _DietPreferencesPageState extends ConsumerState<DietPreferencesPage> {
  FoodType _foodType = FoodType.mixed;
  final _brandController = TextEditingController();
  final _likesController = TextEditingController();
  final _dislikesController = TextEditingController();
  final _allergensController = TextEditingController();
  final _notesController = TextEditingController();
  int _mealsPerDay = 2;
  bool _loading = true;
  bool _saving = false;
  String _snapText = '';
  String _snapState = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _textSnap() => FormExitGuard.snapshot([
        _brandController,
        _likesController,
        _dislikesController,
        _allergensController,
        _notesController,
      ]);

  String _stateSnap() => '${_foodType.name}|$_mealsPerDay';

  Future<void> _load() async {
    final pet = ref.read(currentPetProvider);
    if (pet != null) {
      final profile = await ref.read(dietRepoProvider).getProfile(pet.id);
      if (profile != null && mounted) {
        _foodType = profile.foodType;
        _brandController.text = profile.brand ?? '';
        _likesController.text = profile.likes.join('、');
        _dislikesController.text = profile.dislikes.join('、');
        _allergensController.text = profile.allergens.join('、');
        _notesController.text = profile.notes ?? '';
        _mealsPerDay = profile.mealsPerDay;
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
    _brandController.dispose();
    _likesController.dispose();
    _dislikesController.dispose();
    _allergensController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  static List<String> _split(String text) => text
      .split(RegExp(r'[、,，\n]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  Future<void> _save() async {
    if (_saving) return;
    final pet = ref.read(currentPetProvider);
    if (pet == null) {
      showAutoToast(context, '请先添加宠物');
      return;
    }
    if (!await ensureWritable(ref, context, pet.id)) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(dietRepoProvider).saveProfile(
            DietProfile(
              petId: pet.id,
              foodType: _foodType,
              brand: _brandController.text.trim().isEmpty
                  ? null
                  : _brandController.text.trim(),
              likes: _split(_likesController.text),
              dislikes: _split(_dislikesController.text),
              allergens: _split(_allergensController.text),
              mealsPerDay: _mealsPerDay,
              notes: _notesController.text.trim().isEmpty
                  ? null
                  : _notesController.text.trim(),
              updatedAt: DateTime.now(),
            ),
          );
      autoPushIfNeeded(ref, pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, '偏好已保存，AI 计划会更懂它');
        context.pop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (_loading) return Scaffold(body: loadingView);
    final pet = ref.watch(currentPetProvider);

    return FormExitGuard(
      dirty: () => _textSnap() != _snapText || _stateSnap() != _snapState,
      child: PageScaffold(
        title: '饮食偏好',
        subtitle: pet?.name,
        showBack: true,
        bottomNavigationBar: FormSaveBar(
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          children: [
            FormSection(
              label: '主食习惯',
              subtitle: '品牌与餐数会影响 AI 的热量估算',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      (FoodType.kibble, '干粮/狗粮猫粮', p.info),
                      (FoodType.fresh, '鲜食/自制', p.success),
                      (FoodType.mixed, '混搭', p.warning),
                    ]
                        .map(
                          (e) => SelectChip(
                            e.$2,
                            selected: _foodType == e.$1,
                            color: e.$3,
                            onSelected: (_) => setState(() => _foodType = e.$1),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _brandController,
                    maxLength: 80,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '常用品牌（可选）',
                      hintText: '如 渴望 / 网易严选',
                      counterText: '',
                    ),
                    style: AppTheme.body(p.textPrimary),
                  ),
                  const SizedBox(height: 16),
                  Text('每天几餐', style: AppTheme.fieldLabel(p.textSecondary)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [1, 2, 3, 4]
                        .map(
                          (n) => SelectChip(
                            '$n餐',
                            selected: _mealsPerDay == n,
                            onSelected: (_) =>
                                setState(() => _mealsPerDay = n),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FormSection(
              label: '口味与过敏',
              subtitle: '多个用顿号或逗号分隔，AI 会严格避开过敏源',
              child: Column(
                children: [
                  TextFormField(
                    controller: _likesController,
                    maxLines: 2,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      labelText: '爱吃的',
                      hintText: '如 鸡肉、冻干、胡萝卜',
                    ),
                    style: AppTheme.body(p.textPrimary),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _dislikesController,
                    maxLines: 2,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      labelText: '不爱吃的',
                      hintText: '如 羊肉、青椒',
                    ),
                    style: AppTheme.body(p.textPrimary),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _allergensController,
                    maxLines: 2,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      labelText: '过敏源',
                      hintText: '如 牛肉、鸡蛋',
                      helperText: 'AI 生成食谱会严格避开以上食材',
                      prefixIcon: Icon(
                        PhosphorIconsDuotone.warningCircle,
                        size: 18,
                        color: p.danger,
                      ),
                    ),
                    style: AppTheme.body(p.textPrimary),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _notesController,
                    maxLength: 1000,
                    maxLines: 3,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      labelText: '其他说明（可选）',
                      hintText: '如 换粮要 7 天过渡、胃口小',
                    ),
                    style: AppTheme.body(p.textPrimary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
