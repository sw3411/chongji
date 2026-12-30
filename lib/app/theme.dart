import 'package:flutter/material.dart';

/// 主题：「暖阳肉垫 · 琥珀陶釉」（Warm Apricot Terracotta × Sunlit Oat Linen）。
///
/// 设计语言：暖燕麦纸感画布（canvas）托起纯白瓷片（surface），靠暖系色差与
/// 0.8~1px 暖发丝线构建呼吸感层级；强调色采用富有生命力的陶土珊瑚橙，
/// 配合森屿鼠尾草绿与蜂蜜琥珀金表达状态与纪念日仪式感。
///
/// 语义色门面：页面统一经 `context.palette.xxx` 取色，
/// 杜绝散写三元判断与硬编码 hex——主题调整只动这一个文件。
class ChongjiPalette {
  const ChongjiPalette({
    required this.canvas,
    required this.surface,
    required this.surfaceAlt,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentText,
    required this.accentSoft,
    required this.buttonBg,
    required this.divider,
    required this.gold,
    required this.goldText,
    required this.goldSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.info,
    required this.infoSoft,
    required this.glassSurface,
    required this.glassBorder,
    required this.catTerracotta,
    required this.catSage,
    required this.catMauve,
    required this.catSteel,
    required this.catRose,
    required this.catOchre,
    required this.catOlive,
    required this.catSlate,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceAlt;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  /// 装饰性强调（图标/大数字点缀/选中态）。
  final Color accent;

  /// 文字级强调（链接/胶囊字/正文重点），保证 WCAG AA 4.5:1+。
  final Color accentText;

  /// 强调色淡染底（胶囊/选中芯片背景）。
  final Color accentSoft;

  /// 实底按钮与 FAB 底色（配白字过对比）。
  final Color buttonBg;
  final Color divider;

  /// 仪式金（生日/到家纪念日/年报/用药）。
  final Color gold;
  final Color goldText;
  final Color goldSoft;

  /// 语义状态色（深浅色分别校准对比度）。
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color info;
  final Color infoSoft;

  /// 液态玻璃材质表面与高光描边。
  final Color glassSurface;
  final Color glassBorder;

  /// 双轨校准分类色板（浅色温润低饱和釉色，深色提亮 +14% L* 保证芯片/图表对比度）。
  final Color catTerracotta;
  final Color catSage;
  final Color catMauve;
  final Color catSteel;
  final Color catRose;
  final Color catOchre;
  final Color catOlive;
  final Color catSlate;

  static const light = ChongjiPalette(
    canvas: AppTheme.lightBg,
    surface: AppTheme.lightSurface,
    surfaceAlt: AppTheme.lightSurfaceAlt,
    textPrimary: AppTheme.ink,
    textSecondary: AppTheme.inkSecondary,
    textTertiary: AppTheme.inkTertiary,
    accent: AppTheme.terracotta,
    accentText: AppTheme.lAccentText,
    accentSoft: Color(0x1FD96B43),
    buttonBg: AppTheme.brandTerracotta,
    divider: AppTheme.lightDivider,
    gold: AppTheme.gold,
    goldText: AppTheme.goldText,
    goldSoft: Color(0x1FD49B3E),
    success: AppTheme.okGreen,
    successSoft: Color(0x1A2F8A64),
    warning: AppTheme.warnAmber,
    warningSoft: Color(0x1FD88E26),
    danger: AppTheme.warnRed,
    dangerSoft: Color(0x1AC9443E),
    info: AppTheme.infoBlue,
    infoSoft: Color(0x1A4B7B99),
    glassSurface: Color(0xD6FFFFFF),
    glassBorder: Color(0x1F8C6D53),
    catTerracotta: Color(0xFFC85A32),
    catSage: Color(0xFF3B8765),
    catMauve: Color(0xFF7E64AB),
    catSteel: Color(0xFF437CA3),
    catRose: Color(0xFFC45454),
    catOchre: Color(0xFFB87824),
    catOlive: Color(0xFF628A3F),
    catSlate: Color(0xFF6E665E),
  );

  static const dark = ChongjiPalette(
    canvas: AppTheme.darkBg,
    surface: AppTheme.darkSurface,
    surfaceAlt: AppTheme.darkSurfaceAlt,
    textPrimary: AppTheme.dInk,
    textSecondary: AppTheme.dInkSecondary,
    textTertiary: AppTheme.dInkTertiary,
    accent: AppTheme.terracottaDark,
    accentText: AppTheme.dAccentText,
    accentSoft: Color(0x33EE8B64),
    buttonBg: AppTheme.terracottaButtonDark,
    divider: AppTheme.darkDivider,
    gold: Color(0xFFE5B35A),
    goldText: Color(0xFFEAC070),
    goldSoft: Color(0x2EE5B35A),
    success: Color(0xFF62C799),
    successSoft: Color(0x2662C799),
    warning: Color(0xFFF0B357),
    warningSoft: Color(0x26F0B357),
    danger: Color(0xFFF07872),
    dangerSoft: Color(0x26F07872),
    info: Color(0xFF7EB5D6),
    infoSoft: Color(0x267EB5D6),
    glassSurface: Color(0xD61F1B18),
    glassBorder: Color(0x1FF6ECE1),
    catTerracotta: Color(0xFFF39B77),
    catSage: Color(0xFF74CFA4),
    catMauve: Color(0xFFB8A1E3),
    catSteel: Color(0xFF82BAE0),
    catRose: Color(0xFFF08A8A),
    catOchre: Color(0xFFEBB463),
    catOlive: Color(0xFFA0C97A),
    catSlate: Color(0xFFB8AEA3),
  );
}

extension AppPalette on BuildContext {
  ChongjiPalette get palette =>
      Theme.of(this).brightness == Brightness.dark
          ? ChongjiPalette.dark
          : ChongjiPalette.light;
}

/// 动效 token：全局共用一根曲线两个时长（克制原则）。
class Motion {
  Motion._();
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 250);
  static const Curve curve = Curves.easeOutCubic;
}

class AppTheme {
  AppTheme._();

