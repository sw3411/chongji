import 'package:flutter/material.dart';

import 'collar.dart';

/// 主题：奶油底、白色圆角卡片、一种项圈色。
///
/// 界面只有一种强调色，来自当前宠物的项圈（见 [CollarColor]）；
/// 黄色 [ChongjiPalette.due] 只表示「该做了」，红色只用于删除与出错。
/// 有色块的地方就是能点的地方，内容靠留白和细线分组。
///
/// 页面统一经 `context.palette.xxx` 取色，不写死 hex。
@immutable
class ChongjiPalette {
  const ChongjiPalette._({
    required this.collar,
    required this.canvas,
    required this.surface,
    required this.surfaceAlt,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentText,
    required this.accentSoft,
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
    required this.catTerracotta,
    required this.catSage,
    required this.catMauve,
    required this.catSteel,
    required this.catRose,
    required this.catOchre,
    required this.catOlive,
    required this.catSlate,
  });

  factory ChongjiPalette.of(CollarColor collar, Brightness brightness) =>
      brightness == Brightness.dark
          ? ChongjiPalette._dark(collar)
          : ChongjiPalette._light(collar);

  final CollarColor collar;

  /// 页面底、浮层底、控件槽底。
  final Color canvas;
  final Color surface;
  final Color surfaceAlt;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  /// 项圈色：图标、线条与文字（深色页面自动换亮一档）。
  final Color accent;
  final Color accentText;

  /// 图标与特大数字用的中间档，比 [accentText] 软（≥ 3:1）。
  Color get accentIcon => canvas.computeLuminance() > 0.5
      ? Color.lerp(collar.fill, collar.base, 0.6)!
      : collar.onDark;

  /// 项圈色淡底（选中行、当天日期）。
  final Color accentSoft;

  /// 实底按钮与页头色带，上面的字用 [AppTheme.onFill]。
  Color get buttonBg => collar.fill;
  final Color divider;

  /// 「该做了」的黄与压在上面的字。
  Color get due => const Color(0xFFFFDB70);
  Color get onDue => AppTheme.ink;

  /// 纪念日与提醒的文字级黄。
  final Color gold;
  final Color goldText;
  final Color goldSoft;

  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color info;
  final Color infoSoft;

  /// 分类色：只用于图表与分类图标。
  final Color catTerracotta;
  final Color catSage;
  final Color catMauve;
  final Color catSteel;
  final Color catRose;
  final Color catOchre;
  final Color catOlive;
  final Color catSlate;

  static final light = ChongjiPalette._light(CollarColor.tangerine);
  static final dark = ChongjiPalette._dark(CollarColor.tangerine);

  static ChongjiPalette _light(CollarColor c) => ChongjiPalette._(
        collar: c,
        canvas: AppTheme.lightBg,
        surface: Colors.white,
        surfaceAlt: AppTheme.lightSurfaceAlt,
        textPrimary: AppTheme.ink,
        textSecondary: AppTheme.inkSecondary,
        textTertiary: AppTheme.inkTertiary,
        accent: c.base,
        accentText: c.base,
        accentSoft: c.fill.withValues(alpha: 0.22),
        divider: AppTheme.lightDivider,
        gold: const Color(0xFFE0A800),
        goldText: const Color(0xFF7A5800),
        goldSoft: const Color(0x47FFD23F),
        success: const Color(0xFF1B7A4F),
        successSoft: const Color(0x1A1B7A4F),
        warning: const Color(0xFF7A5800),
        warningSoft: const Color(0x47FFD23F),
        danger: AppTheme.warnRed,
        dangerSoft: const Color(0x14B8323C),
        info: const Color(0xFF2F6699),
        infoSoft: const Color(0x142F6699),
        catTerracotta: const Color(0xFFC4521B),
        catSage: const Color(0xFF1E7F5C),
        catMauve: const Color(0xFF7A55B5),
        catSteel: const Color(0xFF2F73B0),
        catRose: const Color(0xFFC03A54),
        catOchre: const Color(0xFFA66A00),
        catOlive: const Color(0xFF5E7F22),
        catSlate: const Color(0xFF5F6468),
      );

