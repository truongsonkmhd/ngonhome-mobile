import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/app/theme.dart';

/// Bọc màn như app thật: theme, tiếng Việt.
Widget testApp(Widget home, {GlobalKey<NavigatorState>? navigatorKey}) =>
    MaterialApp(
      navigatorKey: navigatorKey,
      theme: buildAppTheme(),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

/// Màn 360x800 dp, chữ hệ thống 200%.
void useSmallScreenLargeText(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Nạp chữ thật (có dấu tiếng Việt) để đo bề rộng đúng như trên máy; phông mặc
/// định của test có mọi chữ rộng bằng nhau.
Future<void> loadRealFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) fail('Thiếu FLUTTER_ROOT, hãy chạy bằng flutter test');
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String name) async =>
      ByteData.sublistView(await File('$dir/$name').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final weight in ['regular', 'medium', 'bold']) {
    roboto.addFont(read('roboto-$weight.ttf'));
  }
  await roboto.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(read('materialicons-regular.otf'))).load();
}

/// Mọi đoạn chữ đang dựng đều đủ chỗ: không bị cắt dòng, không ra ngoài màn
/// theo chiều ngang.
void expectNoClippedText(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  )) {
    final text = p.text.toPlainText();
    expect(p.didExceedMaxLines, isFalse, reason: 'cắt dòng: $text');
    if (!p.softWrap) {
      expect(
        p.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(p.size.width + 0.5),
        reason: 'cắt ngang: $text',
      );
    }
    final box = p.localToGlobal(Offset.zero) & p.size;
    expect(box.left, greaterThanOrEqualTo(-0.5), reason: text);
    expect(box.right, lessThanOrEqualTo(width + 0.5), reason: text);
  }
}

/// Lần gửi gần nhất của AutofillGroup: true là lưu mật khẩu, null là không gửi.
List<bool> recordAutofillCommits(WidgetTester tester) {
  final commits = <bool>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  tester.testTextInput.register();
  messenger.setMockMethodCallHandler(SystemChannels.textInput, (call) async {
    if (call.method == 'TextInput.finishAutofillContext') {
      commits.add(call.arguments as bool);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.textInput, null),
  );
  return commits;
}