  // ---------- 暖阳肉垫 · 琥珀陶釉色板 ----------

  /// 品牌主色四档（语义命名为 terracotta，同时保留 green/brandGreen 兼容别名）：
  static const Color terracotta = Color(0xFFD96B43);
  static const Color brandTerracotta = Color(0xFFBD532E);
  static const Color terracottaLight = Color(0xFFE88A65);
  static const Color terracottaDark = Color(0xFFEE8B64);
  static const Color terracottaButtonDark = Color(0xFFB9502B);

  // 兼容旧符号引用。
  static const Color green = terracotta;
  static const Color brandGreen = brandTerracotta;

  /// 仪式金（生日/到家纪念日/周年里程碑/用药）。
  static const Color gold = Color(0xFFD49B3E);

  /// 浅色文字级金（白底/燕麦底 5.32:1）。深色请统一用 `context.palette.goldText`。
  static const Color goldText = Color(0xFF8E6319);

  static const Color greenLight = terracottaLight;
  static const Color greenDark = terracottaDark;
  static const Color greenButtonDark = terracottaButtonDark;

  /// AI 对话用户气泡色（深/浅）。
  static const Color bubbleDark = Color(0xFF3A251D);
  static const Color bubbleLight = Color(0xFFFAEAE2);
  static const Color greenBubble = bubbleDark;
  static const Color bubbleOut = bubbleLight;

  /// 低饱和分类色板（静态浅色兜底；页面优先经 `context.palette.cat*` 获取深浅自适应值）。
  static const Color sage = Color(0xFF5FA382);
  static const Color ochre = Color(0xFFDA9B43);
  static const Color mauve = Color(0xFF9B83C4);
  static const Color steel = Color(0xFF5A93BC);
  static const Color rose = Color(0xFFD66B6B);
  static const Color olive = Color(0xFF82A65D);
  static const Color taupe = Color(0xFF8D867E);

  // 兼容旧命名。
  static const Color mint = sage;
  static const Color honey = ochre;
  static const Color sakura = rose;

  /// 中央钮 / 品牌元素渐变（暖杏 → 深陶）。
  static const List<Color> primaryGradient = [
    Color(0xFFE9855E),
    Color(0xFFBD532E),
  ];

