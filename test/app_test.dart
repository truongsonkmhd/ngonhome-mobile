import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/app/app.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';
import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/main.dart';

import 'app/app_test_support.dart';
import 'core/support/fake_server.dart';
import 'features/auth/ui/ui_test_support.dart';

const _networkError =
    'Không kết nối được máy chủ. Hãy kiểm tra mạng rồi thử lại.';

/// Hệ điều hành đưa liên kết vào app đang chạy.
Future<void> _sendLink(WidgetTester tester, String location) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': location}),
    ),
    (_) {},
  );
}

Future<void> _tapLogout(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Tài khoản'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Đăng xuất'));
}

/// Chạy từng khung hình tới khi phiên kết thúc, rồi dựng đúng một khung nữa.
Future<void> _pumpUntilSignedOut(WidgetTester tester, TestApp app) async {
  for (var i = 0; i < 50; i++) {
    if (app.session.status == SessionStatus.signedOut) break;
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(app.session.status, SessionStatus.signedOut);
  await tester.pump();
}

void main() {
  testWidgets('A1: đăng nhập vào Lịch out, token nằm trong kho', (
    tester,
  ) async {
    final app = TestApp();
    await app.open(tester);
    await tester.pumpAndSettle();
    expect(loginButton, findsOneWidget);
    expect(app.server.requests, isEmpty);

    await app.logIn(tester);
    expect(scheduleTitle, findsOneWidget);
    expect(loginButton, findsNothing);
    expect(find.text(TestApp.guestOf(1)), findsOneWidget);
    expect(app.server.store.token, 'refresh-11');
    expect(
      Localizations.localeOf(tester.element(scheduleTitle)),
      const Locale('vi'),
    );
  });

  testWidgets('A5: có token thì vào thẳng, không nháy màn đăng nhập', (
    tester,
  ) async {
    final app = TestApp(storedToken: TestApp.stored);
    final gate = Completer<void>();
    final refresh = app.server.routes[FakeServer.refresh]!;
    app.server.routes[FakeServer.refresh] = (r) async {
      await gate.future;
      return refresh(r);
    };
    final semantics = tester.ensureSemantics();
    await app.open(tester);
    for (var i = 0; i < 5; i++) {
      expect(find.text('NGON HOME'), findsOneWidget);
      expect(spinner, findsOneWidget);
      expect(find.bySemanticsLabel('Đang mở ứng dụng'), findsOneWidget);
      expect(loginButton, findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
    }
    semantics.dispose();

    // App dựng lại khi đang chờ thì không mở phiên lần hai
    await app.open(tester);
    gate.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 1));
      expect(loginButton, findsNothing);
    }
    await tester.pumpAndSettle();
    expect(scheduleTitle, findsOneWidget);
    expect(app.statuses, [SessionStatus.signedIn]);
    expect(app.server.to(FakeServer.refresh), hasLength(1));
  });

  group('A7: hết phiên khi đang xem khung khác,', () {
    Future<TestApp> expireWhileBrowsing(WidgetTester tester) async {
      final app = TestApp(storedToken: TestApp.stored);
      await app.open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('17:00–22:29'));
      await tester.pumpAndSettle();
      app.sessionsAlive = false;
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      expect(find.text(sessionExpiredNotice), findsOneWidget);
      expect(loginButton, findsOneWidget);
      expect(app.server.store.token, isNull);
      return app;
    }

    testWidgets('cùng tài khoản thì về đúng bộ lọc', (tester) async {
      final app = await expireWhileBrowsing(tester);
      final before = app.lastQuery;
      expect(before['fromTime'], '17:00');
      final count = app.server.to(schedulePath).length;
      await app.logIn(tester);
      expect(scheduleTitle, findsOneWidget);
      expect(app.server.to(schedulePath).length, greaterThan(count));
      expect(app.lastQuery, before);
    });

    testWidgets('tài khoản khác thì về mặc định', (tester) async {
      final app = await expireWhileBrowsing(tester);
      await app.logIn(tester, id: 2);
      expect(app.lastQuery, {
        'date': isoDate(vietnamToday()),
        'fromTime': '06:00',
        'toTime': '16:59',
        'view': 'FULL',
      });
      expect(find.text(TestApp.guestOf(2)), findsOneWidget);
    });
  });

  testWidgets('A7: hết phiên khi đang mở bảng chọn thì gỡ cả bảng', (
    tester,
  ) async {
    final app = TestApp(storedToken: TestApp.stored);
    await app.open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tất cả cơ sở'));
    await tester.pumpAndSettle();
    expect(find.text('Cơ sở Mẫu 2'), findsOneWidget);

    // Phím back chỉ đóng bảng, không thoát màn
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Cơ sở Mẫu 2'), findsNothing);
    expect(scheduleTitle, findsOneWidget);
    await tester.tap(find.text('Tất cả cơ sở'));
    await tester.pumpAndSettle();
    expect(find.text('Cơ sở Mẫu 2'), findsOneWidget);

    app.sessionsAlive = false;
    // Lần tự tải kế tiếp gặp 401
    await tester.pump(const Duration(seconds: 30));
    await _pumpUntilSignedOut(tester, app);
    for (final text in ['Cơ sở Mẫu 2', TestApp.guestOf(1)]) {
      expect(find.text(text, skipOffstage: false), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(loginButton, findsOneWidget);
  });

  testWidgets('A7: hết phiên khi đang mở hộp chọn ngày thì đóng hộp', (
    tester,
  ) async {
    final app = TestApp(storedToken: TestApp.stored);
    await app.open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Hôm nay, '));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    app.sessionsAlive = false;
    await tester.pump(const Duration(seconds: 30));
    await _pumpUntilSignedOut(tester, app);
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(loginButton, findsOneWidget);
  });

  testWidgets('A8: mất mạng lúc mở app, có mạng lại bấm Thử lại là vào', (
    tester,
  ) async {
    final app = TestApp(storedToken: TestApp.stored)..offline = true;
    await app.open(tester);
    await tester.pumpAndSettle();
    expect(find.text(_networkError), findsOneWidget);
    expect(app.server.store.token, TestApp.stored);

    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text(_networkError), findsOneWidget);

    app.offline = false;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(scheduleTitle, findsOneWidget);
    expect(app.statuses, isNot(contains(SessionStatus.signedOut)));
  });

  testWidgets('A9: mật khẩu tạm, đổi xong vào Lịch out bằng token mới', (
    tester,
  ) async {
    final app = TestApp(mustChange: true);
    await app.open(tester);
    await tester.pumpAndSettle();
    await app.logIn(tester);
    final submit = find.widgetWithText(FilledButton, 'Đổi mật khẩu');
    expect(submit, findsOneWidget);
    expect(scheduleTitle, findsNothing);

    // Liên kết không vượt được màn bắt buộc
    await _sendLink(tester, '/lich-out');
    await tester.pumpAndSettle();
    expect(submit, findsOneWidget);
    expect(app.server.to(schedulePath), isEmpty);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'mat-khau-mau');
    await tester.enterText(fields.at(1), 'mat-khau-moi-1');
    await tester.enterText(fields.at(2), 'mat-khau-moi-1');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(scheduleTitle, findsOneWidget);
    expect(app.server.store.token, 'refresh-12');
    expect(
      app.server.to(schedulePath).map(bearerOf),
      everyElement('access-12'),
    );
  });

  testWidgets('A9: đang dùng mà máy chủ đòi đổi mật khẩu', (tester) async {
    final app = TestApp(storedToken: TestApp.stored);
    await app.open(tester);
    await tester.pumpAndSettle();
    app.server.routes[schedulePath] = (_) =>
        errorResponse(403, 'PASSWORD_CHANGE_REQUIRED', 'Hãy đổi mật khẩu');
    await tester.tap(find.byTooltip('Ngày sau'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Đổi mật khẩu'), findsOneWidget);
    expect(find.text(TestApp.guestOf(1)), findsNothing);
  });

  testWidgets('A10: người sau không thấy dữ liệu, bộ lọc của người trước', (
    tester,
  ) async {
    final app = TestApp(storedToken: TestApp.stored);
    await app.open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('17:00–22:29'));
    await tester.pumpAndSettle();
    expect(find.text(TestApp.guestOf(1)), findsOneWidget);

    await _tapLogout(tester);
    await _pumpUntilSignedOut(tester, app);
    // Khung hình đầu tiên sau khi hết phiên đã sạch, kể cả phần bị che
    expect(find.text(TestApp.guestOf(1), skipOffstage: false), findsNothing);
    expect(find.text('Nhân Viên Mẫu 1', skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text(sessionExpiredNotice), findsNothing);
    expect(app.server.store.token, isNull);

    // Lịch của người 2 chưa về: màn chỉ được có khung chờ
    final gate = Completer<void>();
    final schedule = app.server.routes[schedulePath]!;
    app.server.routes[schedulePath] = (r) async {
      await gate.future;
      return schedule(r);
    };
    await app.logIn(tester, id: 2);
    expect(scheduleTitle, findsOneWidget);
    expect(find.text(TestApp.guestOf(1)), findsNothing);
    expect(app.lastQuery['fromTime'], '06:00');
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text(TestApp.guestOf(2)), findsOneWidget);
    expect(find.text(TestApp.guestOf(1)), findsNothing);
  });

  testWidgets('A10: tự đăng xuất thì chính người đó cũng về mặc định', (
    tester,
  ) async {
    final app = TestApp(storedToken: TestApp.stored);
    await app.open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('17:00–22:29'));
    await tester.pumpAndSettle();
    await _tapLogout(tester);
    await tester.pumpAndSettle();
    await app.logIn(tester);
    expect(app.lastQuery['fromTime'], '06:00');
  });

  testWidgets('Đăng nhập được mà chưa tải được tài khoản: Thử lại là vào', (
    tester,
  ) async {
    final app = TestApp();
    await app.open(tester);
    await tester.pumpAndSettle();
    final me = app.server.routes[FakeServer.me]!;
    app.server.routes[FakeServer.me] = (_) => errorResponse(503, 'UNAVAILABLE');
    await app.logIn(tester);
    expect(find.text('Thử lại'), findsOneWidget);
    expect(loginButton, findsNothing);
    app.server.routes[FakeServer.me] = me;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(scheduleTitle, findsOneWidget);
  });

  testWidgets('Máy chủ cứ lỗi khi tải tài khoản: Đăng xuất được, xoá token', (
    tester,
  ) async {
    final app = TestApp();
    await app.open(tester);
    await tester.pumpAndSettle();
    app.server.routes[FakeServer.me] = (_) => errorResponse(503, 'UNAVAILABLE');
    await app.logIn(tester);
    expect(app.server.store.token, isNotNull);
    await tester.tap(find.text('Đăng xuất'));
    await tester.pumpAndSettle();
    expect(loginButton, findsOneWidget);
    expect(app.server.store.token, isNull);
  });

  group('Liên kết ngoài:', () {
    for (final link in ['/lich-out', '/duong-la']) {
      testWidgets('mở app bằng $link khi chưa đăng nhập', (tester) async {
        tester.platformDispatcher.defaultRouteNameTestValue = link;
        addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
        final app = TestApp();
        await app.open(tester);
        await tester.pumpAndSettle();
        expect(loginButton, findsOneWidget);

        // Gửi lại lúc app đang chạy
        await _sendLink(tester, link);
        await tester.pumpAndSettle();
        expect(loginButton, findsOneWidget);
        expect(scheduleTitle, findsNothing);
        expect(app.server.requests, isEmpty);
      });
    }

    testWidgets('đang xem Lịch out thì giữ nguyên màn', (tester) async {
      final app = TestApp(storedToken: TestApp.stored);
      await app.open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('17:00–22:29'));
      await tester.pumpAndSettle();
      final calls = app.server.to(schedulePath).length;
      for (final link in ['/dang-nhap', '/khoi-dong', '/lich-out?x=1', '/la']) {
        await _sendLink(tester, link);
        await tester.pumpAndSettle();
        expect(scheduleTitle, findsOneWidget, reason: link);
      }
      expect(app.server.to(schedulePath), hasLength(calls));
    });
  });

  group('Cấu hình máy chủ:', () {
    for (final (raw, isRelease, message) in [
      ('', false, 'Chưa cấu hình địa chỉ máy chủ (API_BASE_URL).'),
      ('khong-phai-dia-chi', false, 'Địa chỉ máy chủ không hợp lệ.'),
      ('http://localhost:8080', true, 'Địa chỉ máy chủ phải dùng https.'),
    ]) {
      testWidgets('"$raw" thì báo lỗi, không tạo client', (tester) async {
        final widget = buildApp(raw, isRelease: isRelease);
        expect(widget, isA<ConfigErrorApp>());
        await tester.pumpWidget(widget);
        expect(find.text(message), findsOneWidget);
        expect(find.byType(NgonHomeApp), findsNothing);
      });
    }

    test('đúng thì chạy app thật', () {
      final widget = buildApp('https://api.example.test', isRelease: true);
      expect(widget, isA<NgonHomeApp>());
      addTearDown((widget as NgonHomeApp).dependencies.dispose);
    });
  });

  group('B13: 360 dp, chữ 200%,', () {
    setUpAll(loadRealFonts);

    testWidgets('màn chờ và màn lỗi mở app', (tester) async {
      useSmallScreenLargeText(tester);
      final app = TestApp(storedToken: TestApp.stored);
      final gate = Completer<void>();
      app.server.routes[FakeServer.refresh] = (_) async {
        await gate.future;
        return jsonResponse({
          'code': 'INTERNAL_ERROR',
          'message': 'Máy chủ đang bận, vui lòng thử lại sau ít phút.',
          'traceId': 'ma-tra-cuu-mau-0123456789abcdef',
        }, status: 500);
      };
      await app.open(tester);
      await tester.pump();
      expect(spinner, findsOneWidget);
      expectNoClippedText(tester);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('ma-tra-cuu-mau'), findsOneWidget);
      expectNoClippedText(tester);
      final size = tester.getSize(find.widgetWithText(FilledButton, 'Thử lại'));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('màn lỗi cấu hình', (tester) async {
      useSmallScreenLargeText(tester);
      await tester.pumpWidget(buildApp(''));
      expectNoClippedText(tester);
    });
  });
}
