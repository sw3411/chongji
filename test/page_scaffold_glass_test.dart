import 'package:chongji/app/theme.dart';
import 'package:chongji/shared/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PageScaffold 滚动后玻璃层浮现', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: PageScaffold(
        title: '测试',
        body: ListView(
          controller: controller,
          children: List.generate(50, (i) => ListTile(title: Text('行 $i'))),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    double maxOpacity() => find
        .byType(Opacity)
        .evaluate()
        .map((e) => e.widget as Opacity)
        .fold<double>(-1, (m, o) => o.opacity > m ? o.opacity : m);

    controller.jumpTo(200);
    await tester.pumpAndSettle();
    final after = maxOpacity();
    // debug print removed
    expect(after, greaterThan(0.9)); // 滚 200px → 全玻璃
  });
}
