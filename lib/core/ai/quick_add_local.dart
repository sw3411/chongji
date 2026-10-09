import '../../domain/models/enums.dart';
import 'ai_service.dart';

/// 一句话快速记录的本地规则解析（无 AI 时的兜底）。
///
/// 覆盖高频句式：日期相对词、宠物名、健康/时刻/消费类型关键词、
/// 金额（N元/N块）、体重（Nkg/N公斤）。解析不出类型返回 null。
class QuickAddLocalParser {
  QuickAddLocalParser._();

  static QuickAddDraft? parse(
    String input,
    List<String> petNames, {
    DateTime? now,
  }) {
    final n = now ?? DateTime.now();
    final text = input.trim();
    if (text.isEmpty) return null;
    final today = DateTime(n.year, n.month, n.day);

    // ---- 日期 ----
    var date = today;
    final daysAgo = RegExp(r'(\d+)\s*天前').firstMatch(text);
    if (text.contains('昨天')) {
      date = today.subtract(const Duration(days: 1));
    } else if (text.contains('前天')) {
      date = today.subtract(const Duration(days: 2));
    } else if (daysAgo != null) {
      date = today.subtract(Duration(days: int.parse(daysAgo.group(1)!)));
    }

    // ---- 宠物名 ----
    String petName = petNames.firstOrNull ?? '';
    for (final name in petNames) {
      if (name.isNotEmpty && text.contains(name)) {
        petName = name;
        break;
      }
    }

    // ---- 数值抽取 ----
    double? amountYuan;
    // 两种形态：带单位（200元/200块）或动词引导（花了200）。
    final amt = RegExp(
            r'(?:花了?|花费|消费|支付)\s*(\d+(?:\.\d+)?)|(\d+(?:\.\d+)?)\s*(?:块|元|块钱|rmb|¥)')
        .firstMatch(text.toLowerCase());
    if (amt != null) {
      amountYuan = double.tryParse(amt.group(1) ?? amt.group(2) ?? '');
    }

    double? weightKg;
    final wt = RegExp(r'(\d+(?:\.\d+)?)\s*(kg|公斤|千克|斤)')
        .firstMatch(text.toLowerCase());
    // 「斤」按 0.5kg 折算。
    if (wt != null) {
      final v = double.tryParse(wt.group(1)!);
      if (v != null) {
        weightKg = wt.group(2) == '斤' ? v / 2 : v;
      }
    }

    // ---- 类型判定（关键词优先级从高到低） ----
    HealthRecordType healthType = HealthRecordType.other;
    var isHealth = false;
    MomentType momentType = MomentType.custom;
    var isMoment = false;
    ExpenseCategory expenseCategory = ExpenseCategory.other;
    var isExpense = false;
    String title = '';

    if (text.contains('疫苗') || text.contains('接种') || text.contains('打针')) {
      isHealth = true;
      healthType = HealthRecordType.vaccine;
      title = '疫苗';
    } else if (text.contains('驱虫')) {
      isHealth = true;
      healthType = text.contains('体内') || text.contains('内驱')
          ? HealthRecordType.dewormIn
          : HealthRecordType.dewormOut;
      title = healthType == HealthRecordType.dewormIn ? '体内驱虫' : '体外驱虫';
    } else if (text.contains('看病') ||
        text.contains('就诊') ||
        text.contains('医院')) {
      isHealth = true;
      healthType = HealthRecordType.vetVisit;
      title = '就诊';
    } else if (weightKg != null ||
        text.contains('体重') ||
        text.contains('称重')) {
      isHealth = true;
      healthType = HealthRecordType.weight;
      title = '体重';
    } else if (text.contains('洗澡') ||
        text.contains('美容') ||
        text.contains('剪毛')) {
      isMoment = true;
      momentType = MomentType.grooming;
      title = '美容';
    } else if (text.contains('游玩') ||
        text.contains('散步') ||
        text.contains('公园') ||
        text.contains('出去玩')) {
      isMoment = true;
      momentType = MomentType.outing;
      title = '游玩';
    } else if (text.contains('生日')) {
      isMoment = true;
      momentType = MomentType.birthday;
      title = '生日';
    } else if (amountYuan != null) {
      isExpense = true;
      expenseCategory = _guessExpenseCategory(text);
      title = '消费';
    } else {
      return null;
    }

    // 有关键健康/时刻类型且带金额 → 消费也一并带上（保存侧按 kind 主类型入库，
    // 金额进备注提示用户拆记，避免双写复杂化）。
    final notes = amountYuan != null && !isExpense ? '花费约 ${_fmt(amountYuan)} 元' : '';

    return QuickAddDraft(
      kind: isHealth
          ? QuickAddKind.health
          : isExpense
              ? QuickAddKind.expense
              : isMoment
                  ? QuickAddKind.moment
                  : QuickAddKind.moment,
      petName: petName,
      date: date,
      title: title,
      healthType: healthType,
      value: healthType == HealthRecordType.weight ? weightKg : null,
      textValue: healthType == HealthRecordType.vetVisit &&
              RegExp(r'([^，。,.]+?(?:医院|宠物医院))').hasMatch(text)
          ? RegExp(r'([^，。,.]+?(?:医院|宠物医院))').firstMatch(text)!.group(1)!
          : '',
      cycleDays:
          healthType == HealthRecordType.vaccine ? 365 : null,
      expenseCategory: expenseCategory,
      amountYuan: isExpense ? amountYuan : null,
      momentType: momentType,
      notes: notes,
    );
  }

  static ExpenseCategory _guessExpenseCategory(String text) {
    if (text.contains('粮') || text.contains('狗粮') || text.contains('猫粮')) {
      return ExpenseCategory.food;
    }
    if (text.contains('零食') || text.contains('罐头') || text.contains('冻干')) {
      return ExpenseCategory.treats;
    }
    if (text.contains('玩具')) return ExpenseCategory.toys;
    if (text.contains('美容') || text.contains('洗澡')) {
      return ExpenseCategory.grooming;
    }
    if (text.contains('医院') || text.contains('看病') || text.contains('药')) {
      return ExpenseCategory.medical;
    }
    if (text.contains('保险')) return ExpenseCategory.insurance;
    if (text.contains('用品') || text.contains('窝') || text.contains('牵引')) {
      return ExpenseCategory.supplies;
    }
    return ExpenseCategory.other;
  }

  static String _fmt(double v) =>
      v == v.toInt() ? v.toInt().toString() : v.toStringAsFixed(1);
}