  /// 场景卡渐变（首页/健康页兜底大卡）。
  static const List<Color> sceneGradientLight = [
    Color(0xFFE6835C),
    Color(0xFFB54B27),
  ];
  static const List<Color> sceneGradientDark = [
    Color(0xFF3E261C),
    Color(0xFF241712),
  ];

  /// 页面顶部环境光渐变（柔润过渡进燕麦画布）。
  static const List<Color> headerGradientLight = [
    Color(0xFFFFFBF6),
    Color(0xFFFAF7F2),
  ];
  static const List<Color> headerGradientDark = [
    Color(0xFF201B18),
    Color(0xFF141210),
  ];

  /// 毛玻璃表面（悬浮底导与玻璃控件）。
  static Color glassSurface(bool dark) =>
      dark ? ChongjiPalette.dark.glassSurface : ChongjiPalette.light.glassSurface;
  static Color glassBorder(bool dark) =>
      dark ? ChongjiPalette.dark.glassBorder : ChongjiPalette.light.glassBorder;

  /// 文字：暖浓缩墨色三级（对比度全部过 WCAG AA）。
  static const Color ink = Color(0xFF231E1A);
  static const Color inkSecondary = Color(0xFF645A52);
  static const Color inkTertiary = Color(0xFF7A7067);

  /// 浅色：暖燕麦纸感画布 (#FAF7F2) + 纯白瓷片 (#FFFFFF) + 浅沙副槽 (#F2ECE3)。
  static const Color lightBg = Color(0xFFFAF7F2);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceAlt = Color(0xFFF2ECE3);
  static const Color lightDivider = Color(0xFFE9E1D6);

  /// 深色：深焙暖炭三档（UI 退后、照片与暖色数据自然发光）。
  static const Color darkBg = Color(0xFF141210);
  static const Color darkSurface = Color(0xFF1E1B18);
  static const Color darkSurfaceAlt = Color(0xFF282420);
  static const Color darkDivider = Color(0xFF342F2A);
  static const Color dInk = Color(0xFFF6F1EA);
  static const Color dInkSecondary = Color(0xFFB8AEA3);
  static const Color dInkTertiary = Color(0xFF9A9085);

  /// 文字级强调（深/浅）。
  static const Color dAccentText = Color(0xFFF39B77);
  static const Color lAccentText = Color(0xFFB54B27);

  /// 浅色状态基色（深色页面请优先通过 `context.palette.success/warning/danger/info` 取色）。
  static const Color warnRed = Color(0xFFC9443E);
  static const Color warnAmber = Color(0xFFB87314);
  static const Color okGreen = Color(0xFF2F8A64);
  static const Color infoBlue = Color(0xFF4B7B99);

  /// 卡片圆角：全局统一三档圆角体系。
  static const double cardRadius = 20;
  static const double chipRadius = 12;
  static const double fieldRadius = 14;

  /// 单行表单控件最小高度。
  static const double fieldHeight = 50;

  /// 表单控件片底：浅色用暖燕麦槽 (#FAF7F2)，在纯白卡片上微凹分层；
  /// 深色比卡片亮一档 (#282420 vs #1E1B18)。
  static Color fieldFill(bool dark) => dark ? darkSurfaceAlt : lightBg;

  /// 表单控件发丝线：温和不抢戏。
  static Color hairline(bool dark) =>
      dark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE4DBD0);

  /// 聚焦 / 选中的描边色。
  static Color focusLine(bool dark) => dark ? greenDark : lAccentText;