  static ChongjiPalette _dark(CollarColor c) => ChongjiPalette._(
        collar: c,
        canvas: AppTheme.darkBg,
        surface: AppTheme.darkSurface,
        surfaceAlt: AppTheme.darkSurfaceAlt,
        textPrimary: AppTheme.dInk,
        textSecondary: AppTheme.dInkSecondary,
        textTertiary: AppTheme.dInkTertiary,
        accent: c.onDark,
        accentText: c.onDark,
        accentSoft: c.onDark.withValues(alpha: 0.18),
        divider: AppTheme.darkDivider,
        gold: const Color(0xFFFFD23F),
        goldText: const Color(0xFFFFDB66),
        goldSoft: const Color(0x2EFFD23F),
        success: const Color(0xFF62C799),
        successSoft: const Color(0x2662C799),
        warning: const Color(0xFFFFDB66),
        warningSoft: const Color(0x2EFFD23F),
        danger: const Color(0xFFFF8A80),
        dangerSoft: const Color(0x26FF8A80),
        info: const Color(0xFF82BAE0),
        infoSoft: const Color(0x2682BAE0),
        catTerracotta: const Color(0xFFF39B77),
        catSage: const Color(0xFF74CFA4),
        catMauve: const Color(0xFFB8A1E3),
        catSteel: const Color(0xFF82BAE0),
        catRose: const Color(0xFFF08A8A),
        catOchre: const Color(0xFFEBB463),
        catOlive: const Color(0xFFA0C97A),
        catSlate: const Color(0xFFA6ABAF),
      );
}

/// 把色板挂进 [ThemeData]，页面随项圈色与深浅色一起重建。
class _PaletteExtension extends ThemeExtension<_PaletteExtension> {
  const _PaletteExtension(this.palette);

  final ChongjiPalette palette;

  @override
  _PaletteExtension copyWith() => this;

