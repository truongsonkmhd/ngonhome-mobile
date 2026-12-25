import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/ui/money_field.dart';
import 'package:ngonhome_mobile/features/orders/data/booking_repository.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_detail_page.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_form_fields.dart';
import 'package:ngonhome_mobile/features/payments/data/bill_picker.dart';
import 'package:ngonhome_mobile/features/payments/data/bill_repository.dart';
import 'package:ngonhome_mobile/features/payments/data/payment_repository.dart';
import 'package:ngonhome_mobile/features/payments/data/pending_payment_store.dart';
import 'package:ngonhome_mobile/features/payments/ui/take_payment_page.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search_repository.dart';
import 'package:ngonhome_mobile/features/services/data/service_repository.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import '../orders/order_test_support.dart';
import 'bill_test_support.dart';

const _path = '/api/orders/1';
const _payPath = '$_path/payments';
const _methodsPath = '/api/payment-methods';
const _take = 'Thu tiền';
const _review = 'Xem lại';
const _write = 'Ghi đã thu';
const _resend = 'Gửi lại';
const _anyway = 'Vẫn thu thêm';
const _cash = 'Tiền mặt';
const _bankDay = 'Chuyển khoản A (Tài khoản ngày)';
const _bankNight = 'Chuyển khoản B (Tài khoản tối)';

final _dialog = find.byType(AlertDialog);
final _page = find.byType(TakePaymentPage);

enum _Loss { request, reply }

