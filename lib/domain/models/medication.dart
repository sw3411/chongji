import '../../data/db/app_database.dart'
    show MedicationPlanRow, MedicationLogRow;

/// 用药计划：药名 × 每日次数 × 起止日期（生病/慢病期）。
class MedicationPlan {
  MedicationPlan({
    required this.id,
    required this.petId,
    required this.name,
    this.dose = '',
    this.timesPerDay = 2,
    required this.startAt,
    required this.endAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String petId;
  final String name;
  final String dose;
  final int timesPerDay;
  final DateTime startAt;
  final DateTime endAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool covers(DateTime day) =>
      !startAt.isAfter(day) && !endAt.isBefore(DateTime(day.year, day.month, day.day));

  bool get isOngoing => covers(DateTime.now());

  /// 每天几点服药（通知与文案共用）。
  List<int> get slotHours =>
      const {
        1: [8],
        2: [8, 20],
        3: [8, 14, 20],
      }[timesPerDay] ??
      const [8];

  String get slotTimesLabel {
    return slotHours.map((h) => '${h.toString().padLeft(2, '0')}:00').join(' / ');
  }

  static MedicationPlan fromRow(MedicationPlanRow r) => MedicationPlan(
        id: r.id,
        petId: r.petId,
        name: r.name,
        dose: r.dose,
        timesPerDay: r.timesPerDay,
        startAt: r.startAt,
        endAt: r.endAt,
        createdAt: r.createdAt,
        updatedAt: r.updatedAt,
      );

  /// 备份/恢复序列化（键一律 camelCase，时间 ISO8601）。
  Map<String, dynamic> toJson() => {
        'id': id,
        'petId': petId,
        'name': name,
        'dose': dose,
        'timesPerDay': timesPerDay,
        'startAt': startAt.toIso8601String(),
        'endAt': endAt.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory MedicationPlan.fromJson(Map<String, dynamic> json) => MedicationPlan(
        id: json['id'] as String,
        petId: json['petId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        dose: json['dose'] as String? ?? '',
        timesPerDay: (json['timesPerDay'] as num?)?.toInt() ?? 2,
        startAt: DateTime.tryParse('${json['startAt']}') ?? DateTime.now(),
        endAt: DateTime.tryParse('${json['endAt']}') ?? DateTime.now(),
        createdAt: DateTime.tryParse('${json['createdAt']}') ?? DateTime.now(),
        updatedAt: DateTime.tryParse('${json['updatedAt']}') ?? DateTime.now(),
      );
}

/// 某计划某天的第几服打卡。
class MedicationLog {
  MedicationLog({
    required this.id,
    required this.planId,
    required this.date,
    required this.slot,
    required this.takenAt,
  });

  final String id;
  final String planId;

  /// 当天（归一到 00:00）。
  final DateTime date;
  final int slot;
  final DateTime takenAt;

  static MedicationLog fromRow(MedicationLogRow r) => MedicationLog(
        id: r.id,
        planId: r.planId,
        date: r.date,
        slot: r.slot,
        takenAt: r.takenAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'planId': planId,
        'date': date.toIso8601String(),
        'slot': slot,
        'takenAt': takenAt.toIso8601String(),
      };

  factory MedicationLog.fromJson(Map<String, dynamic> json) => MedicationLog(
        id: json['id'] as String,
        planId: json['planId'] as String? ?? '',
        date: DateTime.tryParse('${json['date']}') ?? DateTime.now(),
        slot: (json['slot'] as num?)?.toInt() ?? 0,
        takenAt: DateTime.tryParse('${json['takenAt']}') ?? DateTime.now(),
      );
}
