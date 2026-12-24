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
import 'features/checkout_schedule/ui/schedule_test_support.dart'
    show bringToFront, sendToBackground;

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

const _cleaner = {
  'checkout_schedule.view_short',
  'housekeeping.mark_clean',
  'housekeeping.mark_dirty',
};
const _receptionist = {
  ..._cleaner,
  'checkout_schedule.view_full',
  'booking.view',
  'booking.create',
};

/// App của người 1 đã đăng nhập từ trước, chờ tải xong màn mở đầu.
Future<TestApp> _openAs(WidgetTester tester, Set<String> permissions) async {
  final app = TestApp(storedToken: TestApp.stored, permissions: permissions);
  await app.open(tester);
  await tester.pumpAndSettle();
  return app;
}

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(tabLabel(label));
  await tester.pumpAndSettle();
}

/// Mở hộp xác nhận báo sạch phòng 301.
Future<void> _openCleanDialog(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Đã dọn xong'));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
}

final _confirmButton = find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(FilledButton),
);

/// Chạm vào đúng chỗ thẻ Lịch out, dù có gì che hay không.
Future<void> _pokeScheduleTab(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(tabLabel('Lịch out')));
  await tester.pump(const Duration(milliseconds: 100));
}

/// Đếm số lần app xin hệ điều hành cho thoát.
List<String> _recordExits(WidgetTester tester) {
  final exits = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.pop') exits.add(call.method);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return exits;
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

  testWidgets('C1: vai trò Dọn phòng mở app vào Dọn phòng', (tester) async {
    final app = await _openAs(tester, _cleaner);
    expect(roomsTitle, findsOneWidget);
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(app.server.to(roomsPath).single.url.queryParameters, isEmpty);
    expect(app.server.to(schedulePath), hasLength(1));
    expect(app.lastQuery, {
      'date': isoDate(vietnamToday()),
      'fromTime': '00:00',
      'toTime': '23:59',
      'view': 'SHORT',
    });
    expect(tabLabel('Dọn phòng'), findsOneWidget);
    expect(tabLabel('Lịch out'), findsOneWidget);
  });

  testWidgets('C28: thiếu view_short: hiện câu, không gọi', (tester) async {
    final app = await _openAs(tester, {'housekeeping.mark_clean'});
    expect(roomsTitle, findsOneWidget);
    expect(
      find.textContaining('chưa được xem danh sách phòng'),
      findsOneWidget,
    );
    await _sendLink(tester, '/lich-out');
    await tester.pumpAndSettle();
    expect(roomsTitle, findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    for (final path in [roomsPath, schedulePath, facilitiesPath]) {
      expect(app.server.to(path), isEmpty, reason: path);
    }
  });

  testWidgets('C29: chỉ có view_short: liên kết /don-phong bị đưa về', (
    tester,
  ) async {
    tester.platformDispatcher.defaultRouteNameTestValue = '/don-phong';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final app = await _openAs(tester, {'checkout_schedule.view_short'});
    expect(scheduleTitle, findsOneWidget);
    expect(tabBar, findsNothing);
    final calls = app.server.to(schedulePath).length;
    await _sendLink(tester, '/don-phong');
    await tester.pumpAndSettle();
    expect(scheduleTitle, findsOneWidget);
    expect(roomsTitle, findsNothing);
    expect(app.server.to(roomsPath), isEmpty);
    expect(app.server.to(schedulePath), hasLength(calls));
  });

  group('C30: có cả hai thẻ,', () {
    testWidgets('đổi thẻ còn bộ lọc, chỉ thẻ đang mở tự tải', (tester) async {
      final app = await _openAs(tester, _receptionist);
      expect(scheduleTitle, findsOneWidget);
      expect(app.server.to(roomsPath), isEmpty);
      await tester.tap(find.text('17:00–22:29'));
      await tester.pumpAndSettle();

      await _tapTab(tester, 'Dọn phòng');
      expect(roomsTitle, findsOneWidget);
      expect(scheduleTitle, findsNothing);
      await tester.tap(find.text('Bẩn (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Phòng 401'), findsNothing);

      var before = app.server.requests.length;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(app.server.requests.skip(before).map((r) => r.url.path), [
        roomsPath,
        schedulePath,
        cleaningTasksPath,
      ]);
      expect(app.lastQuery['fromTime'], '00:00');

      await _tapTab(tester, 'Lịch out');
      expect(scheduleTitle, findsOneWidget);
      expect(app.lastQuery['fromTime'], '17:00');
      before = app.server.requests.length;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(app.server.requests.skip(before).map((r) => r.url.path), [
        schedulePath,
      ]);
      expect(app.lastQuery['fromTime'], '17:00');

      await _tapTab(tester, 'Dọn phòng');
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 401'), findsNothing);
    });

    testWidgets('bấm thẻ đang mở hay liên kết lạ thì giữ nguyên màn', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Dọn phòng');
      final calls = app.server.requests.length;
      await _tapTab(tester, 'Dọn phòng');
      for (final link in ['/don-phong?x=1', '/la', '/dang-nhap']) {
        await _sendLink(tester, link);
        await tester.pumpAndSettle();
        expect(roomsTitle, findsOneWidget, reason: link);
      }
      expect(app.server.requests, hasLength(calls));
      await _sendLink(tester, '/lich-out');
      await tester.pumpAndSettle();
      expect(scheduleTitle, findsOneWidget);
    });

    testWidgets('Back thoát app, không quay lại thẻ trước', (tester) async {
      await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Dọn phòng');
      final exits = _recordExits(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits, hasLength(1));
      expect(scheduleTitle, findsNothing);
    });

    testWidgets('đang đăng xuất thì thanh dưới không bấm được', (tester) async {
      final app = await _openAs(tester, _cleaner);
      final gate = Completer<void>();
      final logout = app.server.routes[FakeServer.logout]!;
      app.server.routes[FakeServer.logout] = (r) async {
        await gate.future;
        return logout(r);
      };
      await _tapLogout(tester);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Đang đăng xuất…'), findsOneWidget);
      await _pokeScheduleTab(tester);
      expect(roomsTitle, findsOneWidget);
      expect(scheduleTitle, findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
      expect(tabBar, findsNothing);
    });
  });

  testWidgets('C31: không có quyền nào: Lịch out báo chưa được xem', (
    tester,
  ) async {
    final app = await _openAs(tester, {});
    expect(scheduleTitle, findsOneWidget);
    expect(
      find.text('Tài khoản của bạn chưa được xem lịch out'),
      findsOneWidget,
    );
    expect(tabBar, findsNothing);
    await _sendLink(tester, '/don-phong');
    await tester.pumpAndSettle();
    expect(scheduleTitle, findsOneWidget);
    expect(app.server.to(schedulePath), isEmpty);
    expect(app.server.to(roomsPath), isEmpty);
  });

  group('F003: thẻ Tìm phòng,', () {
    /// Nhập giờ gợi ý sẵn rồi tìm.
    Future<void> searchDefault(WidgetTester tester) async {
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('Chọn ngày và giờ').first);
        await tester.pumpAndSettle();
        for (var step = 0; step < 2; step++) {
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
        }
      }
      await tester.tap(find.text('Tìm phòng trống'));
      await tester.pumpAndSettle();
    }

    testWidgets('G11, G15: chỉ gửi GET, đổi thẻ về vẫn còn điều kiện', (
      tester,
    ) async {
      final app = await _openAs(tester, {..._receptionist, 'money.view'});
      await _tapTab(tester, 'Tìm phòng');
      expect(searchTitle, findsOneWidget);
      expect(app.server.to(availabilityPath), isEmpty);
      final before = app.server.requests.length;
      await searchDefault(tester);
      expect(find.text('Phòng 501'), findsOneWidget);
      expect(find.text('550.000 đ'), findsOneWidget);

      await _tapTab(tester, 'Lịch out');
      expect(find.text('Phòng 501'), findsNothing);
      await _tapTab(tester, 'Tìm phòng');
      expect(find.text('Phòng 501'), findsOneWidget);
      final searches = app.server.to(availabilityPath);
      expect(searches, hasLength(2));
      expect(searches.last.url, searches.first.url);
      expect(app.server.requests.skip(before).map((r) => r.method).toSet(), {
        'GET',
      });
    });

    testWidgets('H12: báo giá và gợi ý chỉ gửi GET, Back chỉ đóng báo giá', (
      tester,
    ) async {
      final app = await _openAs(tester, {..._receptionist, 'money.view'});
      await _tapTab(tester, 'Tìm phòng');
      await searchDefault(tester);
      final before = app.server.requests.length;
      await tester.tap(find.text('Gợi ý 2 căn để gửi khách'));
      await tester.pumpAndSettle();
      expect(find.text('Phòng 601'), findsOneWidget);
      await tester.ensureVisible(find.text('Báo giá phòng 601'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Báo giá phòng 601'));
      await tester.pumpAndSettle();
      expect(find.text('Tin báo giá mẫu của 1'), findsOneWidget);
      expect(
        app.server.to(quotePath).single.url.queryParameters['roomId'],
        '601',
      );
      expect(app.server.requests.skip(before).map((r) => r.method).toSet(), {
        'GET',
      });
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Tin báo giá mẫu của 1'), findsNothing);
      expect(find.text('Phòng 601'), findsOneWidget);
    });

    testWidgets('H12: hết phiên khi đang mở báo giá thì báo giá mất theo', (
      tester,
    ) async {
      final app = await _openAs(tester, {..._receptionist, 'money.view'});
      await _tapTab(tester, 'Tìm phòng');
      await searchDefault(tester);
      await tester.ensureVisible(find.text('Báo giá phòng 501'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Báo giá phòng 501'));
      await tester.pumpAndSettle();
      expect(find.text('Tin báo giá mẫu của 1'), findsOneWidget);
      app.sessionsAlive = false;
      sendToBackground(tester);
      bringToFront(tester);
      await _pumpUntilSignedOut(tester, app);
      expect(find.text('Tin báo giá mẫu của 1'), findsNothing);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });

    testWidgets('G7: Back ở kết quả về phần nhập, ở phần nhập thì thoát', (
      tester,
    ) async {
      await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Tìm phòng');
      await searchDefault(tester);
      final exits = _recordExits(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits, isEmpty);
      expect(find.text('Phòng 501'), findsNothing);
      expect(find.text('Thời lượng: 22 giờ'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits, hasLength(1));
    });

    testWidgets('G10: quản lý nhóm dọn không có thẻ, liên kết bị đưa về', (
      tester,
    ) async {
      final app = await _openAs(tester, {
        ..._cleaner,
        'booking.view',
        'housekeeping.view_all_tasks',
      });
      expect(tabLabel('Tìm phòng'), findsNothing);
      await _sendLink(tester, '/tim-phong');
      await tester.pumpAndSettle();
      expect(roomsTitle, findsOneWidget);
      expect(app.server.to(availabilityPath), isEmpty);
    });

    testWidgets('G11: hết phiên thì mất kết quả, cùng người vào lại còn điều '
        'kiện, người khác thì không', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Tìm phòng');
      await searchDefault(tester);
      app.sessionsAlive = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpUntilSignedOut(tester, app);
      expect(find.text('Phòng 501'), findsNothing);
      await tester.pumpAndSettle();

      await app.logIn(tester);
      await _tapTab(tester, 'Tìm phòng');
      expect(find.text('Phòng 501'), findsOneWidget);

      app.sessionsAlive = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpUntilSignedOut(tester, app);
      await tester.pumpAndSettle();
      await app.logIn(tester, id: 2);
      await _tapTab(tester, 'Tìm phòng');
      expect(find.text('Chọn ngày và giờ'), findsNWidgets(2));
    });

    testWidgets('G11: tự đăng xuất thì quên điều kiện', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Tìm phòng');
      await searchDefault(tester);
      await _tapLogout(tester);
      await tester.pumpAndSettle();
      await app.logIn(tester);
      await _tapTab(tester, 'Tìm phòng');
      expect(find.text('Chọn ngày và giờ'), findsNWidgets(2));
    });

    testWidgets('G11: hết phiên khi đang mở bảng chọn thì bảng mất theo', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Tìm phòng');
      await tester.tap(find.text('Chọn ngày và giờ').first);
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      unawaited(app.session.logout());
      await _pumpUntilSignedOut(tester, app);
      expect(find.byType(DatePickerDialog), findsNothing);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });
  });

  group('C32: hộp xác nhận', () {
    testWidgets('đang mở: không chạm được thanh dưới, Back chỉ đóng hộp', (
      tester,
    ) async {
      final app = await _openAs(tester, _cleaner);
      final exits = _recordExits(tester);
      await _openCleanDialog(tester);
      await _pokeScheduleTab(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(roomsTitle, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(roomsTitle, findsOneWidget);
      expect(exits, isEmpty);
      expect(app.server.to(statusPath), isEmpty);
    });

    testWidgets('đang gửi: không chạm được thanh dưới, Back không đóng; hết '
        'phiên thì mất cùng dữ liệu', (tester) async {
      final app = await _openAs(tester, _cleaner);
      final exits = _recordExits(tester);
      final gate = Completer<void>();
      final put = app.server.routes[statusPath]!;
      app.server.routes[statusPath] = (r) async {
        await gate.future;
        return put(r);
      };
      await _openCleanDialog(tester);
      await tester.tap(_confirmButton);
      await tester.pump();
      expect(find.text('Đang gửi…'), findsOneWidget);
      await _pokeScheduleTab(tester);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Đang gửi…'), findsOneWidget);
      expect(roomsTitle, findsOneWidget);
      expect(exits, isEmpty);

      app.sessionsAlive = false;
      gate.complete();
      await _pumpUntilSignedOut(tester, app);
      expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
      expect(find.textContaining('301', skipOffstage: false), findsNothing);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
      expect(app.server.to(statusPath), hasLength(1));
    });

    testWidgets('đang mở mà lần tự tải gặp hết phiên thì hộp mất', (
      tester,
    ) async {
      final app = await _openAs(tester, _cleaner);
      await _openCleanDialog(tester);
      app.sessionsAlive = false;
      await tester.pump(const Duration(seconds: 30));
      await _pumpUntilSignedOut(tester, app);
      expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });
  });

  group('F005: Tổng quan, Cảnh báo, Thêm:', () {
    Future<void> openMore(WidgetTester tester, String label) async {
      await _tapTab(tester, 'Thêm');
      await tester.tap(find.widgetWithText(ListTile, label));
      await tester.pumpAndSettle();
    }

    testWidgets('T11: lễ tân vẫn mở đầu ở Lịch out, vào từ Thêm, Back về Thêm '
        'rồi thoát; chỉ gửi GET', (tester) async {
      final app = await _openAs(tester, _receptionist);
      final exits = _recordExits(tester);
      expect(scheduleTitle, findsOneWidget);
      expect(tabLabel('Tổng quan'), findsNothing);
      app.server.requests.clear();

      await openMore(tester, 'Tổng quan');
      expect(overviewTitle, findsOneWidget);
      expect(find.text('11'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(moreTitle, findsOneWidget);
      expect(exits, isEmpty);

      await openMore(tester, 'Cảnh báo');
      expect(find.text('Cảnh báo mẫu của 1'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(moreTitle, findsOneWidget);
      await tester.binding.handlePopRoute();
      expect(exits, hasLength(1));
      expect(app.server.requests.map((r) => r.method).toSet(), {'GET'});
    });

    testWidgets('T11: ở màn con, bấm lại thẻ Thêm thì về Thêm', (tester) async {
      await _openAs(tester, _receptionist);
      await openMore(tester, 'Tổng quan');
      await _tapTab(tester, 'Thêm');
      expect(moreTitle, findsOneWidget);
    });

    testWidgets('T9: ô Cảnh báo mở Cảnh báo, Back về Tổng quan', (
      tester,
    ) async {
      await _openAs(tester, _receptionist);
      await openMore(tester, 'Tổng quan');
      await tester.tap(find.text('Cảnh báo đang mở'));
      await tester.pumpAndSettle();
      expect(alertsTitle, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(overviewTitle, findsOneWidget);
    });

    testWidgets('T9: ô Phòng bẩn mở Dọn phòng đã lọc phòng bẩn', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      final exits = _recordExits(tester);
      app.dependencies.overviewFacilityMemory.save(1, 1);
      await openMore(tester, 'Tổng quan');
      await tester.tap(find.text('Phòng bẩn'));
      await tester.pumpAndSettle();
      expect(roomsTitle, findsOneWidget);
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 401'), findsNothing);
      final filter = app.dependencies.roomBoardFilterMemory.read(1);
      expect(filter?.facilityId, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(overviewTitle, findsOneWidget);
      expect(exits, isEmpty);
    });

    testWidgets('T9: thiếu quyền đọc danh sách phòng thì ô Phòng bẩn chỉ để '
        'xem', (tester) async {
      await _openAs(tester, {'housekeeping.mark_clean', 'booking.view'});
      await openMore(tester, 'Tổng quan');
      await tester.tap(find.text('Phòng bẩn'));
      await tester.pumpAndSettle();
      expect(overviewTitle, findsOneWidget);
    });

    testWidgets('T9: không có màn Dọn phòng thì ô Phòng bẩn cũng chỉ để xem', (
      tester,
    ) async {
      await _openAs(tester, {'checkout_schedule.view_short', 'booking.view'});
      await openMore(tester, 'Tổng quan');
      await tester.tap(find.text('Phòng bẩn'));
      await tester.pumpAndSettle();
      expect(overviewTitle, findsOneWidget);
    });

    testWidgets('T10: quản lý nhóm dọn không có màn, liên kết bị đưa về', (
      tester,
    ) async {
      final app = await _openAs(tester, {
        ..._cleaner,
        'booking.view',
        'housekeeping.view_all_tasks',
      });
      for (final location in ['/tong-quan', '/canh-bao', '/them']) {
        await _sendLink(tester, location);
        await tester.pumpAndSettle();
        expect(roomsTitle, findsOneWidget, reason: location);
      }
      expect(app.server.to(dashboardPath), isEmpty);
      expect(app.server.to(alertsPath), isEmpty);
    });

    testWidgets('T12: đăng xuất từ Thêm, người sau không thấy cơ sở đã lọc', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      app.dependencies.overviewFacilityMemory.save(1, 2);
      await _tapTab(tester, 'Thêm');
      await tester.ensureVisible(find.text('Đăng xuất'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đăng xuất'));
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
      expect(app.server.store.token, isNull);
      expect(app.dependencies.overviewFacilityMemory.read(1), isNull);
    });

    testWidgets('T12: hết phiên ở Cảnh báo thì gỡ màn ngay', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await openMore(tester, 'Cảnh báo');
      app.sessionsAlive = false;
      await tester.pump(const Duration(seconds: 30));
      await _pumpUntilSignedOut(tester, app);
      expect(find.text('Cảnh báo mẫu của 1'), findsNothing);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });
  });

  group('F010: thông báo,', () {
    Future<void> openNotices(WidgetTester tester) async {
      await _tapTab(tester, 'Thêm');
      await tester.ensureVisible(find.widgetWithText(ListTile, 'Thông báo'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Thông báo'));
      await tester.pumpAndSettle();
    }

    testWidgets('N12: vào từ Thêm, mở thông báo, mở đơn, Back từng bước; chỉ '
        'ghi đúng một lệnh đã đọc', (tester) async {
      final app = await _openAs(tester, _receptionist);
      app.server.requests.clear();
      await openNotices(tester);
      expect(noticesTitle, findsOneWidget);
      await tester.tap(find.text('Đơn mẫu của 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Mở đơn'));
      await tester.pumpAndSettle();
      expect(app.server.to(orderPath(1)), hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Đơn mẫu của 1'), findsOneWidget);
      expect(noticesTitle, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(noticesTitle, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(moreTitle, findsOneWidget);
      final writes = app.server.requests.where((r) => r.method != 'GET');
      expect(writes.single.url.path, noticeReadPath(1));
    });

    testWidgets('N12: mở Dọn phòng đã lọc, Back về Thông báo', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await openNotices(tester);
      await tester.tap(find.text('Phòng mẫu của 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Mở Dọn phòng'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(roomsTitle, findsOneWidget);
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 401'), findsNothing);
      expect(app.dependencies.roomBoardFilterMemory.read(1)?.facilityId, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(noticesTitle, findsOneWidget);
      expect(find.text('Phòng mẫu của 1'), findsOneWidget);
    });

    testWidgets('N11: không quyền nào có thông báo thì không vào được', (
      tester,
    ) async {
      final app = await _openAs(tester, {'checkout_schedule.view_short'});
      await _sendLink(tester, '/thong-bao');
      await tester.pumpAndSettle();
      expect(scheduleTitle, findsOneWidget);
      expect(app.server.to(noticesPath), isEmpty);
    });

    testWidgets('N13: hết phiên khi đang mở chi tiết thì gỡ ngay', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      await openNotices(tester);
      await tester.tap(find.text('Đơn mẫu của 1'));
      await tester.pumpAndSettle();
      app.sessionsAlive = false;
      await tester.pump(const Duration(seconds: 30));
      await _pumpUntilSignedOut(tester, app);
      expect(find.textContaining('mẫu của 1'), findsNothing);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });
  });

  group('F009: báo cáo,', () {
    const owner = {..._receptionist, 'report.view', 'money.view'};
    final title = find.widgetWithText(AppBar, 'Báo cáo');

    Future<void> openReports(WidgetTester tester) async {
      await _tapTab(tester, 'Thêm');
      await tester.tap(find.widgetWithText(ListTile, 'Báo cáo'));
      await tester.pumpAndSettle();
    }

    testWidgets('R15: vào từ Thêm, mở đơn còn nợ, Back từng bước; chỉ GET', (
      tester,
    ) async {
      final app = await _openAs(tester, owner);
      app.server.requests.clear();
      await openReports(tester);
      expect(title, findsOneWidget);
      expect(find.text('Tổng doanh thu'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Đơn 900001'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('Đơn 900001'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đơn 900001'));
      await tester.pumpAndSettle();
      expect(app.server.to(orderPath(1)), hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(find.text('Đơn 900001'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(app.server.requests.map((r) => r.method).toSet(), {'GET'});
    });

    testWidgets('R15: thiếu report.view, hoặc quản lý nhóm dọn: không vào '
        'được, không gọi', (tester) async {
      for (final permissions in [
        {..._receptionist, 'money.view'},
        {
          ..._cleaner,
          'booking.view',
          'housekeeping.view_all_tasks',
          'report.view',
          'money.view',
        },
      ]) {
        final app = await _openAs(tester, permissions);
        await _sendLink(tester, '/bao-cao');
        await tester.pumpAndSettle();
        expect(title, findsNothing);
        expect(
          app.server.requests.where((r) => r.url.path.contains('/reports/')),
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('R15: bị rút money.view khi trở lại app: số tiền biến mất', (
      tester,
    ) async {
      final app = await _openAs(tester, owner);
      await openReports(tester);
      // Máy chủ thật xét quyền ở mỗi lần gọi
      app.server.routes[reportPath('overview')] = (_) =>
          errorResponse(403, 'FORBIDDEN', 'Không có quyền');
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(find.text('Tổng doanh thu', skipOffstage: false), findsNothing);
    });

    testWidgets('R16: bị rút booking.view khi phiên còn sống: tải lại chỉ còn '
        'số tổng', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 3000);
      addTearDown(tester.view.reset);
      final app = await _openAs(tester, owner);
      await openReports(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
      await tester.pumpAndSettle();
      expect(find.text('Khách Mẫu 900001'), findsOneWidget);
      app.server.routes[FakeServer.me] = (_) => jsonResponse({
        ...meJson(),
        'permissions': [...owner.where((p) => p != 'booking.view')],
      });
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(find.text('Dư nợ'), findsOneWidget);
      expect(
        find.textContaining('Khách Mẫu', skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('R15: đăng xuất thì quên bộ lọc', (tester) async {
      final app = await _openAs(tester, owner);
      await openReports(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Doanh thu'));
      await tester.pumpAndSettle();
      expect(app.dependencies.reportFilterMemory.read(1), isNotNull);
      await _tapLogout(tester);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
      expect(app.dependencies.reportFilterMemory.read(1), isNull);
    });
  });

  testWidgets('F005: đang đăng xuất thì nút quay lại và Back đều bị khoá', (
    tester,
  ) async {
    final app = await _openAs(tester, _receptionist);
    final exits = _recordExits(tester);
    await _tapTab(tester, 'Thêm');
    await tester.tap(find.widgetWithText(ListTile, 'Tổng quan'));
    await tester.pumpAndSettle();

    final gate = Completer<void>();
    final logout = app.server.routes[FakeServer.logout]!;
    app.server.routes[FakeServer.logout] = (r) async {
      await gate.future;
      return logout(r);
    };
    await _tapLogout(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byType(BackButton), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(overviewTitle, findsOneWidget);
    expect(moreTitle, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(overviewTitle, findsOneWidget);
    expect(exits, isEmpty);

    gate.complete();
    await tester.pumpAndSettle();
    expect(loginButton, findsOneWidget);
  });

  group('F006: đơn:', () {
    Future<void> openMore(WidgetTester tester, String label) async {
      await _tapTab(tester, 'Thêm');
      await tester.tap(find.widgetWithText(ListTile, label));
      await tester.pumpAndSettle();
    }

    Future<void> openOrder(WidgetTester tester, {int id = 1}) async {
      await tester.tap(find.text('Đơn 90000$id'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Đơn 90000$id'), findsOneWidget);
    }

    for (final (label, title) in [
      ('Đặt phòng', ordersTitle),
      ('Đơn quá giờ', overdueTitle),
    ]) {
      testWidgets('D20: $label: mở đơn, Back về đúng màn rồi về Thêm, chỉ '
          'gửi GET', (tester) async {
        final app = await _openAs(tester, _receptionist);
        app.server.requests.clear();
        await openMore(tester, label);
        await openOrder(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(title, findsOneWidget);
        await openOrder(tester);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(title, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(moreTitle, findsOneWidget);
        expect(app.server.requests.map((r) => r.method).toSet(), {'GET'});
      });
    }

    testWidgets('D21: hết phiên khi đang xem chi tiết thì gỡ ngay cả chi tiết '
        'lẫn danh sách', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await openMore(tester, 'Đặt phòng');
      await openOrder(tester);
      app.sessionsAlive = false;
      sendToBackground(tester);
      bringToFront(tester);
      await _pumpUntilSignedOut(tester, app);
      expect(
        find.textContaining(TestApp.guestOf(1), skipOffstage: false),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });

    testWidgets('D21: đang đăng xuất ở chi tiết thì Back bị khoá', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      await openMore(tester, 'Đặt phòng');
      await openOrder(tester);
      final gate = Completer<void>();
      app.server.routes[FakeServer.logout] = (_) async {
        await gate.future;
        return errorResponse(500, 'INTERNAL_ERROR');
      };
      await _tapLogout(tester);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byType(BackButton), warnIfMissed: false);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.widgetWithText(AppBar, 'Đơn 900001'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });

    testWidgets('D21: đăng xuất ở chi tiết; người sau không thấy đơn, bộ lọc, '
        'từ khoá của người trước', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await openMore(tester, 'Đặt phòng');
      await tester.enterText(find.byType(TextField), 'Khách Mẫu');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.tap(find.text('Mới'));
      await tester.pumpAndSettle();
      await openOrder(tester);
      await _tapLogout(tester);
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
      expect(app.dependencies.orderFilterMemory.read(1), isNull);

      await app.logIn(tester, id: 2);
      await openMore(tester, 'Đặt phòng');
      expect(find.text(TestApp.guestOf(2)), findsOneWidget);
      expect(find.textContaining(TestApp.guestOf(1)), findsNothing);
      final query = app.server.to(ordersPath).last.url.queryParameters;
      expect(query.keys, isNot(contains('q')));
      expect(query.keys, isNot(contains('status')));
    });

    testWidgets('D19: quản lý nhóm dọn không vào được', (tester) async {
      final app = await _openAs(tester, {
        ..._cleaner,
        'booking.view',
        'housekeeping.view_all_tasks',
      });
      for (final location in ['/dat-phong', '/don-qua-gio']) {
        await _sendLink(tester, location);
        await tester.pumpAndSettle();
        expect(roomsTitle, findsOneWidget, reason: location);
      }
      expect(app.server.to(ordersPath), isEmpty);
      expect(app.server.to(overduePath), isEmpty);
    });
  });

  group('F008: khách:', () {
    const viewer = {..._receptionist, 'guest.contact_view'};
    final order = find.widgetWithText(AppBar, 'Đơn 900001');

    Future<void> open(WidgetTester tester, String label) async {
      await _tapTab(tester, 'Thêm');
      await tester.tap(find.widgetWithText(ListTile, label));
      await tester.pumpAndSettle();
    }

    testWidgets('K19: danh bạ, lịch sử, đơn, rồi Back từng bước; chỉ GET', (
      tester,
    ) async {
      final app = await _openAs(tester, viewer);
      app.server.requests.clear();
      await open(tester, 'Khách hàng');
      expect(customersTitle, findsOneWidget);
      await tester.tap(find.text(TestApp.guestOf(1)));
      await tester.pumpAndSettle();
      expect(historyTitle, findsOneWidget);
      await tester.tap(find.text('Đơn 900001'));
      await tester.pumpAndSettle();
      expect(order, findsOneWidget);
      for (final title in [historyTitle, customersTitle, moreTitle]) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(title, findsOneWidget);
      }
      await open(tester, 'Khách lưu trú');
      await tester.ensureVisible(find.text('Đơn 900001'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đơn 900001'));
      await tester.pumpAndSettle();
      expect(order, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(guestsTitle, findsOneWidget);
      expect(app.server.requests.map((r) => r.method).toSet(), {'GET'});
    });

    testWidgets('K20: thiếu guest.contact_view: không có mục, liên kết bị đưa '
        'về, không gọi danh bạ', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Thêm');
      expect(find.widgetWithText(ListTile, 'Khách lưu trú'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Khách hàng'), findsNothing);
      await _sendLink(tester, '/khach-hang');
      await tester.pumpAndSettle();
      expect(customersTitle, findsNothing);
      expect(app.server.to(customersPath), isEmpty);
    });

    testWidgets('K20: quản lý nhóm dọn không vào được', (tester) async {
      final app = await _openAs(tester, {
        ..._cleaner,
        'booking.view',
        'guest.contact_view',
        'housekeeping.view_all_tasks',
      });
      for (final location in ['/khach-hang', '/khach-luu-tru']) {
        await _sendLink(tester, location);
        await tester.pumpAndSettle();
        expect(roomsTitle, findsOneWidget, reason: location);
      }
      expect(app.server.to(customersPath), isEmpty);
      expect(app.server.to(ordersPath), isEmpty);
    });

    for (final depth in [0, 1, 2]) {
      testWidgets('K22: bị rút guest.contact_view khi phiên còn sống, đang mở '
          '${['danh bạ', 'lịch sử đặt', 'chi tiết đơn'][depth]}: gỡ hết, không '
          'đọc danh bạ nữa', (tester) async {
        final app = await _openAs(tester, viewer);
        await open(tester, 'Khách hàng');
        for (final text in [TestApp.guestOf(1), 'Đơn 900001'].take(depth)) {
          await tester.tap(find.text(text));
          await tester.pumpAndSettle();
        }
        int calls() =>
            app.server.to(customersPath).length +
            app.server.to(historyPath(1)).length;
        final before = calls();
        app.server.routes[FakeServer.me] = (_) =>
            jsonResponse({...meJson(), 'permissions': _receptionist.toList()});
        sendToBackground(tester);
        bringToFront(tester);
        await tester.pumpAndSettle();
        expect(calls(), before);
        for (final title in [customersTitle, historyTitle, order]) {
          expect(title, findsNothing);
        }
        expect(
          find.textContaining('0900000000', skipOffstage: false),
          findsNothing,
        );
        expect(find.byType(NavigationBar), findsOneWidget);
      });
    }

    testWidgets('K22: rời màn khi còn đang hỏi quyền thì không gửi từ khoá', (
      tester,
    ) async {
      final app = await _openAs(tester, viewer);
      await open(tester, 'Khách hàng');
      final before = app.server.to(customersPath).length;
      final me = app.server.routes[FakeServer.me]!;
      final gate = Completer<void>();
      app.server.routes[FakeServer.me] = (r) async {
        await gate.future;
        return me(r);
      };
      await tester.enterText(find.byType(TextField), 'Từ khoá mẫu');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await _tapTab(tester, 'Thêm');
      gate.complete();
      await tester.pumpAndSettle();
      expect(app.server.to(customersPath), hasLength(before));
    });

    testWidgets('K22: đổi từ khoá khi còn đang hỏi quyền thì không gửi từ '
        'khoá cũ', (tester) async {
      final app = await _openAs(tester, viewer);
      await open(tester, 'Khách hàng');
      final me = app.server.routes[FakeServer.me]!;
      final gate = Completer<void>();
      app.server.routes[FakeServer.me] = (r) async {
        await gate.future;
        return me(r);
      };
      for (final text in ['Từ khoá cũ', 'Từ khoá mới']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
      }
      gate.complete();
      await tester.pumpAndSettle();
      final sent = [
        for (final r in app.server.to(customersPath))
          r.url.queryParameters['q'],
      ];
      expect(sent, contains('Từ khoá mới'));
      expect(sent, isNot(contains('Từ khoá cũ')));
    });

    testWidgets('K22: quyền khác đổi: danh bạ tải lại rồi thôi, không lặp', (
      tester,
    ) async {
      final app = await _openAs(tester, viewer);
      await open(tester, 'Khách hàng');
      final calls = app.server.to(customersPath).length;
      app.server.routes[FakeServer.me] = (_) => jsonResponse({
        ...meJson(),
        'permissions': [...viewer, 'quyen.khac'],
      });
      final asked = app.server.to(FakeServer.me).length;
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(app.server.to(FakeServer.me), hasLength(asked + 2));
      expect(app.server.to(customersPath), hasLength(calls + 2));
      expect(find.text(TestApp.guestOf(1)), findsOneWidget);
    });

    testWidgets('K22: không đọc lại được quyền thì không gọi danh bạ', (
      tester,
    ) async {
      final app = await _openAs(tester, viewer);
      app.server.routes[FakeServer.me] = (_) =>
          errorResponse(503, 'UNAVAILABLE');
      await open(tester, 'Khách hàng');
      expect(app.server.to(customersPath), isEmpty);
      expect(find.text('Thử lại'), findsOneWidget);
    });

    testWidgets('K21: hết phiên ở lịch sử đặt thì gỡ ngay cả danh bạ', (
      tester,
    ) async {
      final app = await _openAs(tester, viewer);
      await open(tester, 'Khách hàng');
      await tester.tap(find.text(TestApp.guestOf(1)));
      await tester.pumpAndSettle();
      app.sessionsAlive = false;
      sendToBackground(tester);
      bringToFront(tester);
      await _pumpUntilSignedOut(tester, app);
      for (final text in [TestApp.guestOf(1), '0900000000']) {
        expect(find.textContaining(text, skipOffstage: false), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(loginButton, findsOneWidget);
    });

    testWidgets('K21: đăng xuất: người sau không thấy từ khoá, bộ lọc', (
      tester,
    ) async {
      final app = await _openAs(tester, viewer);
      await open(tester, 'Khách lưu trú');
      await tester.tap(find.text('Đang ở'));
      await tester.pumpAndSettle();
      await open(tester, 'Khách hàng');
      await tester.enterText(find.byType(TextField), 'Từ khoá mẫu');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        app.server.to(customersPath).last.url.queryParameters['q'],
        'Từ khoá mẫu',
      );
      expect(app.dependencies.guestFilterMemory.read(1), isNotNull);
      await _tapLogout(tester);
      await tester.pumpAndSettle();
      expect(app.dependencies.guestFilterMemory.read(1), isNull);
      await app.logIn(tester, id: 2);
      await open(tester, 'Khách hàng');
      expect(find.text(TestApp.guestOf(2)), findsOneWidget);
      expect(find.textContaining(TestApp.guestOf(1)), findsNothing);
      expect(find.text('Từ khoá mẫu'), findsNothing);
      expect(
        app.server.to(customersPath).last.url.queryParameters.keys,
        isNot(contains('q')),
      );
    });
  });

  testWidgets('B1: chạm đúp nút quay lại ở màn thẻ chỉ lùi một màn', (
    tester,
  ) async {
    await _openAs(tester, _receptionist);
    await _sendLink(tester, '/canh-bao?tu=tong-quan');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pump(const Duration(milliseconds: 100));
    expect(overviewTitle, findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(overviewTitle, findsOneWidget);
    // Chạm lại sau đó vẫn lùi được
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(moreTitle, findsOneWidget);
  });

  group('F007: lịch phòng:', () {
    Future<void> openCalendar(WidgetTester tester) async {
      await _tapTab(tester, 'Thêm');
      await tester.tap(find.widgetWithText(ListTile, 'Lịch phòng'));
      await tester.pumpAndSettle();
      expect(calendarTitle, findsOneWidget);
    }

    final order = find.text('${TestApp.guestOf(1)}, đơn 900001');

    testWidgets('L15: bấm đơn mở chi tiết, Back về lịch rồi về Thêm; chỉ gửi '
        'GET', (tester) async {
      final app = await _openAs(tester, _receptionist);
      app.server.requests.clear();
      await openCalendar(tester);
      await tester.ensureVisible(order);
      await tester.pumpAndSettle();
      await tester.tap(order);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Đơn 900001'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(calendarTitle, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(moreTitle, findsOneWidget);
      expect(app.server.requests.map((r) => r.method).toSet(), {'GET'});
    });

    testWidgets('L14: quản lý nhóm dọn xem được lịch, không mở được đơn', (
      tester,
    ) async {
      final app = await _openAs(tester, {
        ..._cleaner,
        'booking.view',
        'housekeeping.view_all_tasks',
      });
      await _tapTab(tester, 'Lịch phòng');
      await tester.ensureVisible(order);
      await tester.pumpAndSettle();
      await tester.tap(order);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Đơn 900001'), findsNothing);
      expect(order, findsOneWidget);
      expect(app.server.to(orderPath(1)), isEmpty);
    });

    testWidgets('L14: thiếu booking.view thì liên kết bị đưa về', (
      tester,
    ) async {
      final app = await _openAs(tester, _cleaner);
      await _sendLink(tester, '/lich-phong');
      await tester.pumpAndSettle();
      expect(roomsTitle, findsOneWidget);
      expect(app.server.to(roomCalendarPath), isEmpty);
    });

    testWidgets('L16: hết phiên thì gỡ ngay; đăng xuất thì quên bộ lọc', (
      tester,
    ) async {
      final app = await _openAs(tester, _receptionist);
      await openCalendar(tester);
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      expect(app.dependencies.roomCalendarMemory.read(1), isNotNull);
      app.sessionsAlive = false;
      await tester.pump(const Duration(seconds: 30));
      await _pumpUntilSignedOut(tester, app);
      expect(
        find.textContaining(TestApp.guestOf(1), skipOffstage: false),
        findsNothing,
      );
      await tester.pumpAndSettle();
      await app.logIn(tester);
      await _tapLogout(tester);
      await tester.pumpAndSettle();
      expect(app.dependencies.roomCalendarMemory.read(1), isNull);
    });
  });

  group('C33: Dọn phòng', () {
    testWidgets('người sau không thấy phòng, câu báo, bộ lọc của người trước', (
      tester,
    ) async {
      final app = await _openAs(tester, _cleaner);
      await tester.tap(find.text('Bẩn (1)'));
      await tester.pumpAndSettle();
      await _openCleanDialog(tester);
      await tester.tap(_confirmButton);
      await tester.pumpAndSettle();
      expect(find.text('Phòng 301 đã chuyển sang Sạch'), findsOneWidget);

      await _tapLogout(tester);
      await _pumpUntilSignedOut(tester, app);
      expect(find.textContaining('301', skipOffstage: false), findsNothing);
      await tester.pumpAndSettle();

      final gate = Completer<void>();
      final rooms = app.server.routes[roomsPath]!;
      app.server.routes[roomsPath] = (r) async {
        await gate.future;
        return rooms(r);
      };
      await app.logIn(tester, id: 2);
      expect(roomsTitle, findsOneWidget);
      expect(find.textContaining('301'), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Phòng 302'), findsOneWidget);
      expect(find.text('Phòng 402'), findsOneWidget);
      expect(find.textContaining('301'), findsNothing);
    });

    testWidgets('tự đăng xuất thì chính người đó cũng về mặc định', (
      tester,
    ) async {
      final app = await _openAs(tester, _cleaner);
      await tester.tap(find.text('Bẩn (1)'));
      await tester.pumpAndSettle();
      await _tapLogout(tester);
      await tester.pumpAndSettle();
      await app.logIn(tester);
      expect(find.text('Phòng 401'), findsOneWidget);
    });

    testWidgets('hết phiên, cùng người đăng nhập lại: về màn mở đầu, còn bộ '
        'lọc', (tester) async {
      final app = await _openAs(tester, _receptionist);
      await _tapTab(tester, 'Dọn phòng');
      await tester.tap(find.text('Bẩn (1)'));
      await tester.pumpAndSettle();
      app.sessionsAlive = false;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text(sessionExpiredNotice), findsOneWidget);

      await app.logIn(tester);
      expect(scheduleTitle, findsOneWidget);
      await _tapTab(tester, 'Dọn phòng');
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 401'), findsNothing);
    });

    testWidgets('hết phiên, người khác ít quyền hơn vào đúng màn của mình', (
      tester,
    ) async {
      final app = await _openAs(tester, _cleaner);
      app.sessionsAlive = false;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      app.permissions = {'checkout_schedule.view_short'};
      await app.logIn(tester, id: 2);
      expect(scheduleTitle, findsOneWidget);
      expect(tabBar, findsNothing);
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

    testWidgets('C34: thanh dưới trong app ở mọi thẻ', (tester) async {
      useSmallScreenLargeText(tester);
      await _openAs(tester, _receptionist);
      for (final label in ['Lịch out', 'Dọn phòng', 'Tìm phòng']) {
        await _tapTab(tester, label);
        expect(find.widgetWithText(AppBar, label), findsOneWidget);
        expectNoClippedText(tester);
        expect(tester.getRect(tabBar).bottom, 800);
      }
    });

    testWidgets('màn lỗi cấu hình', (tester) async {
      useSmallScreenLargeText(tester);
      await tester.pumpWidget(buildApp(''));
      expectNoClippedText(tester);
    });
  });
}
