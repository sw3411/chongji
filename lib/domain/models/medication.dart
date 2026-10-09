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

  String get slotTimesLabel {
    const hours = {1: [8], 2: [8, 20], 3: [8, 14, 20]};
    final list = hours[timesPerDay] ?? const [8];
    return list.map((h) => '${h.toString().padLeft(2, '0')}:00').join(' / ');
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
}