  @override
  _PaletteExtension lerp(covariant _PaletteExtension? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

extension AppPalette on BuildContext {
  ChongjiPalette get palette {
    final theme = Theme.of(this);
    return theme.extension<_PaletteExtension>()?.palette ??
        ChongjiPalette.of(CollarColor.tangerine, theme.brightness);
  }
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

  /// 数字字体：时间、天数、重量、金额。窄而清楚，像爪垫一样圆。
  static const String numberFont = 'Fredoka';

  /// 正文圆体；没收录的字回退系统字体。
  static const String textFont = 'ChongjiRound';

  static const Color ink = Color(0xFF4A372B);

  /// 压在项圈色块上的字和图标。
  static const Color onFill = ink;
  static const Color inkSecondary = Color(0xFF76604F);
  static const Color inkTertiary = Color(0xFF78634F);

  static const Color lightBg = Color(0xFFFFF8EE);
  static const Color lightSurfaceAlt = Color(0xFFFFF1E1);
  static const Color lightDivider = Color(0xFFF5E8D8);

  static const Color darkBg = Color(0xFF211A16);
  static const Color darkSurface = Color(0xFF2D2520);
  static const Color darkSurfaceAlt = Color(0xFF3B312A);
  static const Color darkDivider = Color(0xFF43382F);
  static const Color dInk = Color(0xFFFBF3EA);
  static const Color dInkSecondary = Color(0xFFBDAEA0);
  static const Color dInkTertiary = Color(0xFFB3A494);

  static const Color warnRed = Color(0xFFB8323C);
  static const Color okGreen = Color(0xFF1B7A4F);

  /// 圆角：照片与分组 24，控件槽 18，按钮与筛选为胶囊。
  static const double cardRadius = 24;
  static const double chipRadius = 20;
  static const double fieldRadius = 18;

  /// 单行表单控件最小高度。
  static const double fieldHeight = 52;

  static Color fieldFill(bool dark) => dark ? darkSurfaceAlt : lightSurfaceAlt;
  static Color hairline(bool dark) => dark ? darkDivider : lightDivider;

  static ThemeData light([CollarColor collar = CollarColor.tangerine]) =>
      _build(ChongjiPalette._light(collar), Brightness.light);

  static ThemeData dark([CollarColor collar = CollarColor.tangerine]) =>
      _build(ChongjiPalette._dark(collar), Brightness.dark);

  static ThemeData _build(ChongjiPalette p, Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: p.collar.base,
      brightness: brightness,
      primary: p.accentText,
      onPrimary: brightness == Brightness.dark ? ink : Colors.white,
      secondary: p.accentText,
      surface: p.surface,
      onSurface: p.textPrimary,
      surfaceContainerHighest: p.surfaceAlt,
      onSurfaceVariant: p.textSecondary,
      outlineVariant: p.divider,
      error: p.danger,
    );
    return _common(
      ThemeData(
        useMaterial3: true,
        fontFamily: textFont,
        brightness: brightness,
        colorScheme: scheme,
        scaffoldBackgroundColor: p.canvas,
      ),
      p,
    );
  }

  static ThemeData _common(ThemeData base, ChongjiPalette p) {
    final cs = base.colorScheme;
    final dark = base.brightness == Brightness.dark;
    final focus = p.accentText;

    return base.copyWith(
      extensions: [_PaletteExtension(p)],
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
        ),
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.buttonBg,
          foregroundColor: AppTheme.onFill,
          disabledBackgroundColor: p.surfaceAlt,
          disabledForegroundColor: p.textTertiary,
          elevation: 0,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          minimumSize: const Size(48, 48),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          backgroundColor: p.accentSoft,
          side: BorderSide.none,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          minimumSize: const Size(48, 48),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accentText,
          shape: const StadiumBorder(),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 14.5,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: p.textSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.buttonBg,
        foregroundColor: AppTheme.onFill,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: const StadiumBorder(),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return p.textTertiary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.buttonBg;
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.buttonBg;
          return Colors.transparent;
        }),
        checkColor: const WidgetStatePropertyAll(AppTheme.onFill),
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
          side: WidgetStatePropertyAll(BorderSide.none),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
          borderRadius: BorderRadius.circular(20),
        ),
        titleTextStyle: title(p.textPrimary).copyWith(fontSize: 18),
        contentTextStyle: body(p.textSecondary).copyWith(fontSize: 14.5),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        dragHandleColor: p.divider,
        dragHandleSize: const Size(44, 5),
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
          if (states.contains(WidgetState.selected)) return AppTheme.onFill;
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
          side: BorderSide.none,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        // 标签固定在框内上沿：有没有内容，位置都一样。
        floatingLabelBehavior: FloatingLabelBehavior.always,
        // 多行输入框的标签对齐首行，而不是悬在正中。
        alignLabelWithHint: true,
        fillColor: fieldFill(dark),
        border: FilledFieldBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide.none,
        ),
        enabledBorder: FilledFieldBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide.none,
        ),
        focusedBorder: FilledFieldBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: focus, width: 2),
        ),
        errorBorder: FilledFieldBorder(
          borderRadius: BorderRadius.circular(fieldRadius),
          borderSide: BorderSide(color: p.danger, width: 1.2),
        ),
        focusedErrorBorder: FilledFieldBorder(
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
            color: states.contains(WidgetState.error)
                ? p.danger
                : states.contains(WidgetState.focused)
                    ? focus
                    : p.textSecondary,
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
          vertical: 8,
        ),
        constraints: const BoxConstraints(minHeight: 56),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? darkSurfaceAlt : ink,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: const Color(0xFFFFD23F),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        elevation: 0,
      ),
      listTileTheme: ListTileThemeData(
        horizontalTitleGap: 14,
        minVerticalPadding: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.buttonBg,
        linearTrackColor: p.surfaceAlt,
        borderRadius: BorderRadius.circular(99),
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
        side: BorderSide.none,
      ),
      dividerTheme: DividerThemeData(
        color: p.divider,
        thickness: 1,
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
        height: 1.2,
        color: color,
      );

  /// 区块大标题：17/w600。
  static TextStyle title(Color color) => TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        height: 1.3,
        color: color,
      );

  /// 卡片/列表主标题：15/w600。
  static TextStyle cardTitle(Color color) => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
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

  /// 大数字：Fredoka 圆数字。
  static TextStyle bigNumber(Color color, {double size = 20}) => TextStyle(
        fontFamily: numberFont,
        // 数字旁的汉字用正文圆体。
        fontFamilyFallback: const [textFont],
        fontSize: size,
        fontWeight: FontWeight.w500,
        height: 1.1,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  /// 展示级大数字（体重/金额主位）。
  static TextStyle displayNumber(Color color, {double size = 56}) =>
      TextStyle(
        fontFamily: numberFont,
        // 数字旁的汉字用正文圆体。
        fontFamilyFallback: const [textFont],
        fontSize: size,
        fontWeight: FontWeight.w500,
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

/// 全局页面转场：新页淡入 + 轻微上浮；系统关闭动画时直接切换。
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
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final eased = CurvedAnimation(parent: animation, curve: Motion.curve);
    return FadeTransition(
      opacity: eased,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.02), end: Offset.zero)
            .animate(eased),
        child: child,
      ),
    );
  }
}

/// 实底输入框的边框：平时无线，聚焦时描边；浮动标签留在框内，不压在边线上。
class FilledFieldBorder extends OutlineInputBorder {
  const FilledFieldBorder({super.borderSide, super.borderRadius});

  @override
  bool get isOutline => false;

  @override
  FilledFieldBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) =>
      FilledFieldBorder(
        borderSide: borderSide ?? this.borderSide,
        borderRadius: borderRadius ?? this.borderRadius,
      );

  @override
  FilledFieldBorder scale(double t) => FilledFieldBorder(
        borderSide: borderSide.scale(t),
        borderRadius: borderRadius * t,
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is FilledFieldBorder
      ? FilledFieldBorder(
          borderSide: BorderSide.lerp(a.borderSide, borderSide, t),
          borderRadius: BorderRadius.lerp(a.borderRadius, borderRadius, t)!,
        )
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is FilledFieldBorder ? b.lerpFrom(this, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) =>
      super.paint(canvas, rect, textDirection: textDirection);
}
