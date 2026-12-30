import 'package:chongji/app/theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('暖杏赤陶品牌主色与深浅双轨分类色满足高可读明度差', () {
    expect(ChongjiPalette.light.accent, AppTheme.terracotta);
    expect(ChongjiPalette.light.accentText, AppTheme.lAccentText);
    expect(ChongjiPalette.dark.accentText, AppTheme.dAccentText);

    final light = ChongjiPalette.light;
    final dark = ChongjiPalette.dark;

    expect(light.catTerracotta, isNot(dark.catTerracotta));
    expect(light.catSage, isNot(dark.catSage));
    expect(light.catSlate, isNot(dark.catSlate));

    final darkSurfaceLum = dark.surface.computeLuminance();
    for (final c in [
      dark.catTerracotta,
      dark.catSage,
      dark.catMauve,
      dark.catSteel,
      dark.catRose,
      dark.catOchre,
      dark.catOlive,
      dark.catSlate,
      dark.textSecondary,
    ]) {
      expect(
        c.computeLuminance(),
        greaterThan(darkSurfaceLum + 0.14),
      );
    }
  });
}
