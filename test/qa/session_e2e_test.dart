// QA F001: phiên đăng nhập, chạy cả app thật với máy chủ giả có trạng thái.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'qa_app.dart';
import 'qa_server.dart';

List<QaOrder> _roomFor(String date) => [
  QaOrder(checkOutAt: '${date}T07:00:00Z', roomCode: 'P$date'),
];

void main() {
  qaTest('A1: vào Lịch out; token chỉ ở kho, không ra log, không lên màn', (
    tester,
  ) async {
    final server = QaServer()..orders = _roomFor;
    final app = QaApp(tester, server);
    final printed = StringBuffer();
    await runZoned(
      () async {
        await app.open();
        expect(loginButton, findsOneWidget);
        expect(server.calls, isEmpty);
        await app.logIn(server.users.first);
        server.expireAccessTokens();
        await tester.pump(const Duration(seconds: 31));
        await app.settle();
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.writeln(line),
      ),
    );
    expect(scheduleBar, findsOneWidget);
    expect(server.isLiveRefreshToken(app.store.token), isTrue);
    expect(app.store.written.join(), isNot(contains('test-access')));
    for (final secret in ['test-access', 'test-refresh', 'mat-khau-mau']) {
      expect(printed.toString(), isNot(contains(secret)));
      expect(app.allText, isNot(contains(secret)));
    }
    // Refresh token không nằm trên địa chỉ của bất kỳ yêu cầu nào.
    expect(
      server.calls.expand((c) => c.query.values).join(),
      isNot(contains('test-')),
    );
  });

  qaTest('A2: sai mật khẩu báo đúng câu, giữ tên, đăng nhập lại được', (
    tester,
  ) async {
    final server = QaServer();
    final app = QaApp(tester, server);
    await app.open();
    await app.fillLogin(server.users.first);
    await tester.enterText(find.byType(TextField).at(1), 'sai-mat-khau');
    await app.tap(loginButton);
    expect(find.text('Sai tên đăng nhập hoặc mật khẩu.'), findsOneWidget);
    expect(app.allText, contains('nhanvien.a'));
    expect(find.text(expiredText), findsNothing);
    expect(server.refreshes, isEmpty);
    await app.logIn(server.users.first);
    expect(scheduleBar, findsOneWidget);
  });

  qaTest('A3: 429 khoá nút, bấm thêm không gửi', (tester) async {
    final server = QaServer()..loginRetryAfter = 60;
    final app = QaApp(tester, server);
    await app.open();
    await app.logIn(server.users.first);
    expect(find.textContaining('Thử lại sau'), findsOneWidget);
    await tester.tap(find.byType(FilledButton), warnIfMissed: false);
    await app.settle();
    expect(server.logins, hasLength(1));
  });

  group('A4: đăng nhập trên app thật chỉ gửi một yêu cầu,', () {
    qaTest('chạm đúp trong cùng một khung hình', (tester) async {
      final server = QaServer();
      final app = QaApp(tester, server);
      await app.open();
      await app.fillLogin(server.users.first);
      final at = tester.getCenter(loginButton);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(server.logins, hasLength(1));
      expect(server.liveSessions, 1);
      expect(scheduleBar, findsOneWidget);
    });

    qaTest('chạm liên tục tới lúc vào màn, và phím Xong kèm nút', (
      tester,
    ) async {
      final server = QaServer()..downlink = const Duration(milliseconds: 400);
      final app = QaApp(tester, server);
      await app.open();
      await app.fillLogin(server.users.first);
      final at = tester.getCenter(loginButton);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      for (var i = 0; i < 6; i++) {
        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(server.logins, hasLength(1));
      await app.settle();
      await app.settle();
      expect(scheduleBar, findsOneWidget);
      expect(server.liveSessions, 1);
    });
  });

  qaTest('A5: tắt hẳn rồi mở lại nhiều lần đều vào thẳng, token xoay vòng', (
    tester,
  ) async {
    final server = QaServer();
    final first = QaApp(tester, server);
    await first.open();
    await first.logIn(server.users.first);
    for (var i = 0; i < 4; i++) {
      await tester.pumpWidget(const SizedBox());
      final next = QaApp(tester, server, first.store);
      await next.open();
      expect(scheduleBar, findsOneWidget);
      expect(server.logins, hasLength(1));
      next.expectNoReuse();
    }
    expect(server.refreshes, hasLength(4));
    expect(server.isLiveRefreshToken(first.store.token), isTrue);
  });

  group('A6: access token hết hạn', () {
    qaTest('khi đang tự tải 30 giây: tự làm mới, danh sách không chớp', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      final room = find.text('Phòng P${todayInVietnam()}');
      expect(room, findsOneWidget);
      final refreshes = server.refreshes.length;
      server.expireAccessTokens();
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(seconds: 1));
        expect(room, findsOneWidget);
        expect(find.textContaining('Chưa cập nhật được'), findsNothing);
      }
      expect(server.refreshes.length, refreshes + 1);
      expect(server.schedules.last.status, 200);
      app.expectNoReuse();
    });

    qaTest('khi vừa mở lại từ nền cùng lúc tải cơ sở: làm mới một lần', (
      tester,
    ) async {
      final server = QaServer()
        ..orders = _roomFor
        ..down.add('/api/facilities');
      final app = await QaApp.signedIn(tester, server);
      app.background();
      await tester.pump(const Duration(hours: 2));
      server.down.clear();
      final refreshes = server.refreshes.length;
      final from = server.calls.length;
      app.foreground();
      await app.settle();
      final burst = server.calls.skip(from).toList();
      expect(burst.where((c) => c.status == 401).map((c) => c.path).toSet(), {
        '/api/checkout-schedule',
        '/api/facilities',
      });
      expect(server.refreshes.length, refreshes + 1);
      for (final path in ['/api/checkout-schedule', '/api/facilities']) {
        final statuses = burst.where((c) => c.path == path);
        expect(statuses.map((c) => c.status), [401, 200], reason: path);
      }
      // Cả hai cùng có kết quả trên màn
      expect(find.text('Tất cả cơ sở'), findsOneWidget);
      expect(find.text('Phòng P${todayInVietnam()}'), findsOneWidget);
      app.expectNoReuse();
    });

    qaTest('401 của cơ sở về sau khi đã làm mới xong: không làm mới lần hai', (
      tester,
    ) async {
      final server = QaServer()..down.add('/api/facilities');
      final app = await QaApp.signedIn(tester, server);
      app.background();
      await tester.pump(const Duration(hours: 1));
      server.down.clear();
      final gate = Completer<void>();
      server.holdReply = (c) =>
          c.path == '/api/facilities' && c.status == 401 ? gate : null;
      final refreshes = server.refreshes.length;
      app.foreground();
      await app.settle();
      expect(server.schedules.last.status, 200);
      gate.complete();
      await app.settle();
      expect(server.to('/api/facilities').last.status, 200);
      expect(server.refreshes.length, refreshes + 1);
      app.expectNoReuse();
    });

    qaTest('dùng 10 giờ, xen chạy nền: không lần nào gửi lại token cũ', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      for (var hour = 0; hour < 10; hour++) {
        for (var i = 0; i < 240; i++) {
          await tester.pump(const Duration(seconds: 10));
        }
        app.background();
        await tester.pump(const Duration(minutes: 20));
        app.foreground();
        await app.settle();
        expect(scheduleBar, findsOneWidget, reason: 'giờ thứ $hour');
        expect(server.isLiveRefreshToken(app.store.token), isTrue);
      }
      expect(server.refreshes.length, greaterThan(20));
      expect(server.refreshes.map((c) => c.status), everyElement(200));
      expect(server.logins, isEmpty);
      expect(server.liveSessions, 1);
      app.expectNoReuse();
    });
  });

  group('A7: phiên bị huỷ từ xa', () {
    qaTest('lúc app chạy nền: mở lại về đăng nhập, sạch dữ liệu', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      app.background();
      await tester.pump(const Duration(minutes: 5));
      server.revokeAllSessions();
      app.foreground();
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expect(loginButton, findsOneWidget);
      expect(app.store.token, isNull);
      expect(app.allText, isNot(contains('Khách Mẫu')));
      final calls = server.calls.length;
      await tester.pump(const Duration(minutes: 3));
      expect(server.calls.length, calls);
    });

    qaTest('đăng nhập lại cùng người: đủ ngày, khung, bản, cơ sở', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      await app.tap(find.byTooltip('Ngày trước'));
      await app.tap(find.text('22:30–00:59'));
      await app.tap(find.text('Bản rút gọn'));
      await app.tap(find.text('Tất cả cơ sở'));
      await app.tap(find.text('Cơ sở Mẫu Hai'));
      final before = server.schedules.last.query;
      expect(before, {
        'date': todayInVietnam(-1),
        'fromTime': '22:30',
        'toTime': '00:59',
        'view': 'SHORT',
        'facilityId': '2',
      });
      server.revokeAllSessions();
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      await app.logIn(server.users.first);
      expect(server.schedules.last.query, before);
      expect(server.schedules.last.status, 200);
      expect(find.text(expiredText), findsNothing);
    });
  });

  group('Mất mạng', () {
    qaTest('A8: mở app mất mạng nhiều lần, có mạng thì vào, token còn sống', (
      tester,
    ) async {
      final server = QaServer();
      final token = server.issueRefreshFor(server.users.first);
      final app = QaApp(tester, server, QaTokenStore(token));
      server.offline = true;
      await app.open();
      for (var i = 0; i < 3; i++) {
        expect(find.text(networkText), findsOneWidget);
        expect(loginButton, findsNothing);
        expect(app.store.token, token);
        await app.tap(find.text('Thử lại'));
      }
      server.offline = false;
      await app.tap(find.text('Thử lại'));
      expect(scheduleBar, findsOneWidget);
      expect(server.logins, isEmpty);
      app.expectNoReuse();
    });

    qaTest('giữa chừng, qua cả lúc access hết hạn, rồi có lại: tự hồi phục', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      final token = app.store.token;
      server.offline = true;
      await tester.pump(const Duration(minutes: 40));
      await app.settle();
      expect(find.text('Phòng P${todayInVietnam()}'), findsOneWidget);
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(app.store.token, token);
      server.offline = false;
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsNothing);
      expect(server.schedules.last.status, 200);
      expect(server.logins, isEmpty);
      app.expectNoReuse();
    });

    qaTest('máy chủ 503 đúng lúc làm mới: phiên vẫn sống, tự hồi phục', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      server
        ..expireAccessTokens()
        ..down.add('/api/auth/app/refresh');
      await tester.pump(const Duration(seconds: 65));
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(server.isLiveRefreshToken(app.store.token), isTrue);
      server.down.clear();
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsNothing);
      expect(server.reusedRefreshTokens, 0);
      expect(scheduleBar, findsOneWidget);
    });

    qaTest('mất câu trả lời làm mới (rủi ro đã biết): về đăng nhập gọn gàng', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      server
        ..expireAccessTokens()
        ..loseReplyOnce.add('/api/auth/app/refresh');
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expect(app.store.token, isNull);
      expect(server.reusedRefreshTokens, 1);
      await app.logIn(server.users.first);
      expect(scheduleBar, findsOneWidget);
    });
  });

  qaTest('A9: mật khẩu tạm từ đăng nhập tới Lịch out bằng token mới', (
    tester,
  ) async {
    final user = QaServer.fullUser()..mustChangePassword = true;
    final server = QaServer(users: [user])..orders = _roomFor;
    final app = QaApp(tester, server);
    await app.open();
    await app.logIn(user);
    expect(changeButton, findsOneWidget);
    expect(find.text('Đăng xuất'), findsOneWidget);
    expect(server.schedules, isEmpty);

    Future<void> submit(String current) async {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), current);
      await tester.enterText(fields.at(1), 'mat-khau-moi-mau');
      await tester.enterText(fields.at(2), 'mat-khau-moi-mau');
      await tester.ensureVisible(changeButton);
      await app.settle();
      await app.tap(changeButton);
    }

    await submit('sai-mat-khau-tam');
    expect(find.text('Mật khẩu hiện tại không đúng.'), findsOneWidget);
    // Access token hết hạn khi đang gõ mật khẩu mới
    server.expireAccessTokens();
    await submit('mat-khau-mau-a');
    expect(scheduleBar, findsOneWidget);
    expect(server.schedules.map((c) => c.status), everyElement(200));
    expect(server.liveSessions, 1);
    expect(server.isLiveRefreshToken(app.store.token), isTrue);
    app.expectNoReuse();
  });

  qaTest('A9: 403 PASSWORD_CHANGE_REQUIRED khi đang tự tải', (tester) async {
    final server = QaServer()..orders = _roomFor;
    final app = await QaApp.signedIn(tester, server);
    server.users.first.mustChangePassword = true;
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(changeButton, findsOneWidget);
    expect(app.allText, isNot(contains('Khách Mẫu')));
    final calls = server.schedules.length;
    await tester.pump(const Duration(minutes: 2));
    expect(server.schedules.length, calls);
  });

  group('A10: đăng xuất', () {
    qaTest('khi lịch đang tải: phản hồi muộn không dựng lại dữ liệu', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      final gate = Completer<void>();
      server.holdReply = (c) =>
          c.path == '/api/checkout-schedule' ? gate : null;
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pump(const Duration(milliseconds: 100));
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(find.text(expiredText), findsNothing);
      gate.complete();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(app.allText, isNot(contains('Khách Mẫu')));
      expect(app.store.token, isNull);
      expect(server.liveSessions, 0);
      final calls = server.calls.length;
      app.background();
      app.foreground();
      await tester.pump(const Duration(minutes: 2));
      expect(server.calls.length, calls);
    });

    qaTest('khi đang làm mới token: không để token sót trong kho', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      server.expireAccessTokens();
      final gate = Completer<void>();
      server.holdReply = (c) => c.path == '/api/auth/app/refresh' ? gate : null;
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pump(const Duration(milliseconds: 200));
      await app.tapLogout();
      // Máy chủ treo: quá 5 giây vẫn phải ra màn đăng nhập
      await tester.pump(const Duration(seconds: 6));
      await app.settle();
      expect(loginButton, findsOneWidget);
      gate.complete();
      await app.settle();
      expect(app.store.token, isNull);
      expect(loginButton, findsOneWidget);
      expect(server.reusedRefreshTokens, 0);
    });

    qaTest('khi access token đã hết hạn: máy chủ vẫn huỷ được phiên', (
      tester,
    ) async {
      final server = QaServer();
      final app = await QaApp.signedIn(tester, server);
      server.expireAccessTokens();
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(server.liveSessions, 0);
      expect(app.store.token, isNull);
      app.expectNoReuse();
    });

    qaTest('đổi người khi phản hồi của người trước còn treo', (tester) async {
      final a = QaServer.fullUser();
      final b = QaServer.shortUser();
      final server = QaServer(users: [a, b])..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      await app.tap(find.text('17:00–22:29'));
      final tokensOfA = {for (final c in server.calls) ?c.bearer};
      final gate = Completer<void>();
      server.holdReply = (c) =>
          c.path == '/api/checkout-schedule' && c.query['view'] == 'FULL'
          ? gate
          : null;
      await tester.tap(find.text('Cả ngày'));
      await tester.pump(const Duration(milliseconds: 100));
      await app.tapLogout();
      await app.settle();
      final from = server.calls.length;
      await app.logIn(b);
      gate.complete();
      await app.settle();
      final callsOfB = server.calls.skip(from).toList();
      expect(callsOfB.map((c) => c.bearer).where(tokensOfA.contains), isEmpty);
      expect(server.schedules.last.query, {
        'date': todayInVietnam(),
        'fromTime': '06:00',
        'toTime': '16:59',
        'view': 'SHORT',
      });
      expect(app.allText, isNot(contains('Khách Mẫu')));
      expect(app.allText, isNot(contains('Nhân Viên A')));
      expect(find.text('1. P${todayInVietnam()}: 14:00'), findsOneWidget);
      expect(server.isLiveRefreshToken(app.store.token), isTrue);
      await tester.pump(const Duration(minutes: 20));
      await app.settle();
      expect(scheduleBar, findsOneWidget);
      app.expectNoReuse();
    });

    qaTest('mất mạng vẫn đăng xuất được trên máy', (tester) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      server.offline = true;
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(app.store.token, isNull);
      expect(app.allText, isNot(contains('Khách Mẫu')));
    });
  });
}