/// F015b. Đơn mẫu 1: đang ở phòng 301, còn thiếu 300.000. Máy chủ giả xét theo
/// đúng thứ tự của PaymentLedger.record.
void main() {
  late FakeServer server;
  late List<String> permissions;
  late List<Map<String, Object?>> methods;
  late List<Map<String, Object?>> payments;
  late Map<String, (String, http.Response)> keys;
  late Set<String> usedRefs;
  late String status;
  late int balance;
  late DateTime now;
  late List<_Loss?> losses;

  /// Trả thẳng các câu này trước khi xét lệnh.
  late List<http.Response> front;
  late List<int> opened;
  String? saved;
  bool saveFails = false;
  bool readFails = false;
  late FakeBillPicker picker;
  late FakeBillServer bills;
  Completer<void>? hold;
  Completer<void>? saveGate;
  Completer<void>? orderGate;
  Completer<void>? methodsGate;
  Completer<void>? replyGate;
  late bool orderFails;

  Map<String, Object?> method(
    int id,
    String name,
    String kind, {
    String? account,
    String? shift,
    bool active = true,
  }) => {
    'id': id,
    'name': name,
    'kind': kind,
    'receivingAccountName': account,
    'shift': shift,
    'active': active,
    'bankBin': '970000',
    'accountNumber': 'SO-TAI-KHOAN-MAU',
  };

  setUp(() {
    permissions = ['booking.view', 'payment.create', 'money.view'];
    picker = FakeBillPicker();
    bills = FakeBillServer();
    methods = [
      method(1, _cash, 'CASH'),
      method(
        2,
        'Chuyển khoản A',
        'BANK_TRANSFER',
        account: 'Tài khoản ngày',
        shift: 'MORNING_AFTERNOON',
      ),
      method(
        3,
        'Chuyển khoản B',
        'BANK_TRANSFER',
        account: 'Tài khoản tối',
        shift: 'EVENING',
      ),
      method(4, 'Công nợ', 'DEBT'),
      method(5, 'Ví đã ngừng', 'E_WALLET', active: false),
    ];
    payments = [];
    keys = {};
    usedRefs = {};
    status = 'IN_STAY';
    balance = 300000;
    now = morning;
    losses = [];
    front = [];
    opened = [];
    saved = null;
    saveFails = readFails = false;
    hold = saveGate = orderGate = methodsGate = replyGate = null;
    orderFails = false;
  });

  http.Response reject(int status, String code, [Object? details]) =>
      jsonResponse({
        'code': code,
        'message': 'Câu máy chủ 77.777 đồng',
        'details': ?details,
      }, status: status);

  void record(int amount, {String by = 'user:nhanvien.mau', String? ref}) {
    payments.add({
      'id': 100 + payments.length,
      'kind': 'PAYMENT',
      'amount': amount,
      'paymentMethodName': _cash,
      'receivedAt': now.toIso8601String(),
      'recordedAt': now.toIso8601String(),
      'recordedBy': by,
      'bankTransactionRef': ref,
    });
    balance -= amount;
    if (ref != null) usedRefs.add(ref.trim().toLowerCase());
  }

  http.Response pay(Map<String, Object?> body) {
    final amount = body['amount']! as int;
    final ref = body['bankTransactionRef'] as String?;
    if (status != 'NEW' && status != 'IN_STAY') {
      return reject(409, 'ORDER_CLOSED');
    }
    if (amount > balance) {
      return reject(409, 'PAYMENT_EXCEEDS_BALANCE', {'balance': balance});
    }
    if (!methods.any(
      (m) => m['id'] == body['paymentMethodId'] && m['active'] == true,
    )) {
      return reject(404, 'NOT_FOUND');
    }
    if (ref != null && usedRefs.contains(ref.trim().toLowerCase())) {
      return reject(409, 'DUPLICATE', {'paymentId': 5, 'orderCode': 88});
    }
    if (body['duplicateConfirmedReason'] == null) {
      for (final p in payments.reversed) {
        final at = DateTime.parse(p['recordedAt']! as String);
        if (p['amount'] == amount &&
            now.difference(at) <= const Duration(minutes: 10)) {
          return reject(409, 'SUSPECTED_DUPLICATE_PAYMENT', {
            'paymentId': p['id'],
            'recordedBy': p['recordedBy'],
            'recordedAt': p['recordedAt'],
          });
        }
      }
    }
    final ids = (body['billFileIds'] as List?)?.cast<String>() ?? const [];
    for (final id in ids) {
      if (!bills.has(id)) return reject(404, 'NOT_FOUND');
      if (bills.expired.contains(id)) return reject(422, 'INVALID');
      if (bills.attached[id] case final use?) {
        return reject(409, 'BILL_ALREADY_ATTACHED', {...use, 'billFileId': id});
      }
    }
    record(amount, ref: ref);
    for (final id in ids) {
      bills.attach(id, orderCode: 1, by: 'user:nhanvien.mau');
    }
    return jsonResponse({'payments': <Object>[], 'balance': null}, status: 201);
  }

  Future<http.Response> onPay(http.Request r) async {
    if (hold case final wait?) await wait.future;
    final loss = losses.isEmpty ? null : losses.removeAt(0);
    if (loss == _Loss.request) throw http.ClientException('mất mạng');
    if (front.isNotEmpty) return front.removeAt(0);
    final key = r.headers['Idempotency-Key']!;
    final http.Response reply;
    if (keys[key] case (final old, final kept)?) {
      reply = old == r.body ? kept : reject(422, 'IDEMPOTENCY_KEY_REUSED');
    } else if (!permissions.contains('payment.create')) {
      reply = reject(403, 'FORBIDDEN');
    } else {
      reply = pay(bodyOf(r));
      if (reply.statusCode < 300) keys[key] = (r.body, reply);
    }
    if (loss == _Loss.reply) throw http.ClientException('mất mạng');
    if (replyGate case final wait?) await wait.future;
    return reply;
  }

  PendingPaymentStore newStore() => PendingPaymentStore(
    read: () async => readFails ? throw StateError('kho hỏng') : saved,
    write: (text) async {
      await saveGate?.future;
      if (saveFails) throw StateError('kho hỏng');
      saved = text;
    },
  );

  Future<void> openDetail(
    WidgetTester tester, {
    bool small = false,
    bool on = true,
  }) async {
    if (small) {
      useSmallScreenLargeText(tester);
    } else {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 2400);
      addTearDown(tester.view.reset);
    }
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    server.routes[_path] = (_) async {
      await orderGate?.future;
      if (orderFails) return http.Response('', 500);
      final sees = permissions.contains('money.view');
      return jsonResponse({
        ...detailJson(1),
        'status': status,
        'version': 7,
        'money': sees ? moneyJson(balance: balance) : null,
        'payments': sees ? payments : <Object>[],
      });
    };
    server.routes[_payPath] = onPay;
    server.routes[FakeBillServer.path] = bills.onUpload;
    server.routes[_methodsPath] = (_) async {
      await methodsGate?.future;
      return jsonResponse({'items': methods});
    };
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(
      testApp(
        OrderDetailPage(
          session: server.session,
          repository: HttpOrderRepository(server.api),
          schedules: FakeScheduleRepository()
            ..onFacilities = () => [facility(1), facility(2)],
          code: 1,
          now: () => now,
          edit: (
            bookings: HttpBookingRepository(server.api),
            rooms: HttpRoomSearchRepository(server.api),
            services: HttpServiceRepository(server.api),
            payments: on
                ? (
                    repository: HttpPaymentRepository(server.api),
                    pending: newStore(),
                    bills: HttpBillRepository(server.api),
                    picker: picker,
                  )
                : null,
            openOrder: (_, code) => opened.add(code),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Finder inDialog(String text) =>
      find.descendant(of: _dialog, matching: find.textContaining(text));
  Finder onPage(String text) =>
      find.descendant(of: _page, matching: find.textContaining(text));

  Future<void> tap(WidgetTester tester, String label) async {
    final target = button(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String label) async {
    final field = find.byType(ChoiceField);
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String label, String text) async {
    final field = find.widgetWithText(TextField, label).last;
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool small = false}) async {
    await openDetail(tester, small: small);
    await tap(tester, _take);
    expect(_page, findsOneWidget);
  }

  Future<void> fill(
    WidgetTester tester, {
    String amount = '100000',
    String by = _cash,
  }) async {
    await type(tester, 'Số tiền khách trả', amount);
    await choose(tester, by);
  }

  List<http.Request> posts() => server.to(_payPath);
  String keyOf(http.Request r) => r.headers['Idempotency-Key']!;
  List<Object?> amounts() => [for (final p in payments) p['amount']];

  Future<void> hideAndResume(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Bỏ');
    expect(_page, findsNothing);
  }

  group('nút Thu tiền', () {
    testWidgets('công tắc tắt: không nút, không đọc kho, không gọi máy chủ', (
      tester,
    ) async {
      readFails = true;
      await openDetail(tester, on: false);
      expect(button(_take), findsNothing);
      expect(find.textContaining('dấu nhắc'), findsNothing);
      expect(server.to(_methodsPath), isEmpty);
    });
    for (final (value, shown) in [
      ('NEW', true),
      ('IN_STAY', true),
      ('COMPLETED', false),
      ('CANCELLED', false),
      ('NO_SHOW', false),
    ]) {
      testWidgets('$value: ${shown ? 'có' : 'không'}', (tester) async {
        status = value;
        await openDetail(tester);
        expect(button(_take), shown ? findsOneWidget : findsNothing);
      });
    }
    for (final missing in ['payment.create', 'money.view']) {
      testWidgets('thiếu $missing: không có nút', (tester) async {
        permissions.remove(missing);
        await openDetail(tester);
        expect(button(_take), findsNothing);
      });
    }
    for (final value in [0, -50000]) {
      testWidgets('Còn lại $value: không có nút', (tester) async {
        balance = value;
        await openDetail(tester);
        expect(button(_take), findsNothing);
      });
    }
    testWidgets('vừa có người thu hết: bấm thì báo, không mở màn', (
      tester,
    ) async {
      await openDetail(tester);
      balance = 0;
      await tap(tester, _take);
      expect(_page, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
    });
  });

  group('nhập và ghi', () {
    testWidgets('gửi đúng số đã xem; ghi xong đọc lại đơn', (tester) async {
      await open(tester);
      await choose(tester, _bankDay);
      await tap(tester, 'Thu hết phần còn lại');
      await type(tester, 'Mã giao dịch', ' FT-MAU-1 ');
      await type(tester, 'Ghi chú', 'Khách trả ở quầy');
      await tap(tester, _review);
      expect(inDialog('Thu 300.000 đ'), findsOneWidget);
      expect(inDialog(_bankDay), findsOneWidget);
      expect(inDialog('Còn lại sau khi lưu 0 đ'), findsOneWidget);
      expect(inDialog('Chưa có ảnh bill'), findsOneWidget);
      expect(posts(), isEmpty);
      await tap(tester, _write);
      expect(bodyOf(posts().single), {
        'amount': 300000,
        'paymentMethodId': 2,
        'bankTransactionRef': 'FT-MAU-1',
        'note': 'Khách trả ở quầy',
      });
      expect(_page, findsNothing);
      expect(find.text('Đã ghi khoản thu vào đơn 1'), findsOneWidget);
      expect(button(_take), findsNothing);
      expect(saved, isNull);
    });

    testWidgets('bấm đúp Ghi đã thu: một lệnh', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tester.tap(button(_write));
      await tester.tap(button(_write));
      await tester.pumpAndSettle();
      expect(posts(), hasLength(1));
      expect(amounts(), [100000]);
    });

    testWidgets('kiểm ô: trống, 0, quá Còn lại, mã và ghi chú dài', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, _review);
      expect(onPage('Hãy nhập số tiền'), findsOneWidget);
      expect(onPage('Hãy chọn phương thức'), findsOneWidget);
      await fill(tester, amount: '0', by: _bankDay);
      expect(onPage('Hãy nhập số tiền'), findsOneWidget);
      await type(tester, 'Số tiền khách trả', '300001');
      expect(onPage('Nhiều hơn Còn lại'), findsOneWidget);
      await type(tester, 'Số tiền khách trả', '300000');
      await type(tester, 'Mã giao dịch', 'x' * 101);
      await type(tester, 'Ghi chú', 'x' * 501);
      await tap(tester, _review);
      expect(onPage('tối đa 100'), findsOneWidget);
      expect(onPage('tối đa 500'), findsOneWidget);
      expect(_dialog, findsNothing);
    });

    testWidgets(
      'phương thức: không Công nợ, ngừng dùng; không lộ số tài khoản',
      (tester) async {
        final logs = <String>[];
        final old = debugPrint;
        debugPrint = (text, {wrapWidth}) => logs.add(text ?? '');
        await open(tester);
        await tester.tap(find.byType(ChoiceField));
        await tester.pumpAndSettle();
        expect(find.text(_cash), findsWidgets);
        expect(find.textContaining('Công nợ'), findsNothing);
        expect(find.textContaining('Ví đã ngừng'), findsNothing);
        expect(find.textContaining('SO-TAI-KHOAN-MAU'), findsNothing);
        expect(find.textContaining('970000'), findsNothing);
        await tester.tap(find.text(_bankDay).last);
        await tester.pumpAndSettle();
        expect(find.textContaining('SO-TAI-KHOAN-MAU'), findsNothing);
        debugPrint = old;
        expect(logs.join(), isNot(contains('SO-TAI-KHOAN-MAU')));
      },
    );

    testWidgets('đổi sang tiền mặt thì không gửi mã đã gõ (P7)', (
      tester,
    ) async {
      await open(tester);
      await fill(tester, by: _bankDay);
      await type(tester, 'Mã giao dịch', 'FT-MAU-1');
      await choose(tester, _cash);
      await tap(tester, _review);
      await tap(tester, _write);
      expect(bodyOf(posts().single), {'amount': 100000, 'paymentMethodId': 1});
    });

    testWidgets('mã giao dịch đã dùng: nêu đơn, mở được đơn đó (P7)', (
      tester,
    ) async {
      usedRefs.add('ft-mau-1');
      await open(tester);
      await fill(tester, by: _bankDay);
      await type(tester, 'Mã giao dịch', ' Ft-Mau-1');
      await tap(tester, _review);
      await tap(tester, _write);
      expect(inDialog('đã ghi ở đơn 88'), findsOneWidget);
      expect(inDialog('77.777'), findsNothing);
      await tap(tester, 'Mở đơn 88');
      expect(opened, [88]);
      expect(payments, isEmpty);
      expect(saved, isNull);
    });

    testWidgets('người khác thu khi đang nhập: dừng, giữ số đã gõ', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      record(50000, by: 'user:nguoi.khac');
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('thay đổi về tiền'), findsOneWidget);
      expect(onPage('Còn lại: 250.000 đ'), findsOneWidget);
      expect(find.text('100.000'), findsOneWidget);
      await tap(tester, _review);
      expect(_dialog, findsOneWidget);
    });

    testWidgets('người khác thu khi hộp đang mở: không gửi (P5)', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      record(50000, by: 'user:nguoi.khac');
      await tap(tester, _write);
      expect(posts(), isEmpty);
      expect(_dialog, findsNothing);
      expect(onPage('Còn lại: 250.000 đ'), findsOneWidget);
      expect(saved, isNull);
    });

    testWidgets('phương thức vừa ngừng dùng: bỏ chọn và nói', (tester) async {
      await open(tester);
      await fill(tester);
      methods[0]['active'] = false;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('vừa ngừng dùng'), findsOneWidget);
    });

    testWidgets('tài khoản nhận vừa đổi khi hộp đang mở: gỡ hộp', (
      tester,
    ) async {
      await open(tester);
      await fill(tester, by: _bankDay);
      await tap(tester, _review);
      methods[1]['receivingAccountName'] = 'Tài khoản mới';
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('vừa được sửa'), findsOneWidget);
    });

    testWidgets('mọi câu từ chối không lộ số tiền của máy chủ (P10)', (
      tester,
    ) async {
      await open(tester);
      for (final (code, name) in [
        (409, 'ORDER_CLOSED'),
        (409, 'PAYMENT_EXCEEDS_BALANCE'),
        (404, 'NOT_FOUND'),
        (422, 'INVALID'),
        (400, 'VALIDATION_FAILED'),
      ]) {
        await fill(tester);
        await tap(tester, _review);
        front = [reject(code, name)];
        await tap(tester, _write);
        expect(inDialog('Chưa ghi khoản nào'), findsOneWidget, reason: name);
        expect(inDialog('77.777'), findsNothing, reason: name);
        await tap(tester, 'Đóng');
        // Rõ là chưa ghi: sửa lại được, dấu nhắc đã xoá
        expect(button(_review), findsOneWidget, reason: name);
        expect(saved, isNull, reason: name);
      }
      expect({for (final r in posts()) keyOf(r)}, hasLength(5));
    });
  });

  group('ca của tài khoản nhận (P8)', () {
    for (final (hour, minute, shift) in [
      (5, 59, PaymentShift.night),
      (6, 0, PaymentShift.day),
      (16, 59, PaymentShift.day),
      (17, 0, PaymentShift.evening),
      (22, 59, PaymentShift.evening),
      (23, 0, PaymentShift.night),
      (0, 0, PaymentShift.night),
    ]) {
      test('$hour:$minute là ${shift.label}', () {
        // Giờ Việt Nam là UTC+7
        final at = DateTime.utc(
          2026,
          12,
          23,
          hour,
          minute,
        ).subtract(const Duration(hours: 7));
        expect(PaymentShift.at(at), shift);
      });
    }

    testWidgets('sai ca: nhắc, chỉ đổi khi bấm', (tester) async {
      await open(tester);
      await choose(tester, _bankNight);
      expect(onPage('tài khoản nhận là $_bankDay'), findsOneWidget);
      expect(find.text(_bankNight), findsWidgets);
      await tap(tester, 'Dùng tài khoản này');
      expect(onPage('tài khoản nhận là'), findsNothing);
      expect(tester.widget<ChoiceField>(find.byType(ChoiceField)).selected, 2);
    });

    testWidgets('ca không có tài khoản: nói', (tester) async {
      now = DateTime.utc(2026, 12, 23, 17);
      await open(tester);
      await choose(tester, _bankDay);
      expect(onPage('Chưa có tài khoản nào gắn với ca đêm'), findsOneWidget);
    });
  });

  group('nghi trùng', () {
    Future<void> suspect(WidgetTester tester, {String? by}) async {
      await open(tester);
      record(100000, by: by ?? 'user:nhanvien.mau');
      // Đơn đọc lại đã có khoản đó
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _review);
      await tap(tester, _write);
      expect(inDialog('Khoản 100: 100.000 đ'), findsOneWidget);
    }

    testWidgets('Xem lại đơn: về chi tiết đơn, không ghi', (tester) async {
      await suspect(tester);
      expect(inDialog('ghi bởi bạn'), findsOneWidget);
      expect(inDialog('chính là lần bạn vừa gửi'), findsOneWidget);
      await tap(tester, 'Xem lại đơn');
      expect(_page, findsNothing);
      expect(amounts(), [100000]);
      expect(saved, isNull);
    });

    testWidgets('Vẫn thu thêm: bắt buộc lý do, khoá mới, một khoản (P6)', (
      tester,
    ) async {
      await suspect(tester, by: 'user:nguoi.khac');
      expect(inDialog('ghi bởi nguoi.khac'), findsOneWidget);
      await tap(tester, _anyway);
      await tap(tester, 'Vẫn ghi thu');
      expect(inDialog('Hãy ghi vì sao'), findsOneWidget);
      expect(posts(), hasLength(1));
      await type(tester, 'Lý do', ' Khách trả hai lần ');
      await tap(tester, 'Vẫn ghi thu');
      final [first, second] = posts();
      expect(keyOf(second), isNot(keyOf(first)));
      expect(bodyOf(second), {
        ...bodyOf(first),
        'duplicateConfirmedReason': 'Khách trả hai lần',
      });
      expect(amounts(), [100000, 100000]);
      expect(_page, findsNothing);
    });

    testWidgets('Vẫn thu thêm rồi mất câu trả lời: gửi lại cùng khoá, cùng lý '
        'do', (tester) async {
      await suspect(tester);
      await tap(tester, _anyway);
      await type(tester, 'Lý do', 'Khách trả hai lần');
      losses = [_Loss.reply];
      await tap(tester, 'Vẫn ghi thu');
      await tap(tester, 'Đóng');
      expect(onPage('Khách trả hai lần'), findsOneWidget);
      await tap(tester, _resend);
      await tap(tester, _resend);
      final [_, second, third] = posts();
      expect(keyOf(third), keyOf(second));
      expect(third.body, second.body);
      expect(amounts(), [100000, 100000]);
      expect(_page, findsNothing);
    });
  });

  group('chưa rõ kết quả', () {
    /// Gửi, mất mạng theo [loss], đóng hộp.
    Future<void> lose(
      WidgetTester tester,
      _Loss loss, {
      String amount = '100000',
    }) async {
      await open(tester);
      await fill(tester, amount: amount);
      await tap(tester, _review);
      losses = [loss];
      await tap(tester, _write);
      expect(inDialog('Chưa rõ máy chủ đã ghi hay chưa'), findsOneWidget);
      await tap(tester, 'Đóng');
      expect(onPage('Đang chờ rõ kết quả'), findsOneWidget);
      expect(find.byType(MoneyField), findsNothing);
      expect(saved, contains(keyOf(posts().single)));
    }

    for (final loss in _Loss.values) {
      testWidgets('thu hết, $loss, đóng hộp, Gửi lại: một khoản (P1)', (
        tester,
      ) async {
        await lose(tester, loss, amount: '300000');
        await tap(tester, _resend);
        expect(inDialog('giữ nguyên nội dung'), findsOneWidget);
        await tap(tester, _resend);
        final [first, second] = posts();
        expect(keyOf(second), keyOf(first));
        expect(second.body, first.body);
        expect(amounts(), [300000]);
        expect(balance, 0);
        expect(_page, findsNothing);
        expect(find.text('Đã ghi khoản thu vào đơn 1'), findsOneWidget);
        expect(saved, isNull);
      });
    }

    testWidgets('đã ghi, đơn vừa trả phòng: vẫn gửi lại được (P2)', (
      tester,
    ) async {
      await lose(tester, _Loss.reply, amount: '300000');
      status = 'COMPLETED';
      await hideAndResume(tester);
      expect(button(_resend), findsOneWidget);
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(amounts(), [300000]);
      expect(_page, findsNothing);
      expect(saved, isNull);
    });

    testWidgets('gửi lại bị từ chối: vẫn khoá, vì lần đầu có thể còn trên '
        'đường', (tester) async {
      await lose(tester, _Loss.request);
      record(250000, by: 'user:nguoi.khac');
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(inDialog('còn thiếu ít hơn'), findsOneWidget);
      expect(inDialog('vẫn chưa rõ kết quả'), findsOneWidget);
      expect(inDialog('Chưa ghi khoản nào'), findsNothing);
      await tap(tester, 'Đóng');
      expect(onPage('Đang chờ rõ kết quả'), findsOneWidget);
      expect(button(_review), findsNothing);
      expect(saved, isNotNull);
      expect({for (final r in posts()) keyOf(r)}, hasLength(1));
    });

    for (final (code, name) in [
      (401, 'UNAUTHENTICATED'),
      (403, 'FORBIDDEN'),
      (409, 'IN_PROGRESS'),
      (422, 'IDEMPOTENCY_KEY_REUSED'),
      (429, 'RATE_LIMITED'),
      (500, 'INTERNAL_ERROR'),
      (503, 'BUSY'),
      (404, 'UNKNOWN'),
      (409, 'MA_LA'),
    ]) {
      testWidgets('$code $name không mở khoá nội dung', (tester) async {
        await open(tester);
        await fill(tester);
        await tap(tester, _review);
        // 401 thì app tự làm mới phiên rồi gửi lần nữa
        front = [reject(code, name), if (code == 401) reject(code, name)];
        await tap(tester, _write);
        // Hai mã này hiện câu của máy chủ, câu thật không có số tiền
        if (name != 'IN_PROGRESS' && name != 'BUSY') {
          expect(inDialog('77.777'), findsNothing);
        }
        await tap(tester, 'Đóng');
        expect(onPage('Đang chờ rõ kết quả'), findsOneWidget);
        expect(saved, isNotNull);
        await tap(tester, _resend);
        await tap(tester, _resend);
        expect({for (final r in posts()) keyOf(r)}, hasLength(1));
        expect({for (final r in posts()) r.body}, hasLength(1));
        expect(amounts(), [100000]);
      });
    }

    testWidgets('phương thức ngừng dùng khi còn lửng: câu báo vẫn ở lại', (
      tester,
    ) async {
      await lose(tester, _Loss.reply);
      methods[0]['active'] = false;
      await hideAndResume(tester);
      expect(onPage('Lần gửi vừa rồi chưa rõ kết quả'), findsOneWidget);
      expect(onPage('ngừng dùng'), findsNothing);
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(amounts(), [100000]);
    });

    testWidgets('ghi thêm bị từ chối mà lần đầu còn lửng: quay về lần đầu', (
      tester,
    ) async {
      await lose(tester, _Loss.request);
      final first = keyOf(posts().single);
      record(100000, by: 'user:nguoi.khac');
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(inDialog('lần đầu vẫn chưa rõ kết quả'), findsOneWidget);
      await tap(tester, _anyway);
      await type(tester, 'Lý do', 'Khách trả hai lần');
      front = [reject(404, 'NOT_FOUND')];
      await tap(tester, 'Vẫn ghi thu');
      expect(inDialog('hưa ghi khoản nào'), findsNothing);
      await tap(tester, 'Đóng');
      expect(onPage('Đang chờ rõ kết quả'), findsOneWidget);
      expect(onPage('Khách trả hai lần'), findsNothing);
      await tap(tester, _resend);
      front = [reject(409, 'IN_PROGRESS')];
      await tap(tester, _resend);
      expect(keyOf(posts().last), first);
    });

    testWidgets('gửi lại gặp nghi trùng, không tải được đơn: lần đầu chưa rõ', (
      tester,
    ) async {
      await lose(tester, _Loss.request);
      record(100000, by: 'user:nguoi.khac');
      await tap(tester, _resend);
      orderFails = true;
      await tap(tester, _resend);
      expect(_dialog, findsNothing);
      expect(onPage('lần đầu vẫn chưa rõ kết quả'), findsOneWidget);
      expect(button(_resend), findsOneWidget);
    });

    testWidgets('phương thức vừa sửa: gỡ cả hộp Vẫn thu thêm', (tester) async {
      await lose(tester, _Loss.request);
      record(100000, by: 'user:nguoi.khac');
      await tap(tester, _resend);
      await tap(tester, _resend);
      await tap(tester, _anyway);
      expect(_dialog, findsOneWidget);
      methods[0]['receivingAccountName'] = 'Tài khoản mới';
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('Đang chờ rõ kết quả'), findsOneWidget);
      expect(posts(), hasLength(2));

      await tap(tester, _resend);
      await tap(tester, _resend);
      await tap(tester, _anyway);
      expect(inDialog('Tài khoản mới'), findsOneWidget);
      await tap(tester, 'Sửa lại');
      methods[0]['active'] = false;
      await tap(tester, _resend);
      front = [
        reject(409, 'SUSPECTED_DUPLICATE_PAYMENT', {
          'paymentId': 100,
          'recordedBy': 'user:nguoi.khac',
          'recordedAt': now.toIso8601String(),
        }),
      ];
      await tap(tester, _resend);
      await tap(tester, _anyway);
      expect(_dialog, findsNothing);
      expect(onPage('vừa ngừng dùng nên chưa thu thêm'), findsOneWidget);
      expect(button(_resend), findsOneWidget);
    });

    testWidgets(
      'lần đầu được ghi trong lúc tải đơn sau nghi trùng: báo đã ghi',
      (tester) async {
        await open(tester);
        await fill(tester);
        await tap(tester, _review);
        final first = hold = Completer<void>();
        await tester.tap(button(_write));
        await tester.pump();
        await tester.pump();
        permissions.add('booking.update');
        await hideAndResume(tester);
        hold = null;
        front = [
          reject(409, 'SUSPECTED_DUPLICATE_PAYMENT', {
            'paymentId': 100,
            'recordedBy': 'user:nhanvien.mau',
            'recordedAt': now.toIso8601String(),
          }),
        ];
        await tap(tester, _resend);
        final reload = orderGate = Completer<void>();
        await tap(tester, _resend);
        expect(posts(), hasLength(2));
        first.complete();
        await tester.pumpAndSettle();
        reload.complete();
        await tester.pumpAndSettle();
        expect(_dialog, findsNothing);
        expect(_page, findsNothing);
        expect(find.text('Đã ghi khoản thu vào đơn 1'), findsOneWidget);
        expect(amounts(), [100000]);
      },
    );

    testWidgets('lần đầu được ghi khi vừa bấm Vẫn thu thêm: không ghi thêm', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      final first = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      await tester.pump();
      permissions.add('booking.update');
      await hideAndResume(tester);
      hold = null;
      front = [
        reject(409, 'SUSPECTED_DUPLICATE_PAYMENT', {
          'paymentId': 100,
          'recordedBy': 'user:nhanvien.mau',
          'recordedAt': now.toIso8601String(),
        }),
      ];
      await tap(tester, _resend);
      await tap(tester, _resend);
      final reload = methodsGate = Completer<void>();
      await tap(tester, _anyway);
      first.complete();
      await tester.pumpAndSettle();
      expect(amounts(), [100000]);
      reload.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(_page, findsNothing);
      expect(find.text('Đã ghi khoản thu vào đơn 1'), findsOneWidget);
      expect(posts(), hasLength(2));
    });

    // Lần đầu đã vào đơn mà câu trả lời còn trên đường, hộp ghi thêm đang mở
    Future<Completer<void>> anywayWhileFirstRecorded(
      WidgetTester tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      final first = replyGate = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      await tester.pump();
      expect(amounts(), [100000]);
      permissions.add('booking.update');
      await hideAndResume(tester);
      replyGate = null;
      front = [
        reject(409, 'SUSPECTED_DUPLICATE_PAYMENT', {
          'paymentId': 99,
          'recordedBy': 'user:nguoi.khac',
          'recordedAt': now.toIso8601String(),
        }),
      ];
      await tap(tester, _resend);
      await tap(tester, _resend);
      await tap(tester, _anyway);
      await type(tester, 'Lý do', 'Khách trả hai lần');
      return first;
    }

    testWidgets('hộp Vẫn thu thêm đang mở, lần đầu báo đã ghi: gỡ hộp', (
      tester,
    ) async {
      final first = await anywayWhileFirstRecorded(tester);
      first.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(_page, findsNothing);
      expect(find.text('Đã ghi khoản thu vào đơn 1'), findsOneWidget);
      expect(posts(), hasLength(2));
      expect(amounts(), [100000]);
    });

    testWidgets('bấm ghi thêm đúng lúc lần đầu báo đã ghi: không gửi', (
      tester,
    ) async {
      final first = await anywayWhileFirstRecorded(tester);
      final reload = orderGate = Completer<void>();
      await tester.tap(button('Vẫn ghi thu'));
      await tester.pump();
      await tester.pump();
      // Lệnh xoá dấu của lần đầu còn chậm nên hộp chưa bị gỡ
      final store = saveGate = Completer<void>();
      first.complete();
      await tester.pump();
      reload.complete();
      await tester.pump();
      await tester.pump();
      store.complete();
      await tester.pumpAndSettle();
      expect(posts(), hasLength(2));
      expect(amounts(), [100000]);
    });

    testWidgets(
      'khoản kia bị huỷ, lần đầu được ghi, Còn lại như cũ: không gửi',
      (tester) async {
        await lose(tester, _Loss.request);
        record(100000, by: 'user:nguoi.khac');
        await tap(tester, _resend);
        await tap(tester, _resend);
        await tap(tester, _anyway);
        await type(tester, 'Lý do', 'Khách trả hai lần');
        final before = balance;
        balance += 100000;
        record(100000);
        expect(balance, before);
        await tap(tester, 'Vẫn ghi thu');
        expect(posts(), hasLength(2));
        expect(button(_resend), findsOneWidget);
      },
    );

    testWidgets('ghi thêm về muộn, lần đầu còn lửng: vẫn nhắc lần đầu', (
      tester,
    ) async {
      await lose(tester, _Loss.request);
      record(100000, by: 'user:nguoi.khac');
      await tap(tester, _resend);
      await tap(tester, _resend);
      await tap(tester, _anyway);
      await type(tester, 'Lý do', 'Khách trả hai lần');
      final gate = hold = Completer<void>();
      await tester.tap(button('Vẫn ghi thu'));
      await tester.pump();
      await tester.pump();
      permissions.add('booking.update');
      await hideAndResume(tester);
      gate.complete();
      await tester.pumpAndSettle();
      expect(amounts(), [100000, 100000]);
      expect(onPage('Lần gửi trước đã được ghi'), findsOneWidget);
      expect(onPage('Lần ghi thu của bạn'), findsOneWidget);
    });

    testWidgets('rời màn: câu nhắc hiện ngay, không chờ tải đơn', (
      tester,
    ) async {
      await lose(tester, _Loss.reply);
      final gate = orderGate = Completer<void>();
      await leave(tester);
      expect(find.textContaining('Lần ghi thu của bạn'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Lần ghi thu của bạn'), findsOneWidget);
    });

    testWidgets('gửi lại gặp nghi trùng: vẫn hỏi, vẫn giữ dấu nhắc lần đầu', (
      tester,
    ) async {
      await lose(tester, _Loss.request);
      record(100000, by: 'user:nguoi.khac');
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(inDialog('Khoản 100'), findsOneWidget);
      await tap(tester, _anyway);
      await type(tester, 'Lý do', 'Khách trả hai lần');
      await tap(tester, 'Vẫn ghi thu');
      expect(amounts(), [100000, 100000]);
      expect(_page, findsNothing);
      expect(saved, contains(keyOf(posts().first)));
    });

    testWidgets('rời màn, thu lại khác số tiền: có câu nhắc (P3)', (
      tester,
    ) async {
      await lose(tester, _Loss.reply);
      await leave(tester);
      expect(
        find.textContaining('Lần ghi thu của bạn lúc 10:00 23/12/2026'),
        findsOneWidget,
      );
      await tap(tester, _take);
      expect(onPage('chưa rõ kết quả'), findsOneWidget);
      await fill(tester, amount: '50000');
      await tap(tester, _review);
      expect(inDialog('chưa rõ kết quả'), findsOneWidget);
      expect(posts(), hasLength(1));
    });

    testWidgets(
      'rời màn, thu lại cùng số tiền: hỏi, nói có thể là lần đó (P4)',
      (tester) async {
        await lose(tester, _Loss.reply);
        await leave(tester);
        await tap(tester, _take);
        await fill(tester);
        await tap(tester, _review);
        await tap(tester, _write);
        expect(inDialog('chính là lần bạn vừa gửi'), findsOneWidget);
        expect(amounts(), [100000]);
      },
    );

    testWidgets('app bị tắt giữa lúc gửi: mở lại đơn thì nhắc, không tự gửi', (
      tester,
    ) async {
      await lose(tester, _Loss.request);
      await tester.pumpWidget(const SizedBox());
      await openDetail(tester);
      expect(find.textContaining('Lần ghi thu của bạn'), findsOneWidget);
      expect(posts(), isEmpty);
    });
  });

  group('kho của máy', () {
    testWidgets('lưu dấu nhắc trước khi gửi, không có số tiền, tên khách', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      expect(saved, isNull);
      final gate = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      await tester.pump();
      expect(posts(), hasLength(1));
      expect(saved, contains(keyOf(posts().single)));
      expect(saved, isNot(contains('100000')));
      expect(saved, isNot(contains('Khách')));
      gate.complete();
      await tester.pumpAndSettle();
      expect(saved, isNull);
    });

    testWidgets('không lưu được: không gửi, nói rõ', (tester) async {
      saveFails = true;
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _write);
      expect(inDialog('chưa lưu được dấu nhắc nên chưa gửi'), findsOneWidget);
      expect(posts(), isEmpty);
      await tap(tester, 'Đóng');
      expect(button(_review), findsOneWidget);
    });

    testWidgets('kho lưu xong sau khi đã thôi chờ: không để dấu nhắc giả', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      final gate = saveGate = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump(const Duration(seconds: 6));
      expect(inDialog('chưa lưu được dấu nhắc'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(posts(), isEmpty);
    });

    testWidgets('không đọc được: vẫn mở đơn, nhắc xem mục Thanh toán', (
      tester,
    ) async {
      readFails = true;
      await openDetail(tester);
      expect(find.textContaining('không đọc được dấu nhắc'), findsOneWidget);
    });
  });

  group('quyền và phiên', () {
    testWidgets('mất quyền xem tiền khi hộp đang mở: không còn số tiền nào', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      permissions.remove('money.view');
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('Không thu tiền cho đơn này được nữa'), findsOneWidget);
      expect(find.textContaining('.000'), findsNothing);
    });

    testWidgets('mất quyền ngay lúc bấm ghi: không gửi, không để dấu nhắc', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      permissions.remove('payment.create');
      await tap(tester, _write);
      expect(posts(), isEmpty);
      expect(saved, isNull);
      expect(onPage('Không thu tiền cho đơn này được nữa'), findsOneWidget);
    });

    testWidgets('mất quyền khi đang gửi, máy chủ đã ghi: nói đã ghi', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      final gate = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      await tester.pump();
      expect(posts(), hasLength(1));
      permissions.add('booking.update');
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('Đang chờ rõ kết quả'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(onPage('Lần gửi trước đã được ghi'), findsOneWidget);
      expect(amounts(), [100000]);
      expect(saved, isNull);
    });

    testWidgets('hộp bị gỡ khi kho còn chậm, hộp khác đang mở: không gửi', (
      tester,
    ) async {
      await open(tester);
      await fill(tester, by: _bankDay);
      await tap(tester, _review);
      final gate = saveGate = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      methods[1]['receivingAccountName'] = 'Tài khoản mới';
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      saveGate = null;
      await tap(tester, _review);
      expect(_dialog, findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(posts(), isEmpty);
      expect(_dialog, findsOneWidget);
      expect(saved, isNull);
      await tap(tester, _write);
      expect(posts(), hasLength(1));
      expect(amounts(), [100000]);
    });

    testWidgets('lần đầu bị từ chối rõ khi hộp gửi lại đang mở: không gửi', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      final gate = hold = Completer<void>();
      front = [reject(409, 'PAYMENT_EXCEEDS_BALANCE')];
      await tester.tap(button(_write));
      await tester.pump();
      await tester.pump();
      permissions.add('booking.update');
      await hideAndResume(tester);
      await tap(tester, _resend);
      gate.complete();
      await tester.pumpAndSettle();
      await tap(tester, _resend);
      expect(inDialog('không nhận lần gửi trước'), findsOneWidget);
      expect(posts(), hasLength(1));
      await tap(tester, 'Đóng');
      expect(button(_review), findsOneWidget);
    });

    testWidgets('hết phiên: không còn màn, hộp; dấu nhắc còn', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      final gate = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      await tester.pump();
      await tester.runAsync(server.session.logout);
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('100.000'), findsNothing);
      expect(saved, isNotNull);
    });
  });

  group('ảnh bill', () {
    Finder photo(int i) => find.textContaining('Ảnh $i: ');
    String stateOf(WidgetTester tester, int i) =>
        tester.widget<Text>(photo(i)).data!.split(': ').last;
    bool canReview(WidgetTester tester) =>
        tester.widget<FilledButton>(button(_review)).onPressed != null;

    Future<void> gallery(WidgetTester tester, List<Uint8List> images) async {
      picker.next = [images];
      await tap(tester, 'Chọn ảnh');
    }

    /// Có hẹn giờ hoặc việc đang treo thì không dùng được pumpAndSettle.
    Future<void> press(WidgetTester tester, String label) async {
      await tester.ensureVisible(button(label).last);
      await tester.pump();
      await tester.tap(button(label).last);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('chọn, tải, ghi: gửi mã ảnh đúng thứ tự, nguyên byte (T2)', (
      tester,
    ) async {
      await open(tester);
      expect(onPage('Chọn ảnh trước khi ghi'), findsOneWidget);
      await fill(tester, by: _bankDay);
      final images = [jpeg(1), png(2), webp(3)];
      await gallery(tester, images);
      expect(picker.limits, [10]);
      expect(bills.uploads, images);
      expect(bills.types, ['image/jpeg', 'image/png', 'image/webp']);
      expect(
        [for (var i = 1; i < 4; i++) stateOf(tester, i)],
        ['đã tải xong', 'đã tải xong', 'đã tải xong'],
      );
      await tap(tester, _review);
      expect(inDialog('Kèm 3 ảnh bill'), findsOneWidget);
      expect(inDialog('Chưa có ảnh bill'), findsNothing);
      await tap(tester, _write);
      expect(bodyOf(posts().single)['billFileIds'], ['b1', 'b2', 'b3']);
      expect(_page, findsNothing);
      expect(PaintingBinding.instance.imageCache.currentSize, 0);
    });

    testWidgets('chụp ảnh; chọn hai lần thì chỉ xin số còn thiếu', (
      tester,
    ) async {
      await open(tester);
      picker.next = [
        [jpeg(1)],
      ];
      await tap(tester, 'Chụp ảnh');
      expect(picker.limits, [null]);
      await gallery(tester, [for (var i = 2; i <= 10; i++) jpeg(i)]);
      expect(picker.limits, [null, 9]);
      expect(photo(10), findsOneWidget);
      expect(onPage('Đã đủ 10 ảnh'), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(button('Chụp ảnh')).onPressed,
        isNull,
      );
    });

    testWidgets('cùng byte chỉ giữ một, tải một lần (B1)', (tester) async {
      await open(tester);
      await gallery(tester, [jpeg(1), jpeg(1)]);
      expect(photo(1), findsOneWidget);
      expect(photo(2), findsNothing);
      expect(onPage('1 ảnh đã chọn rồi'), findsOneWidget);
      expect(bills.uploads, hasLength(1));
    });

    testWidgets('HEIC đội tên jpg, quá 10 MB, không đọc được: không tải, nói '
        'rõ (B10)', (tester) async {
      await open(tester);
      picker
        ..tooLarge = 1
        ..unreadable = 2;
      await gallery(tester, [heic, Uint8List(0)]);
      expect(bills.uploads, isEmpty);
      expect(photo(1), findsNothing);
      expect(onPage('1 ảnh quá 10 MB'), findsOneWidget);
      expect(onPage('2 ảnh không phải JPEG, PNG, WebP'), findsOneWidget);
      expect(onPage('2 ảnh không đọc được'), findsOneWidget);
      expect(canReview(tester), isTrue);
    });

    testWidgets('ảnh đã dùng ở đơn khác: chặn tới khi bỏ (B2)', (tester) async {
      bills.keep(jpeg(1), 'cu');
      bills.attach('cu', orderCode: 88, by: 'user:nguoi.khac');
      await open(tester);
      await fill(tester);
      await gallery(tester, [jpeg(1)]);
      expect(stateOf(tester, 1), 'đã dùng');
      expect(onPage('đã dùng cho đơn 88'), findsOneWidget);
      expect(canReview(tester), isFalse);
      await tap(tester, 'Bỏ');
      expect(photo(1), findsNothing);
      expect(canReview(tester), isTrue);
    });

    for (final (by, mine) in [
      ('user:nhanvien.mau', true),
      ('user:nguoi.khac', false),
    ]) {
      testWidgets('ảnh đã gắn ở chính đơn này, $by ghi (B2)', (tester) async {
        bills.keep(jpeg(1), 'cu');
        bills.attach('cu', orderCode: 1, by: by);
        await open(tester);
        await gallery(tester, [jpeg(1)]);
        expect(onPage('một khoản của chính đơn này'), findsOneWidget);
        expect(
          onPage('có thể chính là lần bạn vừa gửi'),
          mine ? findsOneWidget : findsNothing,
        );
        expect(canReview(tester), isFalse);
      });
    }

    testWidgets('ảnh bị người khác gắn sau khi tải: không ghi, đánh dấu đúng '
        'ảnh, sửa được (B2)', (tester) async {
      await open(tester);
      await fill(tester);
      await gallery(tester, [jpeg(1), jpeg(2)]);
      bills.attach('b2', orderCode: 88, by: 'user:nguoi.khac');
      await tap(tester, _review);
      await tap(tester, _write);
      expect(inDialog('đã gắn vào một khoản của đơn 88'), findsOneWidget);
      expect(inDialog('cùng một lần chuyển tiền'), findsOneWidget);
      expect(payments, isEmpty);
      await tap(tester, 'Mở đơn 88');
      expect(opened, [88]);
      expect(stateOf(tester, 1), 'đã tải xong');
      expect(stateOf(tester, 2), 'đã dùng');
      expect(canReview(tester), isFalse);
      expect(onPage('Đang chờ rõ kết quả'), findsNothing);
      expect(saved, isNull);
    });

    for (final loss in _Loss.values) {
      testWidgets('mất mạng ($loss) rồi gửi lại: một khoản, đủ ảnh, thân giống '
          'từng byte (B3)', (tester) async {
        await open(tester);
        await fill(tester, by: _bankDay);
        await gallery(tester, [jpeg(1), jpeg(2)]);
        losses = [loss];
        await tap(tester, _review);
        await tap(tester, _write);
        await tap(tester, 'Đóng');
        expect(onPage('Kèm 2 ảnh bill'), findsOneWidget);
        expect(photo(2), findsOneWidget);
        expect(button('Bỏ'), findsNothing);
        expect(button('Chọn ảnh'), findsNothing);
        await tap(tester, _resend);
        await tap(tester, _resend);
        expect(posts(), hasLength(2));
        expect(posts().first.bodyBytes, posts().last.bodyBytes);
        expect(keyOf(posts().first), keyOf(posts().last));
        expect(amounts(), [100000]);
        expect(bills.attached.keys, ['b1', 'b2']);
        expect(bills.uploads, hasLength(2));
        expect(_page, findsNothing);
      });
    }

    testWidgets('gửi lại khi ảnh vừa quá 24 giờ: tải lại, vẫn mã cũ, khoá cũ', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await gallery(tester, [jpeg(1)]);
      losses = [_Loss.request];
      await tap(tester, _review);
      await tap(tester, _write);
      await tap(tester, 'Đóng');
      bills.expired.add('b1');
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(payments, isEmpty);
      expect(bills.uploads, hasLength(2));
      await tap(tester, 'Đóng');
      await tap(tester, _resend);
      await tap(tester, _resend);
      expect(amounts(), [100000]);
      expect({for (final r in posts()) r.body}, hasLength(1));
      expect({for (final r in posts()) keyOf(r)}, hasLength(1));
    });

    testWidgets('ảnh quá 24 giờ, chưa có gì lửng: tự tải lại rồi ghi được', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await gallery(tester, [jpeg(1)]);
      bills.expired.add('b1');
      await tap(tester, _review);
      await tap(tester, _write);
      expect(inDialog('Chưa ghi khoản nào'), findsOneWidget);
      await tap(tester, 'Đóng');
      expect(stateOf(tester, 1), 'đã tải xong');
      await tap(tester, _review);
      await tap(tester, _write);
      expect(amounts(), [100000]);
    });

    testWidgets('10 ảnh, ảnh thứ 6 mất mạng: thử lại đúng ảnh đó (B4)', (
      tester,
    ) async {
      bills.front = [for (var i = 0; i < 5; i++) null, 0];
      await open(tester);
      await gallery(tester, [for (var i = 1; i <= 10; i++) jpeg(i)]);
      expect(bills.uploads, hasLength(10));
      expect(stateOf(tester, 6), 'chưa tải được');
      expect(stateOf(tester, 7), 'đã tải xong');
      expect(onPage('kiểm tra mạng'), findsOneWidget);
      expect(canReview(tester), isFalse);
      await tap(tester, 'Thử lại');
      expect(bills.uploads, hasLength(11));
      expect(bills.uploads.last, jpeg(6));
      expect(stateOf(tester, 6), 'đã tải xong');
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _write);
      final ids = bodyOf(posts().single)['billFileIds']! as List;
      expect(ids, hasLength(10));
      expect(bills.imageOf(ids[5] as String), jpeg(6));
    });

    for (final status in [413, 415]) {
      testWidgets('máy chủ trả $status: chỉ bỏ được, không Thử lại', (
        tester,
      ) async {
        bills.front = [status];
        await open(tester);
        await gallery(tester, [jpeg(1)]);
        expect(stateOf(tester, 1), 'chưa tải được');
        expect(button('Thử lại'), findsNothing);
        expect(button('Bỏ'), findsOneWidget);
        expect(canReview(tester), isFalse);
      });
    }

    testWidgets('429 giữa dãy: dừng đúng giờ máy chủ báo rồi đi tiếp (B5)', (
      tester,
    ) async {
      bills.front = [null, 429];
      await open(tester);
      await gallery(tester, [jpeg(1), jpeg(2), jpeg(3)]);
      expect(bills.uploads, hasLength(2));
      expect(onPage('Đợi tối đa 30 giây'), findsOneWidget);
      expect(stateOf(tester, 2), 'chờ tải');
      expect(canReview(tester), isFalse);
      await tester.pump(const Duration(seconds: 29));
      expect(bills.uploads, hasLength(2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(bills.uploads, hasLength(4));
      expect(stateOf(tester, 3), 'đã tải xong');
      expect(canReview(tester), isTrue);
    });

    testWidgets('bỏ ảnh khi đang tải: câu trả lời về muộn không tính (B6)', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      final gate = bills.gate = Completer<void>();
      picker.next = [
        [jpeg(1), jpeg(2)],
      ];
      await press(tester, 'Chọn ảnh');
      expect(stateOf(tester, 1), 'đang tải…');
      expect(canReview(tester), isFalse);
      await tester.ensureVisible(button('Bỏ').first);
      await tester.tap(button('Bỏ').first);
      gate.complete();
      await tester.pumpAndSettle();
      expect(photo(2), findsNothing);
      await tap(tester, _review);
      await tap(tester, _write);
      expect(bodyOf(posts().single)['billFileIds'], ['b2']);
    });

    testWidgets('rời màn khi đang tải: hỏi, thôi tải, không lỗi (B6)', (
      tester,
    ) async {
      await open(tester);
      final gate = bills.gate = Completer<void>();
      picker.next = [
        [jpeg(1), jpeg(2)],
      ];
      await press(tester, 'Chọn ảnh');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Bỏ khoản thu đang nhập?'), findsOneWidget);
      await tester.tap(button('Bỏ').last);
      await tester.pumpAndSettle();
      expect(_page, findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(bills.uploads, hasLength(1));
      expect(PaintingBinding.instance.imageCache.currentSize, 0);
    });

    testWidgets('thôi chụp, bị từ chối máy ảnh: vẫn thu được (B7)', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, 'Chụp ảnh');
      expect(photo(1), findsNothing);
      picker.error = const BillPickException('Chưa được dùng máy ảnh mẫu');
      await tap(tester, 'Chụp ảnh');
      expect(onPage('Chưa được dùng máy ảnh mẫu'), findsOneWidget);
      await tap(tester, _review);
      await tap(tester, _write);
      expect(amounts(), [100000]);
    });

    testWidgets('Vẫn thu thêm với cùng ảnh: không ghi (B9)', (tester) async {
      record(100000);
      await open(tester);
      await fill(tester);
      await gallery(tester, [jpeg(1)]);
      bills.attach('b1', orderCode: 1, by: 'user:nhanvien.mau');
      await tap(tester, _review);
      await tap(tester, _write);
      await tap(tester, _anyway);
      await type(tester, 'Lý do', 'Khách trả hai lần');
      await tap(tester, 'Vẫn ghi thu');
      expect(posts(), hasLength(2));
      expect(bodyOf(posts().last)['billFileIds'], ['b1']);
      expect(inDialog('Cùng một ảnh thường là cùng một lần'), findsOneWidget);
      expect(inDialog('bỏ ảnh'), findsNothing);
      expect(payments, hasLength(1));
    });

    testWidgets('mất quyền khi đang chụp: không nhận ảnh (T13)', (
      tester,
    ) async {
      await open(tester);
      final gate = picker.gate = Completer<void>();
      picker.next = [
        [jpeg(1)],
      ];
      await press(tester, 'Chụp ảnh');
      expect(canReview(tester), isFalse);
      permissions.remove('money.view');
      gate.complete();
      await tester.pumpAndSettle();
      expect(photo(1), findsNothing);
      expect(bills.uploads, isEmpty);
    });

    testWidgets('mất quyền khi đã có ảnh: ảnh biến mất, không tải tiếp', (
      tester,
    ) async {
      await open(tester);
      await gallery(tester, [jpeg(1)]);
      permissions.remove('payment.create');
      await hideAndResume(tester);
      await tester.pumpAndSettle();
      expect(photo(1), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(PaintingBinding.instance.imageCache.currentSize, 0);
    });

    testWidgets('ảnh bị bỏ lúc đơn tạm không thu được: thu lại được thì nói', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await gallery(tester, [jpeg(1)]);
      balance = 0;
      await hideAndResume(tester);
      expect(onPage('Không thu tiền cho đơn này được nữa'), findsOneWidget);
      balance = 300000;
      await hideAndResume(tester);
      expect(photo(1), findsNothing);
      expect(onPage('App đã bỏ ảnh bill'), findsOneWidget);
      await tap(tester, 'Chọn ảnh');
      expect(onPage('App đã bỏ ảnh bill'), findsOneWidget);
      await gallery(tester, [jpeg(1)]);
      expect(onPage('App đã bỏ ảnh bill'), findsNothing);
      expect(stateOf(tester, 1), 'đã tải xong');
    });

    testWidgets('không ghi log gì về ảnh', (tester) async {
      final logs = <String>[];
      final old = debugPrint;
      debugPrint = (text, {wrapWidth}) => logs.add(text ?? '');
      bills.front = [500];
      await open(tester);
      await gallery(tester, [jpeg(1), heic]);
      debugPrint = old;
      expect(logs, isEmpty);
    });

    testWidgets('360 dp, chữ 200%: dãy ảnh không tràn (T15)', (tester) async {
      bills.keep(jpeg(2), 'cu');
      bills.attach('cu', orderCode: 1, by: 'user:nhanvien.mau');
      bills.front = [500];
      await open(tester, small: true);
      Future<void> scrollTo(Finder target) => tester.scrollUntilVisible(
        target,
        100,
        scrollable: find
            .descendant(of: _page, matching: find.byType(Scrollable))
            .first,
      );
      await scrollTo(button('Chọn ảnh'));
      await gallery(tester, [jpeg(1), jpeg(2), jpeg(3)]);
      await scrollTo(photo(3));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    });
  });

  testWidgets('360 dp, chữ 200%: không tràn, vẫn thu được', (tester) async {
    await open(tester, small: true);
    await fill(tester, by: _bankNight);
    await tap(tester, _review);
    await tap(tester, _write);
    expect(amounts(), [100000]);
    expect(_page, findsNothing);
  });
}
