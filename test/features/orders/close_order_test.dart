import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/auto_refresh_binding.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_detail_page.dart';
import 'package:ngonhome_mobile/features/orders/ui/stay_dialogs.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'order_test_support.dart';

const _cancel = 'Huỷ đơn';
const _noShow = 'Khách không đến';

ApiException _error(int status, String code, [String message = 'Câu mẫu']) =>
    ApiException(status: status, code: code, message: message);

final _dialog = find.byType(AlertDialog);

/// F014a: huỷ đơn, khách không đến.
void main() {
  late FakeOrderRepository repo;
  late FakeServer server;
  late Map<String, Object?> order;
  late List<String> permissions;

  Map<String, Object?> money({int paid = 0, int refunded = 0}) => {
    ...moneyJson(refunded: refunded, balance: 1000000 - paid + refunded),
    'paid': paid,
  };

  setUp(() {
    repo = FakeOrderRepository()..onDetail = (_) => {...order};
    // Hẹn 22/12, hôm nay 23/12
    order = {...detailJson(1), 'status': 'NEW', 'money': money(), 'version': 7};
    permissions = [
      'booking.view',
      'money.view',
      'stay.check_in',
      'booking.cancel',
    ];
    repo.onStay = (call) {
      order['status'] = call.command == 'cancel' ? 'CANCELLED' : 'NO_SHOW';
      order['cancelReason'] = call.reason ?? 'Khách không đến';
      order['version'] = 8;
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
          schedules: FakeScheduleRepository()
            ..onFacilities = () => [facility(1), facility(2)],
          code: 1,
          now: () => morning,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );

  Finder inDialog(Finder f) => find.descendant(of: _dialog, matching: f);

  bool enabled(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).enabled;

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(button(label));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester, String label) async {
    await tester.tap(inDialog(button(label)));
    await tester.pumpAndSettle();
  }

  Future<void> sendCancel(WidgetTester tester) async {
    await tap(tester, _cancel);
    await tester.enterText(find.byType(TextField), 'Khách báo huỷ');
    await submit(tester, _cancel);
  }

  void reopen(WidgetTester tester) {
    sendToBackground(tester);
    bringToFront(tester);
  }

  group('D1: nút', () {
    testWidgets('đơn Mới, có quyền: huỷ, không đến cạnh nhận phòng', (
      tester,
    ) async {
      await open(tester);
      for (final label in [_cancel, _noShow, 'Nhận phòng']) {
        expect(button(label), findsOneWidget, reason: label);
        expect(enabled(tester, label), isTrue, reason: label);
      }
    });

    testWidgets('thiếu booking.cancel thì không có', (tester) async {
      permissions.remove('booking.cancel');
      await open(tester);
      expect(button(_cancel), findsNothing);
      expect(button(_noShow), findsNothing);
      expect(button('Nhận phòng'), findsOneWidget);
    });

    for (final status in ['IN_STAY', 'COMPLETED', 'CANCELLED', 'NO_SHOW']) {
      testWidgets('$status thì không có', (tester) async {
        order['status'] = status;
        await open(tester);
        expect(button(_cancel), findsNothing);
        expect(button(_noShow), findsNothing);
      });
    }

    testWidgets('chưa xếp phòng vẫn huỷ, báo không đến được', (tester) async {
      order['unassigned'] = true;
      await open(tester);
      expect(enabled(tester, 'Nhận phòng'), isFalse);
      expect(enabled(tester, _cancel), isTrue);
      await tap(tester, _noShow);
      expect(inDialog(find.textContaining('chưa xếp')), findsOneWidget);
    });

    for (final (ahead, shown) in [
      (const Duration(hours: 24), true),
      (const Duration(hours: 25), false),
    ]) {
      testWidgets('D10: còn ${ahead.inHours} giờ tới giờ nhận: '
          '${shown ? 'có' : 'không có'} nút không đến', (tester) async {
        order['checkInAt'] = morning.add(ahead).toIso8601String();
        order['checkOutAt'] = morning
            .add(const Duration(days: 3))
            .toIso8601String();
        await open(tester);
        expect(button(_noShow), shown ? findsOneWidget : findsNothing);
        expect(button(_cancel), findsOneWidget);
      });
    }
  });

  group('D9: huỷ', () {
    testWidgets('đơn chưa thu: hỏi lý do, gửi một lệnh, tải lại, báo xong', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, _cancel);
      expect(repo.details, hasLength(2));
      for (final text in [
        'Phòng 301',
        'Khách Khách Mẫu 1',
        'Đơn không giữ tiền của khách.',
        'Các đơn khác cùng lần đặt giữ nguyên.',
        'Cơ sở Mẫu 1',
      ]) {
        expect(inDialog(find.text(text)), findsOneWidget, reason: text);
      }
      expect(inDialog(find.textContaining('không lùi')), findsOneWidget);
      await submit(tester, _cancel);
      expect(find.text('Hãy ghi lý do huỷ'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'a' * 501);
      await submit(tester, _cancel);
      expect(repo.stays, isEmpty);
      await tester.enterText(find.byType(TextField), '  Khách báo huỷ ');
      await submit(tester, _cancel);
      final sent = repo.stays.single;
      expect(
        (sent.command, sent.version, sent.reason),
        ('cancel', 7, 'Khách báo huỷ'),
      );
      expect(_dialog, findsNothing);
      expect(find.text('Đã huỷ đơn 1'), findsOneWidget);
      expect(find.text('Đã huỷ'), findsOneWidget);
      expect(button(_cancel), findsNothing);
    });

    testWidgets('đang giữ tiền: khoá nút, nêu số, chỉ sang web', (
      tester,
    ) async {
      order['money'] = money(paid: 700000, refunded: 200000);
      await open(tester);
      expect(enabled(tester, _cancel), isFalse);
      expect(enabled(tester, _noShow), isTrue);
      expect(find.textContaining('đang giữ 500.000'), findsOneWidget);
      expect(find.textContaining('Huỷ trên web'), findsOneWidget);
    });

    testWidgets('đã thu và đã hoàn hết thì huỷ được', (tester) async {
      order['money'] = money(paid: 700000, refunded: 700000);
      await open(tester);
      expect(enabled(tester, _cancel), isTrue);
    });

    testWidgets('khách trả tiền ngay trước khi bấm: không mở hộp', (
      tester,
    ) async {
      await open(tester);
      order['money'] = money(paid: 100000);
      await tap(tester, _cancel);
      expect(_dialog, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
      expect(enabled(tester, _cancel), isFalse);
    });

    testWidgets('khách trả tiền khi hộp đang mở: hộp đóng, chưa gửi gì', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, _cancel);
      // Thu tiền không đổi version của đơn; Còn lại vẫn bằng cũ vì thêm dịch vụ
      order['money'] = {...money(paid: 100000), 'balance': 1000000};
      reopen(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(repo.stays, isEmpty);
      expect(find.textContaining('đang giữ 100.000'), findsOneWidget);
    });

    for (final hasMoney in [true, false]) {
      testWidgets('máy chủ từ chối vì tiền, '
          '${hasMoney ? 'có' : 'thiếu'} money.view: không có số tiền', (
        tester,
      ) async {
        if (!hasMoney) {
          permissions.remove('money.view');
          order['money'] = money(paid: 654321);
        }
        repo.onStay = (_) => throw _error(
          422,
          'REFUND_MISMATCH',
          'Số hoàn cộng số giữ lại phải bằng 654.321 đồng khách đã trả.',
        );
        await open(tester);
        expect(find.textContaining('654'), findsNothing);
        await sendCancel(tester);
        expect(find.textContaining('654'), findsNothing);
        expect(
          inDialog(find.textContaining('chưa huỷ được trên app')),
          findsOneWidget,
        );
        expect(inDialog(button('Gửi lại')), findsNothing);
        await submit(tester, 'Đóng');
        expect(repo.stays, hasLength(1));
        expect(repo.details, hasLength(3));
        expect(find.text('Mới'), findsOneWidget);
      });
    }

    testWidgets('người khác vừa huỷ: máy chủ nhận nhưng không ghi, nói rõ', (
      tester,
    ) async {
      repo.onStay = (_) {
        order['status'] = 'CANCELLED';
        order['cancelReason'] = 'Lý do của người khác';
      };
      await open(tester);
      await sendCancel(tester);
      expect(find.text('Đã huỷ đơn 1'), findsNothing);
      expect(find.textContaining('đã được huỷ trước đó'), findsOneWidget);
      expect(find.text('Lý do của người khác'), findsOneWidget);
    });
  });

  group('D10: khách không đến', () {
    testWidgets('nêu số giữ lại, gửi version, báo xong', (tester) async {
      order['money'] = money(paid: 700000, refunded: 200000);
      await open(tester);
      await tap(tester, _noShow);
      expect(
        inDialog(find.textContaining('Giữ lại hết 500.000')),
        findsOneWidget,
      );
      expect(inDialog(find.textContaining('Không lùi lại được')), findsOne);
      await submit(tester, _noShow);
      expect(repo.stays.single.command, 'no-show');
      expect(repo.stays.single.version, 7);
      expect(find.textContaining('Đã ghi Khách không đến'), findsOneWidget);
      expect(button(_noShow), findsNothing);
    });

    testWidgets('thiếu money.view: nói giữ lại hết, không có số', (
      tester,
    ) async {
      permissions.remove('money.view');
      order['money'] = money(paid: 654321);
      await open(tester);
      await tap(tester, _noShow);
      expect(inDialog(find.textContaining('giữ lại hết')), findsOneWidget);
      expect(find.textContaining('₫'), findsNothing);
      expect(find.textContaining('654'), findsNothing);
    });

    testWidgets('chưa tới giờ theo máy chủ: câu máy chủ, đơn giữ nguyên', (
      tester,
    ) async {
      repo.onStay = (_) => throw _error(
        409,
        'NO_SHOW_TOO_EARLY',
        'Đơn 1 chưa tới giờ nhận phòng 14:00 22/12/2026.',
      );
      await open(tester);
      await tap(tester, _noShow);
      await submit(tester, _noShow);
      expect(inDialog(find.textContaining('chưa tới giờ nhận')), findsOne);
      expect(inDialog(button('Gửi lại')), findsNothing);
      await submit(tester, 'Đóng');
      expect(find.text('Mới'), findsOneWidget);
    });
  });

  test('tiền giữ âm thì không huỷ, không nói là đang giữ tiền', () {
    expect(cancelBlockedText(-5000), contains('hoàn nhiều hơn đã thu 5.000'));
  });

  for (final label in [_cancel, _noShow]) {
    Future<void> send(WidgetTester tester) async {
      if (label == _cancel) return sendCancel(tester);
      await tap(tester, _noShow);
      await submit(tester, _noShow);
    }

    group('$label:', () {
      testWidgets('D8: sai phiên bản: nói rõ, tải lại, không tự gửi lại', (
        tester,
      ) async {
        repo.onStay = (_) {
          order['version'] = 9;
          order['guestName'] = 'Khách Mới Sửa';
          throw _error(409, 'VERSION_CONFLICT', 'Hãy tải lại trang.');
        };
        await open(tester);
        await send(tester);
        expect(inDialog(find.textContaining('người khác sửa')), findsOneWidget);
        expect(find.textContaining('tải lại trang'), findsNothing);
        expect(inDialog(button('Gửi lại')), findsNothing);
        await submit(tester, 'Đóng');
        expect(repo.stays, hasLength(1));
        expect(find.text('Khách Mới Sửa'), findsOneWidget);
      });

      testWidgets('D6: chưa rõ kết quả thì gửi lại cùng khoá, cùng nội dung; '
          'hộp mới khoá mới', (tester) async {
        final record = repo.onStay!;
        var fails = 2;
        repo.onStay = (call) {
          if (fails-- > 0) throw const ApiException.network();
          return record(call);
        };
        await open(tester);
        await send(tester);
        if (label == _cancel) {
          expect(
            tester.widget<TextField>(find.byType(TextField)).enabled,
            false,
          );
        }
        await submit(tester, 'Đóng');
        await send(tester);
        await submit(tester, 'Gửi lại');
        expect(repo.stays, hasLength(3));
        expect(repo.stays[1], repo.stays[2]);
        expect(repo.stays[0].key, isNot(repo.stays[1].key));
        expect(_dialog, findsNothing);
      });

      testWidgets('D7: bấm đúp: một lệnh', (tester) async {
        final gate = Completer<void>();
        repo.onStay = (_) => gate.future;
        await open(tester);
        final at = tester.getCenter(button(label));
        await tester.tapAt(at);
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        expect(_dialog, findsOneWidget);
        if (label == _cancel) {
          await tester.enterText(find.byType(TextField), 'Khách báo huỷ');
          await tester.pump();
        }
        final to = tester.getCenter(inDialog(button(label)));
        await tester.tapAt(to);
        await tester.tapAt(to);
        await tester.pump();
        await tester.tapAt(to);
        gate.complete();
        await tester.pumpAndSettle();
        expect(repo.stays, hasLength(1));
      });

      testWidgets('D8: đơn đổi trước khi mở hộp, khi hộp đang mở', (
        tester,
      ) async {
        await open(tester);
        order['version'] = 8;
        await tap(tester, label);
        // Vẫn hợp lệ: hộp mở theo bản vừa tải
        expect(_dialog, findsOneWidget);
        order['version'] = 9;
        reopen(tester);
        await tester.pumpAndSettle();
        expect(_dialog, findsNothing);
        order['status'] = 'IN_STAY';
        await tap(tester, label);
        expect(_dialog, findsNothing);
        expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
        expect(repo.stays, isEmpty);
      });

      testWidgets('D13: rút quyền trước khi mở hộp, khi hộp đang mở', (
        tester,
      ) async {
        await open(tester);
        await tap(tester, label);
        permissions.remove('booking.cancel');
        reopen(tester);
        await tester.pumpAndSettle();
        expect(_dialog, findsNothing);
        expect(button(label), findsNothing);

        await tester.pumpWidget(const SizedBox());
        permissions.add('booking.cancel');
        await open(tester);
        permissions.remove('booking.cancel');
        await tap(tester, label);
        expect(_dialog, findsNothing);
        expect(button(label), findsNothing);
        expect(repo.stays, isEmpty);
      });

      testWidgets('D12: xong thì báo các màn khác, kể cả đã rời màn', (
        tester,
      ) async {
        var written = 0;
        void count() => written++;
        orderWrites.addListener(count);
        addTearDown(() => orderWrites.removeListener(count));
        await open(tester);
        await send(tester);
        expect(written, 1);

        await tester.pumpWidget(const SizedBox());
        order['status'] = 'NEW';
        final gate = Completer<void>();
        repo.onStay = (_) => gate.future;
        await open(tester);
        await send(tester);
        await tester.pumpWidget(const SizedBox());
        gate.complete();
        await tester.pumpAndSettle();
        expect(written, 2);
        expect(tester.takeException(), isNull);
      });
    });
  }

  group('D14: 360 dp, chữ 200%,', () {
    setUpAll(loadRealFonts);

    testWidgets('nút, câu khoá', (tester) async {
      useSmallScreenLargeText(tester);
      order['money'] = money(paid: 700000);
      await open(tester);
      expectNoClippedText(tester);
      expect(button('Nhận phòng').hitTestable(), findsOneWidget);
    });

    for (final label in [_cancel, _noShow]) {
      testWidgets('hộp $label', (tester) async {
        useSmallScreenLargeText(tester);
        await open(tester);
        await tester.ensureVisible(button(label));
        await tap(tester, label);
        expect(_dialog, findsOneWidget);
        expectNoClippedText(tester);
      });
    }
  });

  test('D2: đúng đường, khoá, thân; huỷ luôn gửi hoàn 0, giữ lại 0', () async {
    server = FakeServer();
    for (final c in ['cancel', 'no-show']) {
      server.routes['/api/orders/1/$c'] = (_) => jsonResponse({'code': 1});
    }
    await server.signIn();
    final http = HttpOrderRepository(server.api);
    await http.cancel(
      1,
      version: 7,
      reason: 'Khách báo huỷ',
      idempotencyKey: 'khoa-mau-1',
    );
    var r = server.requests.last;
    expect((r.method, r.url.path), ('POST', '/api/orders/1/cancel'));
    expect(r.headers['Idempotency-Key'], 'khoa-mau-1');
    expect(bodyOf(r), {
      'version': 7,
      'reason': 'Khách báo huỷ',
      'refundAmount': 0,
      'retainedAmount': 0,
    });
    await http.noShow(1, version: 7, idempotencyKey: 'khoa-mau-2');
    r = server.requests.last;
    expect((r.method, r.url.path), ('POST', '/api/orders/1/no-show'));
    expect(r.headers['Idempotency-Key'], 'khoa-mau-2');
    expect(bodyOf(r), {'version': 7});
  });
}
