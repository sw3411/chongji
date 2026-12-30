/// 某宠物一天的照护打卡：喂了哪几餐、喝了多少水。
class DailyCareDay {
  const DailyCareDay({
    this.checkedMeals = const <int>{},
    this.waterMl = 0,
    this.mealNotes = const <int, String>{},
    this.leftovers = const <int>{},
    this.updatedBy = '',
    this.updatedAt,
  });

  final Set<int> checkedMeals;
  final int waterMl;

  /// 每餐打卡留痕（如 `{0: '小王 08:15'}` 或 `{0: '08:15'}`）。
  final Map<int, String> mealNotes;

  /// 喂了但没吃完的餐（判断食量变化用）。
  final Set<int> leftovers;

  /// 最近一次更新该日照护记录的家庭成员昵称。
  final String updatedBy;

  /// 最后修改时间（供家庭同步 LWW 合并与变更水位线判定）。
  final DateTime? updatedAt;

  String? mealNoteOf(int mealIndex) => mealNotes[mealIndex];

  DailyCareDay copyWith({
    Set<int>? checkedMeals,
    int? waterMl,
    Map<int, String>? mealNotes,
    Set<int>? leftovers,
    String? updatedBy,
    DateTime? updatedAt,
  }) =>
      DailyCareDay(
        checkedMeals: checkedMeals ?? this.checkedMeals,
        waterMl: waterMl ?? this.waterMl,
        mealNotes: mealNotes ?? this.mealNotes,
        leftovers: leftovers ?? this.leftovers,
        updatedBy: updatedBy ?? this.updatedBy,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'meals': checkedMeals.toList()..sort(),
        'waterMl': waterMl,
        if (mealNotes.isNotEmpty)
          'mealNotes': {
            for (final e in mealNotes.entries) '${e.key}': e.value,
          },
        if (leftovers.isNotEmpty) 'leftovers': leftovers.toList()..sort(),
        if (updatedBy.isNotEmpty) 'updatedBy': updatedBy,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory DailyCareDay.fromJson(Map<String, dynamic> json) {
    final rawNotes = json['mealNotes'];
    final parsedNotes = <int, String>{};
    if (rawNotes is Map) {
      for (final e in rawNotes.entries) {
        final k = int.tryParse('${e.key}');
        final v = '${e.value}'.trim();
        if (k != null && v.isNotEmpty) parsedNotes[k] = v;
      }
    }
    return DailyCareDay(
      checkedMeals: {
        for (final v in (json['meals'] as List<dynamic>? ?? const []))
          if (v is num) v.toInt(),
      },
      waterMl: (json['waterMl'] as num?)?.toInt() ?? 0,
      mealNotes: parsedNotes,
      leftovers: {
        for (final v in (json['leftovers'] as List<dynamic>? ?? const []))
          if (v is num) v.toInt(),
      },
      updatedBy: (json['updatedBy'] as String?)?.trim() ?? '',
      updatedAt: json['updatedAt'] is String
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }
}
