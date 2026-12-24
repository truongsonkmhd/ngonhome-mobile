import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/auto_refresh_binding.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_board_filter.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_detail_page.dart';
import 'package:ngonhome_mobile/features/orders/ui/stay_dialogs.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'order_test_support.dart';

const _view = 'booking.view';
const _money = 'money.view';
const _in = 'stay.check_in';
const _out = 'stay.check_out';
const _undo = 'stay.undo_check_out';
const _all = [
  _view,
  _money,
  _in,
  _out,
  _undo,
  'housekeeping.mark_clean',
  'checkout_schedule.view_short',
];

ApiException _error(int status, String code, [String message = 'Câu mẫu']) =>
    ApiException(status: status, code: code, message: message);

final _dialog = find.byType(AlertDialog);
Finder _inDialog(String text) =>
    find.descendant(of: _dialog, matching: find.text(text));

void main() {
  late FakeOrderRepository repo;
  late FakeScheduleRepository schedules;
  late FakeServer server;
  late Map<String, Object?> order;
  late List<String> permissions;
  List<(RoomChip, int?)> opened = [];

  setUp(() {
    repo = FakeOrderRepository()..onDetail = (_) => {...order};
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    order = {
      ...detailJson(1),
      'status': 'NEW',
      'money': moneyJson(balance: 0),
      'version': 7,
    };
    permissions = [..._all];
    opened = [];
    repo.onStay = (call) {
      order['status'] = call.command == 'check-out' ? 'COMPLETED' : 'IN_STAY';
    };
  });

  Future<void> open(WidgetTester tester) async {
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(
      testApp(
        OrderDetailPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          code: 1,
          now: () => morning,
          onOpenRooms: (chip, facilityId) => opened.add((chip, facilityId)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );

  bool enabled(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).enabled;

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(button(label).last);
    await tester.pumpAndSettle();
  }

  /// Bấm nút chính trong hộp.
  Future<void> submit(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: _dialog, matching: button(label)));
    await tester.pumpAndSettle();
  }

  group('Nút theo trạng thái và quyền:', () {
    for (final (status, permission, label) in [
      ('NEW', _in, 'Nhận phòng'),
      ('IN_STAY', _out, 'Trả phòng'),
      ('COMPLETED', _undo, 'Hoàn tác trả phòng'),
    ]) {
      testWidgets('V1: $status có đúng một nút, thiếu quyền thì không', (
        tester,
      ) async {
        order['status'] = status;
        await open(tester);
        for (final other in ['Nhận phòng', 'Trả phòng', 'Hoàn tác trả phòng']) {
          expect(
            button(other),
            other == label ? findsOneWidget : findsNothing,
            reason: other,
          );
        }
        await tester.pumpWidget(const SizedBox());
        permissions = [..._all]..remove(permission);
        await open(tester);
        expect(button(label), findsNothing);
      });
    }

    for (final status in ['CANCELLED', 'NO_SHOW', 'LA']) {
      testWidgets('V1: $status không có nút', (tester) async {
        order['status'] = status;
        await open(tester);
        for (final label in ['Nhận phòng', 'Trả phòng', 'Hoàn tác trả phòng']) {
          expect(button(label), findsNothing);
        }
      });
    }

    testWidgets('V3: chưa xếp phòng thì khoá nút nhận kèm hướng dẫn', (
      tester,
    ) async {
      order['unassigned'] = true;
      await open(tester);
      expect(enabled(tester, 'Nhận phòng'), isFalse);
      expect(find.textContaining('Xếp phòng trên web'), findsOneWidget);
    });

    testWidgets('V5: còn thiếu, thu thừa thì khoá nút trả, đúng số', (
      tester,
    ) async {
      order
        ..['status'] = 'IN_STAY'
        ..['money'] = moneyJson(balance: 300000);
      await open(tester);
      expect(enabled(tester, 'Trả phòng'), isFalse);
      expect(find.textContaining('Còn thiếu 300.000'), findsOneWidget);
      order['money'] = moneyJson(balance: -20000);
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Còn phải hoàn 20.000'), findsOneWidget);
      expect(enabled(tester, 'Trả phòng'), isFalse);
    });
  });

  group('Nhận, trả:', () {
    testWidgets('V2: nhận phòng: tải lại đơn, hỏi, gửi một lệnh, tải lại', (
      tester,
    ) async {
      await open(tester);
      expect(repo.details, hasLength(1));
      await tap(tester, 'Nhận phòng');
      expect(repo.details, hasLength(2));
      expect(repo.stays, isEmpty);
      expect(_inDialog('Phòng 301'), findsOneWidget);
      expect(_inDialog('Khách Khách Mẫu 1'), findsOneWidget);
      expect(_inDialog('Cơ sở Mẫu 1'), findsOneWidget);
      // Đơn hẹn 22/12, hôm nay 23/12
      expect(find.textContaining('khác ngày nhận trên đơn'), findsOneWidget);
      await submit(tester, 'Nhận phòng');
      expect(repo.stays.single.command, 'check-in');
      expect(repo.details, hasLength(3));
      expect(_dialog, findsNothing);
      expect(find.text('Đã nhận phòng 301'), findsOneWidget);
      expect(find.text('Đang lưu trú'), findsOneWidget);
    });

    testWidgets('V2: trả phòng: hộp có tiền; thiếu money.view thì không', (
      tester,
    ) async {
      order['status'] = 'IN_STAY';
      await open(tester);
      await tap(tester, 'Trả phòng');
      expect(find.textContaining('Tổng đơn: 1.000.000'), findsOneWidget);
      expect(find.textContaining('Còn lại: 0'), findsOneWidget);
      await submit(tester, 'Trả phòng');
      expect(repo.stays.single.command, 'check-out');
      expect(find.text('Đã trả phòng 301'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      order['status'] = 'IN_STAY';
      permissions.remove(_money);
      await open(tester);
      await tap(tester, 'Trả phòng');
      expect(_dialog, findsOneWidget);
      expect(find.textContaining('₫'), findsNothing);
    });

    testWidgets('V6: từ chối vì còn tiền: không ai thấy số trong câu máy chủ', (
      tester,
    ) async {
      order['status'] = 'IN_STAY';
      repo.onStay = (_) => throw _error(
        409,
        'BALANCE_NOT_ZERO',
        'Đơn 1 còn thiếu 654.321 đồng, chưa trả phòng được.',
      );
      permissions.remove(_money);
      await open(tester);
      await tap(tester, 'Trả phòng');
      await submit(tester, 'Trả phòng');
      expect(find.textContaining('654'), findsNothing);
      expect(find.textContaining('Nhờ người thu tiền'), findsOneWidget);
      expect(_inDialog('Gửi lại'), findsNothing);
    });

    testWidgets('V4: phòng chưa dọn: câu máy chủ, mở Dọn phòng đúng cơ sở', (
      tester,
    ) async {
      repo.onStay = (_) =>
          throw _error(409, 'ROOM_NOT_CLEAN', 'Phòng 301 chưa dọn.');
      await open(tester);
      await tap(tester, 'Nhận phòng');
      await submit(tester, 'Nhận phòng');
      expect(find.text('Phòng 301 chưa dọn.'), findsOneWidget);
      expect(find.text('Mới'), findsOneWidget);
      await submit(tester, 'Mở Dọn phòng');
      expect(_dialog, findsNothing);
      expect(opened, [(RoomChip.all, 1)]);
    });

    testWidgets('V7: chạm đúp nút và nút trong hộp: một hộp, một lệnh', (
      tester,
    ) async {
      final gate = Completer<void>();
      repo.onStay = (_) => gate.future;
      await open(tester);
      final at = tester.getCenter(button('Nhận phòng'));
      await tester.tapAt(at);
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      final send = tester.getCenter(
        find.descendant(of: _dialog, matching: button('Nhận phòng')),
      );
      await tester.tapAt(send);
      await tester.tapAt(send);
      await tester.pump();
      await tester.tapAt(send);
      await tester.pump();
      expect(repo.stays, hasLength(1));
      gate.complete();
      await tester.pumpAndSettle();
      expect(repo.stays, hasLength(1));
      expect(_dialog, findsNothing);
    });

    testWidgets('V8: chưa rõ kết quả thì gửi lại cùng khoá; hộp mới khoá mới', (
      tester,
    ) async {
      final answers = <Object?>[
        const ApiException.network(),
        _error(500, 'INTERNAL_ERROR'),
        _error(409, 'IN_PROGRESS'),
        _error(503, 'BUSY'),
      ];
      repo.onStay = (_) {
        if (answers.isNotEmpty) throw answers.removeAt(0)!;
        order['status'] = 'IN_STAY';
      };
      await open(tester);
      await tap(tester, 'Nhận phòng');
      await submit(tester, 'Nhận phòng');
      for (var i = 0; i < 4; i++) {
        await submit(tester, 'Gửi lại');
      }
      expect(repo.stays, hasLength(5));
      expect(repo.stays.map((s) => s.key).toSet(), hasLength(1));
      expect(_dialog, findsNothing);
      await tap(tester, 'Trả phòng');
      await submit(tester, 'Trả phòng');
      expect(repo.stays.map((s) => s.key).toSet(), hasLength(2));
    });

    testWidgets('V10: đơn đã đổi trước khi mở hộp thì không mở', (
      tester,
    ) async {
      await open(tester);
      order['status'] = 'CANCELLED';
      await tap(tester, 'Nhận phòng');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
      expect(find.text('Đã huỷ'), findsOneWidget);
      expect(repo.stays, isEmpty);
    });

    testWidgets('V10: không tải lại được thì không mở hộp', (tester) async {
      await open(tester);
      repo.onDetail = (_) => throw const ApiException.network();
      await tap(tester, 'Nhận phòng');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Chưa tải lại được đơn'), findsOneWidget);
    });

    testWidgets('V10: máy chủ nhận nhưng đơn đã bị đổi tiếp: không báo xong', (
      tester,
    ) async {
      order['status'] = 'IN_STAY';
      repo.onStay = (_) {};
      await open(tester);
      await tap(tester, 'Trả phòng');
      await submit(tester, 'Trả phòng');
      expect(find.text('Đã trả phòng 301'), findsNothing);
      expect(find.textContaining('đơn vừa đổi tiếp'), findsOneWidget);
      expect(find.text('Đang lưu trú'), findsOneWidget);
    });
  });

  group('Đơn đổi khi hộp đang mở:', () {
    void reopen(WidgetTester tester) {
      sendToBackground(tester);
      bringToFront(tester);
    }

    testWidgets('chưa gửi: có bản mới thì đóng hộp và nói lý do', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'Nhận phòng');
      order
        ..['roomCode'] = '302'
        ..['version'] = 8;
      reopen(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
      expect(repo.stays, isEmpty);
    });

    testWidgets('chưa gửi: tải lại mà đơn không đổi thì giữ hộp', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'Nhận phòng');
      reopen(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
    });

    testWidgets('đổi phòng ngay trước khi bấm: báo phòng thật', (tester) async {
      repo.onStay = (_) {
        order
          ..['status'] = 'IN_STAY'
          ..['roomCode'] = '302';
      };
      await open(tester);
      await tap(tester, 'Nhận phòng');
      await submit(tester, 'Nhận phòng');
      expect(find.textContaining('Đã nhận phòng 302'), findsOneWidget);
      expect(find.textContaining('lúc bấm là 301'), findsOneWidget);
    });

    testWidgets('chưa rõ kết quả, đóng hộp, vẫn mất mạng: nói có thể đã ghi', (
      tester,
    ) async {
      repo.onStay = (_) => throw const ApiException.network();
      await open(tester);
      await tap(tester, 'Nhận phòng');
      repo.onDetail = (_) => throw const ApiException.network();
      await submit(tester, 'Nhận phòng');
      await submit(tester, 'Đóng');
      expect(find.textContaining('có thể đã được ghi'), findsOneWidget);
      repo.onDetail = (_) => {...order};
      reopen(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('có thể đã được ghi'), findsNothing);
    });

    testWidgets('lệnh đầu về khi đã mở hộp thứ hai: tải lại, đóng hộp cũ', (
      tester,
    ) async {
      final gate = Completer<void>();
      repo.onStay = (_) => gate.future;
      await open(tester);
      await tap(tester, 'Nhận phòng');
      await tester.tap(
        find.descendant(of: _dialog, matching: button('Nhận phòng')),
      );
      await tester.pump();
      permissions.remove(_undo);
      reopen(tester);
      await tester.pumpAndSettle();
      await tap(tester, 'Nhận phòng');
      expect(_dialog, findsOneWidget);
      order
        ..['status'] = 'IN_STAY'
        ..['version'] = 8;
      gate.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.text('Đang lưu trú'), findsOneWidget);
      expect(repo.stays, hasLength(1));
    });
  });

  group('Rời màn khi lệnh chưa về:', () {
    for (final (status, label) in [
      ('NEW', 'Nhận phòng'),
      ('IN_STAY', 'Trả phòng'),
    ]) {
      testWidgets('$label: các màn khác vẫn được báo tải lại, không lỗi', (
        tester,
      ) async {
        final gate = Completer<void>();
        repo.onStay = (_) => gate.future;
        order['status'] = status;
        await open(tester);
        await tap(tester, label);
        await tester.tap(find.descendant(of: _dialog, matching: button(label)));
        await tester.pump();
        var written = 0;
        void count() => written++;
        orderWrites.addListener(count);
        addTearDown(() => orderWrites.removeListener(count));
        await tester.pumpWidget(const SizedBox());
        gate.complete();
        await tester.pumpAndSettle();
        expect(written, 1);
        expect(repo.stays, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('danh sách cơ sở tải hỏng: hộp vẫn nêu cơ sở theo số', (
    tester,
  ) async {
    schedules.onFacilities = () => throw const ApiException.network();
    await open(tester);
    await tap(tester, 'Nhận phòng');
    expect(_inDialog('Cơ sở 1'), findsOneWidget);
  });

  group('Hoàn tác:', () {
    setUp(() {
      order['status'] = 'COMPLETED';
      order['actualCheckOutAt'] = '2026-12-22T05:00:00Z';
    });

    testWidgets('V11: thiếu lý do, quá 500 ký tự thì chưa gửi; gửi đúng thân', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'Hoàn tác trả phòng');
      expect(find.textContaining('trả từ ngày khác'), findsOneWidget);
      await submit(tester, 'Hoàn tác');
      expect(find.text('Hãy ghi lý do hoàn tác'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'a' * 501);
      await submit(tester, 'Hoàn tác');
      expect(find.textContaining('501 ký tự'), findsOneWidget);
      expect(repo.stays, isEmpty);
      await tester.enterText(find.byType(TextField), '  Bấm nhầm ');
      await submit(tester, 'Hoàn tác');
      final sent = repo.stays.single;
      expect(sent.version, 7);
      expect(sent.reason, 'Bấm nhầm');
      expect(sent.confirm, isFalse);
      expect(find.text('Đã hoàn tác trả phòng 301'), findsOneWidget);
    });

    testWidgets('N-Q6: phòng có khách sau: nêu câu máy chủ, xác nhận mới gửi '
        'confirm bằng khoá mới', (tester) async {
      repo.onStay = (call) {
        if (!call.confirm) {
          throw _error(
            409,
            'CONFIRMATION_REQUIRED',
            'Phòng 301 đang có khách của đơn 88.',
          );
        }
        order['status'] = 'IN_STAY';
      };
      await open(tester);
      await tap(tester, 'Hoàn tác trả phòng');
      await tester.enterText(find.byType(TextField), 'Bấm nhầm');
      await submit(tester, 'Hoàn tác');
      expect(find.textContaining('đơn 88'), findsOneWidget);
      expect(repo.stays, hasLength(1));
      await submit(tester, 'Huỷ');
      expect(repo.stays, hasLength(1));
      expect(find.text('Hoàn thành'), findsOneWidget);

      await tap(tester, 'Hoàn tác trả phòng');
      await tester.enterText(find.byType(TextField), 'Bấm nhầm');
      await submit(tester, 'Hoàn tác');
      await submit(tester, 'Vẫn hoàn tác');
      expect(repo.stays, hasLength(3));
      expect(repo.stays.last.confirm, isTrue);
      expect(repo.stays.last.reason, 'Bấm nhầm');
      expect(repo.stays.last.version, 7);
      expect(repo.stays.map((s) => s.key).toSet(), hasLength(3));
      expect(find.text('Đang lưu trú'), findsOneWidget);
    });
  });

  group('V13: quyền đổi:', () {
    testWidgets('bị rút trước khi mở hộp: không mở, không gửi', (tester) async {
      await open(tester);
      permissions.remove(_in);
      await tap(tester, 'Nhận phòng');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
      expect(button('Nhận phòng'), findsNothing);
    });

    testWidgets('rút money.view khi hộp trả phòng đang mở: hộp đóng, không '
        'còn số tiền', (tester) async {
      order['status'] = 'IN_STAY';
      await open(tester);
      await tap(tester, 'Trả phòng');
      expect(find.textContaining('Tổng đơn: 1.000.000'), findsOneWidget);
      permissions.remove(_money);
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('₫'), findsNothing);
      expect(repo.stays, isEmpty);
      expect(enabled(tester, 'Trả phòng'), isTrue);
    });

    testWidgets('đổi lúc lệnh đang gửi: hộp đóng, có kết quả thì tải lại', (
      tester,
    ) async {
      final gate = Completer<void>();
      repo.onStay = (_) => gate.future;
      await open(tester);
      await tap(tester, 'Nhận phòng');
      await tester.tap(
        find.descendant(of: _dialog, matching: button('Nhận phòng')),
      );
      await tester.pump();
      permissions.remove(_undo);
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('có thể đã được ghi'), findsOneWidget);
      expect(find.text('Mới'), findsOneWidget);
      order['status'] = 'IN_STAY';
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Đang lưu trú'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('Dòng nhắc giờ nhận', () {
    OrderSummary at(DateTime checkIn) => OrderSummary(
      code: 1,
      statusCode: 'NEW',
      facilityId: 1,
      roomCode: '301',
      guestName: '',
      sourceName: '',
      checkInAt: checkIn,
      checkOutAt: checkIn.add(const Duration(hours: 5)),
    );
    // morning là 10:00 giờ Việt Nam
    String? remind(Duration ahead) =>
        checkInReminder(at(morning.add(ahead)), morning);
    expect(remind(Duration.zero), isNull);
    expect(remind(const Duration(hours: 1)), isNull);
    expect(remind(const Duration(minutes: 61)), contains('sớm hơn'));
    expect(remind(const Duration(hours: 14)), contains('khác ngày'));
    expect(remind(const Duration(hours: -4)), isNull);
    expect(remind(const Duration(hours: -5)), contains('qua giờ trả'));
  });

  group('V14: 360 dp, chữ 200%,', () {
    setUpAll(loadRealFonts);

    for (final (status, label) in [
      ('NEW', 'Nhận phòng'),
      ('IN_STAY', 'Trả phòng'),
      ('COMPLETED', 'Hoàn tác trả phòng'),
    ]) {
      testWidgets(label, (tester) async {
        useSmallScreenLargeText(tester);
        order['status'] = status;
        await open(tester);
        expectNoClippedText(tester);
        await tap(tester, label);
        expect(_dialog, findsOneWidget);
        expectNoClippedText(tester);
      });
    }

    testWidgets('màn ngang 640x360: câu dài không tràn, nút vẫn thấy', (
      tester,
    ) async {
      useSmallScreenLargeText(tester);
      tester.view.physicalSize = const Size(640, 360);
      await open(tester);
      repo.onDetail = (_) => throw const ApiException.network();
      await tap(tester, 'Nhận phòng');
      expect(find.textContaining('Chưa tải lại được đơn'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(button('Nhận phòng')).bottom,
        lessThanOrEqualTo(360),
      );
    });
  });

  group('Gọi máy chủ:', () {
    late HttpOrderRepository http;
    late Object? reply;

    setUp(() async {
      server = FakeServer();
      reply = {'code': 1};
      for (final c in ['check-in', 'check-out', 'undo-check-out']) {
        server.routes['/api/orders/1/$c'] = (_) => jsonResponse(reply);
      }
      await server.signIn();
      http = HttpOrderRepository(server.api);
    });

    test('V2: đúng đường, khoá, thân', () async {
      await http.checkIn(1, idempotencyKey: 'khoa-mau-1');
      var r = server.requests.last;
      expect((r.method, r.url.path), ('POST', '/api/orders/1/check-in'));
      expect(r.headers['Idempotency-Key'], 'khoa-mau-1');
      expect(r.body, isEmpty);
      await http.checkOut(1, idempotencyKey: 'khoa-mau-2');
      r = server.requests.last;
      expect((r.method, r.url.path), ('POST', '/api/orders/1/check-out'));
      expect(r.headers['Idempotency-Key'], 'khoa-mau-2');
      expect(r.body, isEmpty);
      for (final confirm in [false, true]) {
        await http.undoCheckOut(
          1,
          version: 7,
          reason: 'Bấm nhầm',
          confirm: confirm,
          idempotencyKey: 'khoa-mau-3',
        );
        expect(bodyOf(server.requests.last), {
          'version': 7,
          'reason': 'Bấm nhầm',
          // Máy chủ cũ không có trường này
          if (confirm) 'confirm': true,
        });
      }
    });

    test('V8: câu trả lời không phải đơn này thì coi là chưa rõ', () async {
      for (final wrong in [
        {'code': 2},
        <Object>[],
        null,
      ]) {
        reply = wrong;
        await expectLater(
          http.checkIn(1, idempotencyKey: 'khoa-mau-1'),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'BAD_RESPONSE'),
          ),
        );
      }
    });
  });
}