  /// 极轻投影：仅悬浮元素（FAB/底导/保存栏）使用。
  static List<BoxShadow> softShadow([Color base = const Color(0x12382418)]) => [
        BoxShadow(color: base, blurRadius: 18, offset: const Offset(0, 6)),
      ];

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: lAccentText,
      primary: lAccentText,
      onPrimary: Colors.white,
      secondary: greenLight,
      onSecondary: Colors.white,
      tertiary: sage,
      brightness: Brightness.light,
      surface: lightSurface,
      onSurface: ink,
      surfaceContainerHighest: lightSurfaceAlt,
      onSurfaceVariant: inkSecondary,
      primaryFixedDim: lAccentText,
      outlineVariant: lightDivider,
      error: warnRed,
    );
    return _common(ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: lightBg,
    ));
  }

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: greenDark,
      primary: greenButtonDark,
      onPrimary: Colors.white,
      secondary: greenLight,
      onSecondary: Colors.white,
      tertiary: sage,
      brightness: Brightness.dark,
      surface: darkSurface,
      onSurface: dInk,
      surfaceContainerHighest: darkSurfaceAlt,
      onSurfaceVariant: dInkSecondary,
      outlineVariant: darkDivider,
      error: ChongjiPalette.dark.danger,
    );
    return _common(ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: darkBg,
    ));
  }

  static ThemeData _common(ThemeData base) {
    final cs = base.colorScheme;
    final dark = base.brightness == Brightness.dark;
    final p = dark ? ChongjiPalette.dark : ChongjiPalette.light;
    final focus = focusLine(dark);

    return base.copyWith(
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: focus,
        selectionColor: focus.withValues(alpha: dark ? 0.30 : 0.16),
        selectionHandleColor: focus,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: _ExpressiveTransitionBuilder(),
          TargetPlatform.iOS: _ExpressiveTransitionBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: base.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontSize: 17.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: p.textPrimary,
        ),
        iconTheme: IconThemeData(color: p.textSecondary, size: 21),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: BorderSide(
            color: dark
                ? Colors.white.withValues(alpha: 0.06)
                : p.divider,
            width: 0.9,
          ),
        ),
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.buttonBg,
          foregroundColor: Colors.white,
          disabledBackgroundColor: p.surfaceAlt,
          disabledForegroundColor: p.textTertiary,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(fieldRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          minimumSize: const Size(48, 46),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 14,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          side: BorderSide(color: hairline(dark), width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(fieldRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          minimumSize: const Size(48, 46),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accentText,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(chipRadius),
          ),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: p.textSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.buttonBg,
        foregroundColor: Colors.white,
        elevation: 3,
        highlightElevation: 4,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(18)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return p.textTertiary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.accent;
          return p.surfaceAlt;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          return p.divider;
        }),
        trackOutlineWidth: const WidgetStatePropertyAll(1),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.buttonBg;
          return Colors.transparent;
        }),
        checkColor: const WidgetStatePropertyAll(Colors.white),
        side: BorderSide(color: p.textTertiary, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.buttonBg;
          return p.textTertiary;
        }),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return p.accentSoft;
            return p.surfaceAlt;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return p.accentText;
            return p.textSecondary;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: p.divider, width: 0.8)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: p.divider, width: 0.8),
        ),
        titleTextStyle: title(p.textPrimary).copyWith(fontSize: 18),
        contentTextStyle: body(p.textSecondary).copyWith(fontSize: 14.5),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        dragHandleColor: p.divider,
        dragHandleSize: const Size(36, 4),
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        headerBackgroundColor: p.surfaceAlt,
        headerForegroundColor: p.textPrimary,
        todayBorder: BorderSide(color: p.accentText, width: 1.2),
        todayForegroundColor: WidgetStatePropertyAll(p.accentText),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.buttonBg;
          return null;
        }),
        dayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return null;
        }),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        dialBackgroundColor: p.surfaceAlt,
        dialHandColor: p.accent,
        hourMinuteColor: p.surfaceAlt,
        hourMinuteTextColor: p.textPrimary,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: p.accentText,
        unselectedLabelColor: p.textSecondary,
        labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        unselectedLabelStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        indicatorColor: p.accentText,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: p.divider,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.divider, width: 0.8),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        // 多行输入框的标签对齐首行，而不是悬在正中。
        alignLabelWithHint: true,
        fillColor: fieldFill(dark),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: hairline(dark), width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: hairline(dark), width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: focus, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: p.danger, width: 1.2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: p.danger, width: 1.6),
        ),
        hoverColor: dark
            ? Colors.white.withValues(alpha: 0.03)
            : p.surfaceAlt.withValues(alpha: 0.6),
        labelStyle: WidgetStateTextStyle.resolveWith(
          (states) => TextStyle(
            fontSize: 14.5,
            color: states.contains(WidgetState.error)
                ? p.danger
                : p.textSecondary,
          ),
        ),
        hintStyle: TextStyle(
          color: p.textTertiary.withValues(alpha: dark ? 0.78 : 0.82),
          fontSize: 14.5,
          fontWeight: FontWeight.w400,
        ),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.error) ? p.danger : focus,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        helperStyle: TextStyle(
          fontSize: 12,
          height: 1.4,
          color: p.textSecondary,
        ),
        helperMaxLines: 2,
        errorStyle: TextStyle(
          fontSize: 12,
          height: 1.4,
          fontWeight: FontWeight.w500,
          color: p.danger,
        ),
        errorMaxLines: 2,
        counterStyle: TextStyle(fontSize: 11.5, color: p.textTertiary),
        iconColor: p.textSecondary,
        suffixIconColor: p.textSecondary,
        prefixIconColor: p.textSecondary,
        prefixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 40,
        ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 40,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            dark ? const Color(0xFF2E2925) : const Color(0xFF26201C),
        contentTextStyle: const TextStyle(
          color: Color(0xFFFAF7F2),
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: const Color(0xFFF39B77),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        elevation: 4,
      ),
      listTileTheme: ListTileThemeData(
        horizontalTitleGap: 14,
        minVerticalPadding: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.accent,
        linearTrackColor: p.surfaceAlt,
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: p.surfaceAlt,
        selectedColor: p.accentSoft,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(chipRadius),
        ),
        side: BorderSide(color: p.divider, width: 0.8),
      ),
      dividerTheme: DividerThemeData(
        color: p.divider,
        thickness: 0.8,
        space: 1,
      ),
      textTheme: base.textTheme
          .apply(
            bodyColor: cs.onSurface,
            displayColor: cs.onSurface,
          )
          .copyWith(
            bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45),
            bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.42),
            bodySmall:
                base.textTheme.bodySmall?.copyWith(height: 1.45, fontSize: 12.5),
            titleMedium: base.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700, height: 1.35),
            titleSmall:
                base.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
    );
  }

  // ---------- 字号阶梯（页面直接引用） ----------

  /// 大标题：页面主视觉与汇总大数字。
  static TextStyle largeTitle(Color color, {double size = 22}) => TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        height: 1.15,
        color: color,
      );

  /// 区块大标题：17/w600。
  static TextStyle title(Color color) => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        height: 1.22,
        color: color,
      );

  /// 卡片/列表主标题：15/w600。
  static TextStyle cardTitle(Color color) => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        height: 1.3,
        color: color,
      );

  /// 正文：15/w400。
  static TextStyle body(Color color) => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        height: 1.55,
        color: color,
      );

  /// 次要行：13/w400。
  static TextStyle subhead(Color color) => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: color,
      );

  /// 脚注：12/w400。
  static TextStyle footnote(Color color) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: color,
      );

  /// 时间戳/单位：12/w400。
  static TextStyle caption(Color color) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: color,
      );

  /// 更小的时间戳：11/w400。
  static TextStyle captionSm(Color color) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w400,
        height: 1.35,
        color: color,
      );

  /// 大数字：Manrope 数字字体 + w700/等宽。
  static TextStyle bigNumber(Color color, {double size = 20}) => TextStyle(
        fontFamily: 'Manrope',
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.1,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  /// 展示级大数字（体重/金额主位）：Manrope w500。
  static TextStyle displayNumber(Color color, {double size = 56}) =>
      TextStyle(
        fontFamily: 'Manrope',
        fontSize: size,
        fontWeight: FontWeight.w500,
        letterSpacing: -2,
        height: 1.05,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  /// 区块小标题：11/w600 +0.5 字距。
  static TextStyle label(Color color) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
        color: color,
      );

  /// 表单分组小标签（物种 / 性别 / 每天几餐…）：12.5/w600。
  static TextStyle fieldLabel(Color color) => TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        height: 1.3,
        color: color,
      );

  /// 深色横幅上文字的投影常量。
  static const bannerShadow = <Shadow>[
    Shadow(blurRadius: 6, color: Colors.black54),
  ];
}

/// 全局页面转场：新页淡入 + 轻微上浮 + 从 98% 微放大到 100%。
class _ExpressiveTransitionBuilder extends PageTransitionsBuilder {
  const _ExpressiveTransitionBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(animation.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 16),
            child: Transform.scale(
              scale: 0.98 + 0.02 * t,
              child: child,
            ),
          ),
        );
      },
    );
  }
}
