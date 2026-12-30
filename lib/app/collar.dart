import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/settings_repository.dart';
import '../domain/models/pet.dart';
import 'providers.dart';

/// 项圈色：每只宠物一种，切换宠物时整个界面跟着换色。
///
/// [fill] 用于色带、按钮等大色块，上面压深棕字（≥ 4.5:1）；
/// [base] 是同色的深一档，用于浅色页面上的文字和线条；
/// [onDark] 用于深色页面上的文字与线条。
enum CollarColor {
  tangerine('蜜橘', Color(0xFFFF9A4D), Color(0xFFB5440A), Color(0xFFFFA366)),
  berry('莓粉', Color(0xFFFF9FB2), Color(0xFFB92F58), Color(0xFFFFA3BA)),
  leaf('草绿', Color(0xFFA9CC6B), Color(0xFF4B7420), Color(0xFFA9CF73)),
  caramel('焦糖', Color(0xFFDDAA74), Color(0xFF8A5018), Color(0xFFE5B27A)),
  plum('葡萄', Color(0xFFCBA6E8), Color(0xFF7B4397), Color(0xFFD2A8EA)),
  lake('湖蓝', Color(0xFF7CC8D6), Color(0xFF1F6F80), Color(0xFF7CC7D4));

  const CollarColor(this.label, this.fill, this.base, this.onDark);

  final String label;
  final Color fill;
  final Color base;
  final Color onDark;

  static CollarColor? fromName(Object? name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }
}

/// 用户选过的项圈色（petId → 颜色），只存在本机。
final collarChoicesProvider =
    StateNotifierProvider<CollarChoicesNotifier, Map<String, CollarColor>>(
      (ref) => CollarChoicesNotifier(ref.read(settingsRepoProvider)),
    );

class CollarChoicesNotifier extends StateNotifier<Map<String, CollarColor>> {
  CollarChoicesNotifier(this._repo) : super(const {}) {
    _ready = _load();
  }

  static const _key = 'collarColors';
  final SettingsRepository _repo;
  late final Future<void> _ready;

  Future<void> _load() async {
    final json = await _repo.getJson(_key);
    if (json == null || !mounted) return;
    state = {
      for (final e in json.entries)
        if (CollarColor.fromName(e.value) case final c?) e.key: c,
    };
  }

  Future<void> choose(String petId, CollarColor color) async {
    // 等首次读取完成，避免刚启动时用空表覆盖已有选择。
    await _ready;
    if (!mounted) return;
    state = {...state, petId: color};
    await _repo.setJson(_key, {
      for (final e in state.entries) e.key: e.value.name,
    });
  }
}

/// 没选过时按加入顺序分配，前几只宠物天然不撞色。
CollarColor collarFor(
  Pet? pet,
  List<Pet> pets,
  Map<String, CollarColor> choices,
) {
  if (pet == null) return CollarColor.tangerine;
  final chosen = choices[pet.id];
  if (chosen != null) return chosen;
  final ordered = [...pets]
    ..sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  final i = ordered.indexWhere((x) => x.id == pet.id);
  return CollarColor.values[(i < 0 ? 0 : i) % CollarColor.values.length];
}

/// 某只宠物的项圈色。
final petCollarProvider = Provider.family<CollarColor, String>((ref, petId) {
  final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
  final pet = pets.where((x) => x.id == petId).firstOrNull;
  return collarFor(pet, pets, ref.watch(collarChoicesProvider));
});

/// 当前宠物的项圈色（驱动全局主题）。
final currentCollarProvider = Provider<CollarColor>((ref) {
  final pet = ref.watch(currentPetProvider);
  if (pet == null) return CollarColor.tangerine;
  return ref.watch(petCollarProvider(pet.id));
});
