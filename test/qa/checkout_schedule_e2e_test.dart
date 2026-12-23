// QA F001: màn Lịch out, chạy cả app thật với máy chủ giả có trạng thái.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'qa_app.dart';
import 'qa_server.dart';

List<QaOrder> _roomFor(String date) => [
  QaOrder(checkOutAt: '${date}T07:00:00Z', roomCode: 'P$date'),
];

/// Dữ liệu khách nhận ra được, không lẫn với số phòng hay giờ.
const _private = QaOrder(
  checkOutAt: '2026-12-23T07:00:00Z',
  roomCode: '301',
  orderCode: 987654,
  guestName: 'Khách Bí Mật',
  balance: 777000,
  note: 'ghi chú riêng tư',
  status: 'OVERDUE',
  urgent: true,
  nextCheckInAt: '2026-12-23T07:30:00Z',
);
const _privateWords = [
  'Khách Bí Mật',
  '987654',
  '777',
  'ghi chú',
  'Ghi chú',
  'Quá giờ',
  'còn ',
  'Đơn ',
];

void main() {
  qaTest('B1: lần gọi đầu đúng tham số, đúng một lần', (tester) async {
    final server = QaServer();
    await QaApp.signedIn(tester, server);
    expect(server.schedules.single.query, {
      'date': todayInVietnam(),
      'fromTime': '06:00',
      'toTime': '16:59',
      'view': 'FULL',
    });
  });

  for (final leak in [false, true]) {
    qaTest('B2: bản rút gọn không có dữ liệu khách ở màn lẫn semantics'
        '${leak ? ', kể cả khi máy chủ trả thừa' : ''}', (tester) async {
      final semantics = tester.ensureSemantics();
      final server = QaServer(users: [QaServer.shortUser()])
        ..leakInShort = leak
        ..orders = (_) => const [_private];
      final app = await QaApp.signedIn(tester, server);
      expect(server.schedules.map((c) => c.query['view']), ['SHORT']);
      expect(find.text('Bản đầy đủ'), findsNothing);
      expect(find.text('Bản rút gọn'), findsNothing);
      final spoken = app.allSemantics;
      // Chắc chắn phép dò đọc được thẻ, không phải cây rỗng
      expect(spoken, contains('1. 301: 14:00'));
      expect(spoken, contains('DỌN GẤP, khách sau vào 14:30'));
      for (final word in _privateWords) {
        expect(spoken, isNot(contains(word)), reason: 'semantics: $word');
        expect(app.allText, isNot(contains(word)), reason: 'màn: $word');
      }
      semantics.dispose();
    });
  }

  qaTest('B2: đổi từ đầy đủ sang rút gọn thì dữ liệu khách mất ngay', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final server = QaServer()..orders = (_) => const [_private];
    final app = await QaApp.signedIn(tester, server);
    expect(app.allSemantics, contains('Khách Bí Mật'));
    final gate = Completer<void>();
    server.holdReply = (c) => c.query['view'] == 'SHORT' ? gate : null;
    await tester.tap(find.text('Bản rút gọn'));
    await tester.pump();
    await tester.pump();
    // Phản hồi SHORT còn treo
    expect(app.allText, isNot(contains('Khách Bí Mật')));
    expect(app.allSemantics, isNot(contains('Khách Bí Mật')));
    expect(find.text('Sao chép văn bản'), findsNothing);
    gate.complete();
    await app.settle();
    expect(find.text('1. 301: 14:00'), findsOneWidget);
    for (final word in _privateWords) {
      expect(app.allSemantics, isNot(contains(word)), reason: word);
    }
    semantics.dispose();
  });

  qaTest('B3: không có quyền thì không gọi lịch, kể cả sau khi mở lại', (
    tester,
  ) async {
    final user = QaServer.fullUser()..permissions = {permMoney};
    final server = QaServer(users: [user]);
    final app = await QaApp.signedIn(tester, server);
    expect(
      find.text('Tài khoản của bạn chưa được xem lịch out'),
      findsOneWidget,
    );
    app.background();
    app.foreground();
    await tester.pump(const Duration(minutes: 3));
    expect(server.schedules, isEmpty);
    await app.tapLogout();
    await app.settle();
    expect(loginButton, findsOneWidget);
  });

  qaTest('B4, B5: gấp, giờ khách sau và tiền đọc từ JSON thật', (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    QaOrder order(
      String room,
      int balance, {
      bool urgent = false,
      String? next,
    }) => QaOrder(
      checkOutAt: '2026-12-23T14:00:00+07:00',
      roomCode: room,
      balance: balance,
      urgent: urgent,
      nextCheckInAt: next,
    );
    final server = QaServer()
      ..orders = (_) => [
        order('301', 0, urgent: true, next: '2026-12-23T07:30:00Z'),
        order('302', 350000, next: '2026-12-23T14:30:00+07:00'),
        order('303', -50000),
        order('304', 1234567890),
      ];
    final app = await QaApp.signedIn(tester, server);
    for (final text in [
      'DỌN GẤP, khách sau vào 14:30',
      'khách sau vào 14:30',
      'đã TT',
      'còn 350 k',
      'phải hoàn 50 k',
      'còn 1.234.567 k',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('14:00'), findsNWidgets(4));

    // Thiếu money.view: trường balance bị bỏ hẳn, các trường khác còn
    server.users.first.permissions = {permShort, permFull};
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(find.text('Khách Mẫu A'), findsNWidgets(4));
    expect(app.allText, isNot(contains('đã TT')));
    expect(app.allText, isNot(contains('còn ')));
    expect(app.allText, isNot(contains('phải hoàn')));
  });

  qaTest('B6: khung vắt nửa đêm gửi nguyên, ngày không đổi', (tester) async {
    final server = QaServer();
    final app = await QaApp.signedIn(tester, server);
    await app.tap(find.byTooltip('Ngày sau'));
    await app.tap(find.text('22:30–00:59'));
    expect(server.schedules.last.query, {
      'date': todayInVietnam(1),
      'fromTime': '22:30',
      'toTime': '00:59',
      'view': 'FULL',
    });
    expect(server.schedules.last.status, 200);
  });

  qaTest('B7: hôm nay và giờ trả theo giờ Việt Nam ở mọi múi giờ máy', (
    tester,
  ) async {
    // Chạy được dưới TZ khác; xem báo cáo QA về việc Windows có áp dụng không.
    final server = QaServer()
      ..orders = (_) => const [
        QaOrder(checkOutAt: '2026-12-22T17:05:00Z', roomCode: '1'),
        QaOrder(checkOutAt: '2026-12-23T01:06:00-05:00', roomCode: '2'),
      ];
    await QaApp.signedIn(tester, server);
    final d = todayInVietnam().split('-');
    expect(find.text('Hôm nay, ${d[2]}/${d[1]}/${d[0]}'), findsOneWidget);
    expect(find.text('00:05'), findsOneWidget);
    expect(find.text('13:06'), findsOneWidget);
  });

  group('B8: đổi ngày nhanh hai lần,', () {
    for (final failOld in [false, true]) {
      qaTest('${failOld ? 'lỗi' : 'phản hồi'} của ngày đầu về sau', (
        tester,
      ) async {
        final server = QaServer()..orders = _roomFor;
        final app = await QaApp.signedIn(tester, server);
        final old = Completer<void>();
        final first = todayInVietnam(1);
        final last = todayInVietnam(2);
        server.holdReply = (c) => c.query['date'] == first ? old : null;
        await tester.tap(find.byTooltip('Ngày sau'));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.tap(find.byTooltip('Ngày sau'));
        await app.settle();
        expect(find.text('Phòng P$last'), findsOneWidget);
        if (failOld) server.offline = true;
        old.complete();
        await app.settle();
        expect(find.text('Phòng P$last'), findsOneWidget);
        expect(find.text('Phòng P$first'), findsNothing);
        expect(find.text(networkText), findsNothing);
        expect(find.textContaining('Chưa cập nhật được'), findsNothing);
      });
    }

    qaTest('access hết hạn: lần gọi lại của ngày đầu cũng không ghi đè', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      server.expireAccessTokens();
      final first = todayInVietnam(1);
      final old = Completer<void>();
      server.holdReply = (c) =>
          c.query['date'] == first && c.status == 200 ? old : null;
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tap(find.byTooltip('Ngày sau'));
      await app.settle();
      old.complete();
      await app.settle();
      expect(find.text('Phòng P${todayInVietnam(2)}'), findsOneWidget);
      expect(find.text('Phòng P$first'), findsNothing);
      app.expectNoReuse();
    });
  });

  qaTest('B9: rỗng thì có câu báo, không có nút sao chép', (tester) async {
    final server = QaServer();
    await QaApp.signedIn(tester, server);
    expect(find.text('Không có phòng trả trong khung này'), findsOneWidget);
    expect(find.text('Sao chép văn bản'), findsNothing);
  });

  qaTest('B10: bộ nhớ tạm đúng từng ký tự với text của máy chủ', (
    tester,
  ) async {
    // Có dấu dựng sẵn, dấu rời (NFD), khoảng trắng cuối, dòng trống cuối
    const text =
        'Lịch out 23/12/2026 06:00-16:59\n'
        '14:00 | 301 | Nguye\u0302\u0303n Thị Mẫu Ư Ợ | thừa 50 k  \n'
        '\n'
        '\t15:00 | 302 | "Khách\u00a0Mẫu" \\ đã TT\r\n'
        'Tổng: 2 phòng \n ';
    final copied = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final server = QaServer()
      ..orders = _roomFor
      ..text = (_, view) => '$view $text';
    final app = await QaApp.signedIn(tester, server);
    await app.tap(find.text('Sao chép văn bản'));
    expect(copied, [
      {'text': 'FULL $text'},
    ]);
    expect(find.text('Đã sao chép'), findsOneWidget);
    // Đổi bản thì chép văn bản của bản đang xem
    await tester.pump(const Duration(seconds: 6));
    await app.settle();
    await app.tap(find.text('Bản rút gọn'));
    await app.tap(find.text('Sao chép văn bản'));
    expect(copied.last, {'text': 'SHORT $text'});
  });

  qaTest('B11: tải lại lỗi giữ danh sách và nút chép, báo giờ dữ liệu', (
    tester,
  ) async {
    final server = QaServer()..orders = _roomFor;
    final app = await QaApp.signedIn(tester, server);
    server.down.add('/api/checkout-schedule');
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(find.text('Phòng P${todayInVietnam()}'), findsOneWidget);
    expect(find.text('Sao chép văn bản'), findsOneWidget);
    final banner = RegExp(r'Chưa cập nhật được, dữ liệu lúc \d\d:\d\d');
    expect(app.allText, contains(banner));
    server.down.clear();
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(app.allText, isNot(contains(banner)));
  });

  group('B12:', () {
    qaTest('chạy nền 3 giờ không gọi gì, mở lại gọi ngay đúng một lần', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final app = await QaApp.signedIn(tester, server);
      await tester.pump(const Duration(seconds: 10));
      app.background();
      final calls = server.calls.length;
      await tester.pump(const Duration(hours: 3));
      expect(server.calls.length, calls);
      final from = server.schedules.length;
      app.foreground();
      await tester.pump(const Duration(milliseconds: 5));
      expect(server.schedules.length, from + 1);
      await app.settle();
      // Chỉ thêm lần gửi lại sau 401
      expect(server.schedules.skip(from).map((c) => c.status), [401, 200]);
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(server.schedules.length, from + 3);
    });

    qaTest('xuống nền khi đang tải, mở lại: kết quả cũ không thắng', (
      tester,
    ) async {
      var room = 'CU';
      final server = QaServer()
        ..orders = (_) => [
          QaOrder(checkOutAt: '2026-12-23T07:00:00Z', roomCode: room),
        ];
      final app = await QaApp.signedIn(tester, server);
      final old = Completer<void>();
      server.holdReply = (_) => old;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 100));
      app.background();
      await tester.pump(const Duration(seconds: 5));
      server.holdReply = null;
      room = 'MOI';
      app.foreground();
      await app.settle();
      expect(find.text('Phòng MOI'), findsOneWidget);
      old.complete();
      await app.settle();
      expect(find.text('Phòng MOI'), findsOneWidget);
      expect(find.text('Phòng CU'), findsNothing);
    });

    qaTest('mở app khi đang ở nền rồi mới ra trước: có dữ liệu', (
      tester,
    ) async {
      final server = QaServer()..orders = _roomFor;
      final token = server.issueRefreshFor(server.users.first);
      final app = QaApp(tester, server, QaTokenStore(token));
      server.uplink = const Duration(seconds: 2);
      await app.open();
      app.background();
      await tester.pump(const Duration(seconds: 20));
      app.foreground();
      server.uplink = const Duration(milliseconds: 20);
      await tester.pump(const Duration(seconds: 3));
      await app.settle();
      expect(find.text('Phòng P${todayInVietnam()}'), findsOneWidget);
      app.expectNoReuse();
    });
  });

  qaTest('B13: cả luồng ở 360 dp, chữ 200% không tràn', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final server = QaServer()
      ..orders = (_) => [
        for (var i = 0; i < 12; i++)
          QaOrder(
            checkOutAt: '2026-12-23T07:00:00Z',
            roomCode: 'VIP-$i',
            facilityId: 1 + i % 2,
            guestName: 'Khách Mẫu Có Tên Dài Để Thử Xuống Dòng $i',
            balance: -1234567000,
            note: 'ghi chú dài để thử xuống dòng nhiều lần',
            urgent: true,
            nextCheckInAt: '2026-12-23T07:30:00Z',
          ),
      ];
    final app = QaApp(tester, server);
    await app.open();
    await app.fillLogin(server.users.first);
    await tester.ensureVisible(loginButton);
    await app.settle();
    await app.tap(loginButton);
    expect(tester.takeException(), isNull);
    for (final view in ['Bản đầy đủ', 'Bản rút gọn']) {
      await tester.ensureVisible(find.text(view));
      await app.settle();
      await app.tap(find.text(view));
      final last = find.textContaining(
        view == 'Bản đầy đủ' ? 'Xuống Dòng 11' : '6. VIP-11',
      );
      await tester.scrollUntilVisible(
        last,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(last, findsOneWidget);
      expect(find.text('Sao chép văn bản'), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await app.settle();
    }
  });
}
