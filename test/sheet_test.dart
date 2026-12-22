import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reminder/main.dart';
import 'package:reminder/store.dart';

/// Galaxy S25: 360×780, системные кнопки занимают нижние 48.
void main() {
  const height = 780.0, buttons = 48.0, keyboard = 300.0;
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('reminder'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester) async {
    const ratio = 3.0;
    tester.view
      ..devicePixelRatio = ratio
      ..physicalSize = const Size(360, height) * ratio
      ..viewPadding = const FakeViewPadding(
        top: 32 * ratio,
        bottom: buttons * ratio,
      )
      ..padding = const FakeViewPadding(
        top: 32 * ratio,
        bottom: buttons * ratio,
      );
    addTearDown(tester.view.reset);
    await tester.pumpWidget(App(Store(File('${dir.path}/data.json'))));
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
  }

  testWidgets('шторки не заходят под системные кнопки', (tester) async {
    await open(tester);
    final connect = find.widgetWithText(ListTile, 'Подключить устройство');
    expect(tester.getRect(connect).bottom, lessThanOrEqualTo(height - buttons));

    await tester.tap(connect);
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Подключить');
    expect(tester.getRect(button).bottom, lessThanOrEqualTo(height - buttons));

    // С клавиатурой поле ввода видно, а до кнопки можно прокрутить.
    tester.view
      ..viewInsets = const FakeViewPadding(bottom: keyboard * 3)
      ..padding = const FakeViewPadding(top: 32 * 3);
    await tester.showKeyboard(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(TextField)).bottom,
      lessThanOrEqualTo(height - keyboard),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(tester.getRect(button).bottom, lessThanOrEqualTo(height - keyboard));
  });
}
