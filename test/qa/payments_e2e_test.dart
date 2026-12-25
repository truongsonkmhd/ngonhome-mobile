// QA F015b: ghi khoản thu của một đơn. Chạy cả app thật với máy chủ giả chép
// PaymentController, PaymentService, PaymentLedger, IdempotencyService. Mã đơn,
// tên khách, tài khoản, số tiền đều là giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/payments/data/payment_repository.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _full = {
  ...{permShort, permFull, permBooking, permCreate, permUpdate, permOverride},
  ...{permMoney, permContact, permCheckIn, permCheckOut, permReport},
  ...{permService, permPay},
};

const _take = 'Thu tiền';
const _review = 'Xem lại';
const _write = 'Ghi đã thu';
const _back = 'Sửa lại';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _viewOrder = 'Xem lại đơn';
const _addAnyway = 'Vẫn thu thêm';
const _writeAnyway = 'Vẫn ghi thu';
const _all = 'Thu hết phần còn lại';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _unclear = 'Lần gửi vừa rồi chưa rõ kết quả';
const _waiting = 'Đang chờ rõ kết quả';
const _locked = 'Không thu tiền cho đơn này được nữa';
const _done = 'Đã ghi khoản thu vào đơn';
const _reminder = 'chưa rõ kết quả, có thể đã được ghi';
const _unreadable = 'Máy không đọc được dấu nhắc';

const _guest = 'Khách Mẫu Kín';

/// Đang ở phòng 301, còn thiếu 300.000.
const _code = 601;

/// Mới, chưa nhận phòng, còn thiếu 800.000.
const _new = 602;
const _completed = 603;
const _cancelled = 604;
const _noShow = 605;

/// Đang ở, quá giờ trả hai tiếng, còn thiếu 120.000.
const _late = 606;

const _cashId = 21;
const _dayId = 22;
const _cash = 'Tiền mặt';
const _day = 'CK Sáng (TK Mẫu Sáng)';

/// Số tài khoản, mã ngân hàng của mọi phương thức giả.
final List<Pattern> _accounts = [RegExp('8880001110'), RegExp('99990[1-9]')];

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// Giờ Việt Nam [time] (`HH:mm`) của hôm nay cộng [addDays].
DateTime _at(String time, [int addDays = 0]) =>
    DateTime.parse('${todayInVietnam(addDays)}T$time:00+07:00');

QaServer _server({Set<String> permissions = _full}) =>
    QaServer(users: [_user(1, permissions), _user(2, _full)])
      ..backend = QaBackend.current
      ..rooms = [
        QaRoom(11, '301', 'CLEAN', price: 700000),
        QaRoom(12, '302', 'CLEAN', price: 800000),
        QaRoom(13, '303', 'CLEAN', price: 500000),
        QaRoom(14, '304', 'CLEAN', price: 500000),
      ]
      ..payMethods = [
        QaMethod(_cashId, _cash, 'CASH'),
        for (final (i, name, shift) in [
          (0, 'Sáng', 'MORNING_AFTERNOON'),
          (1, 'Tối', 'EVENING'),
          (2, 'Đêm', 'NIGHT'),
        ])
          QaMethod(
            _dayId + i,
            'CK $name',
            'BANK_TRANSFER',
            account: 'TK Mẫu $name',
            shift: shift,
            bin: '99990${i + 1}',
            accountNumber: '8880001110${i + 1}',
          ),
        QaMethod(
          25,
          'CK đã ngưng',
          'BANK_TRANSFER',
          account: 'TK Mẫu Cũ',
          bin: '999904',
          accountNumber: '88800011104',
          active: false,
        ),
        QaMethod(26, 'Công nợ mẫu', 'DEBT'),
        QaMethod(27, 'Ví mẫu', 'E_WALLET', account: 'Ví Mẫu Một'),
      ]
      ..customers = [QaCustomer(71, _guest, phone: '000 111 2233')]
      ..bookings = [
        QaBooking(
          _code,
          11,
          status: 'IN_STAY',
          checkIn: _at('14:00', -1),
          actualIn: _at('14:05', -1),
          checkOut: _at('12:00', 1),
          guestName: _guest,
          roomCharge: 700000,
          balance: 300000,
          customerId: 71,
        ),
        QaBooking(
          _new,
          12,
          checkIn: _at('14:00', 1),
          checkOut: _at('12:00', 2),
          guestName: 'Khách Mẫu Mới',
          roomCharge: 800000,
          balance: 800000,
        ),
        for (final (code, status) in [
          (_completed, 'COMPLETED'),
          (_cancelled, 'CANCELLED'),
          (_noShow, 'NO_SHOW'),
        ])
          QaBooking(
            code,
            13,
            status: status,
            checkIn: _at('14:00', -3 - code % 10),
            checkOut: _at('12:00', -2 - code % 10),
            roomCharge: 500000,
            balance: 100000,
          ),
        QaBooking(
          _late,
          14,
          status: 'IN_STAY',
          checkIn: _at('14:00', -2),
          actualIn: _at('14:05', -2),
          checkOut: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
          guestName: 'Khách Mẫu Trễ',
          roomCharge: 500000,
          balance: 120000,
        ),
      ];

String _path([int code = _code]) => '/api/orders/$code/payments';

/// Lễ tân thứ hai ghi một khoản từ máy của họ.
void _payByOther(
  QaServer server,
  int amount, {
  int code = _code,
  int method = _cashId,
  String? ref,
}) {
  final (status, json) = server.act(
    server.users.last,
    'POST',
    _path(code),
    body: {
      'amount': amount,
      'paymentMethodId': method,
      'bankTransactionRef': ?ref,
    },
  );
  expect(status, 201, reason: '$json');
}

/// Số tiền các khoản lễ tân 1 đã ghi thật, đơn nào cũng tính.
List<int> _mine(QaServer server) => [
  for (final w in server.payWrites)
    if (w.by == 'letan.1') w.amount,
];

/// Dấu nhắc có sẵn trong máy.
String _mark({
  int user = 1,
  int code = _code,
  Duration ago = const Duration(minutes: 5),
}) => jsonEncode([_markEntry(user, code, ago)]);

Map<String, Object?> _markEntry(int user, int code, Duration ago) => {
  'key': 'khoa-cu-$user-$code',
  'user': user,
  'order': code,
  'at': DateTime.now().toUtc().subtract(ago).toIso8601String(),
};

// ------------------------------------------------------------ Thao tác

final _dialog = find.byType(AlertDialog);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);
Finder _inDialog(String part) =>
    find.descendant(of: _dialog, matching: find.textContaining(part));
Finder _bar(String title) => find.widgetWithText(AppBar, title);
Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));
Finder _field(String label) => find.widgetWithText(TextField, label);
final _amount = _field('Số tiền khách trả');
final _methodField = find.byType(DropdownButton<int>);

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<QaApp> _signIn(
  WidgetTester tester,
  QaServer server, {
  QaPendingPayments? pending,
  Size size = const Size(800, 4000),
}) {
  _screen(tester, size);
  return QaApp.signedIn(
    tester,
    server,
    takePayment: true,
    pending: pending ?? QaPendingPayments(),
  );
}

Future<void> _go(QaApp app, String label) async {
  if (_tab(label).evaluate().isNotEmpty) {
    await app.tap(_tab(label));
  } else {
    await app.tap(_tab('Thêm'));
    final row = find.widgetWithText(ListTile, label);
    await app.tester.ensureVisible(row);
    await app.tap(row);
  }
  expect(_bar(label), findsOneWidget);
}

/// Bấm thẻ của đơn [code] trên màn đang mở.
Future<void> _tapOrder(QaApp app, int code) async {
  await app.tap(
    find
        .ancestor(
          of: find.textContaining(RegExp('(Đơn|đơn) $code(?!\\d)')),
          matching: find.byType(InkWell),
        )
        .first,
  );
}

/// Từ màn chính tới chi tiết đơn, qua Đặt phòng.
Future<void> _toDetail(QaApp app, [int code = _code]) async {
  await _go(app, 'Đặt phòng');
  await _tapOrder(app, code);
  expect(_bar('Đơn $code'), findsOneWidget);
}

Future<QaApp> _openDetail(
  WidgetTester tester,
  QaServer server, {
  int code = _code,
  QaPendingPayments? pending,
}) async {
  final app = await _signIn(tester, server, pending: pending);
  await _toDetail(app, code);
  return app;
}

/// Màn Thu tiền của đơn [code] đang mở.
Future<QaApp> _openForm(
  WidgetTester tester,
  QaServer server, {
  int code = _code,
  QaPendingPayments? pending,
}) async {
  final app = await _openDetail(tester, server, code: code, pending: pending);
  await _press(app, _take);
  expect(_bar('Thu tiền đơn $code'), findsOneWidget);
  return app;
}

/// Nút cùng tên có ở cả màn lẫn hộp thì bấm nút của hộp.
Future<void> _press(QaApp app, String label) async {
  final target = _button(label).last;
  await app.tester.ensureVisible(target);
  await app.settle();
  await app.tap(target);
}

Future<void> _type(QaApp app, String label, String text) async {
  final target = _field(label).last;
  await app.tester.ensureVisible(target);
  await app.tester.enterText(target, text);
  await app.settle();
}

Future<void> _choose(QaApp app, String label) async {
  await app.tester.ensureVisible(_methodField);
  await app.settle();
  await app.tap(_methodField);
  await app.tap(find.text(label).last);
}

Future<void> _fill(
  QaApp app, {
  String amount = '100000',
  String by = _cash,
  String? ref,
}) async {
  await _type(app, 'Số tiền khách trả', amount);
  await _choose(app, by);
  if (ref != null) await _type(app, 'Mã giao dịch', ref);
}

/// Đã nhập [amount], hộp xem lại đang mở.
Future<QaApp> _reviewing(
  WidgetTester tester,
  QaServer server, {
  int code = _code,
  String amount = '100000',
  String by = _cash,
  String? ref,
  QaPendingPayments? pending,
}) async {
  final app = await _openForm(tester, server, code: code, pending: pending);
  await _fill(app, amount: amount, by: by, ref: ref);
  await _press(app, _review);
  expect(_button(_write), findsOneWidget);
  return app;
}

Future<void> _goBack(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

/// Rời màn Thu tiền đang có nội dung.
Future<void> _leave(QaApp app, [int code = _code]) async {
  await _goBack(app);
  await app.tap(find.descendant(of: _dialog, matching: _button('Bỏ')));
  expect(_bar('Đơn $code'), findsOneWidget);
}

Future<void> _reopen(QaApp app) async {
  app
    ..background()
    ..foreground();
  await app.settle();
}

Future<void> _setPermission(QaApp app, String permission, bool on) async {
  final permissions = app.server.users.first.permissions;
  on ? permissions.add(permission) : permissions.remove(permission);
  unawaited(app.dependencies.session.reloadPermissions());
  await app.settle();
}

/// Giữ câu trả lời của lệnh thu kế tiếp.
Completer<void> _holdPay(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || !server.payCalls.contains(c)) return null;
    held = true;
    return gate;
  };
  return gate;
}

void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget, reason: part);

void _expectDialog(Iterable<String> parts) {
  for (final part in parts) {
    expect(_inDialog(part), findsOneWidget, reason: part);
  }
}

/// Về chi tiết đơn, máy chủ đã nhận.
void _expectPaid([int code = _code]) {
  expect(_dialog, findsNothing);
  expect(_bar('Đơn $code'), findsOneWidget);
  _expectText('$_done $code');
}

/// Màn chỉ còn cho gửi lại đúng lần trước, và máy còn nhớ lần đó.
void _expectFrozen(QaPendingPayments pending) {
  expect(_dialog, findsNothing);
  _expectText(_waiting);
  expect(_amount, findsNothing);
  expect(_methodField, findsNothing);
  expect(_button(_review), findsNothing);
  expect(_button(_resend), findsOneWidget);
  expect(pending.text, isNotNull);
}

/// Mọi lần gửi cùng khoá, thân giống từng byte.
void _expectSameSends(QaServer server, int sends) {
  final sent = server.payCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((c) => c.key).toSet(), hasLength(1));
  expect(sent.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect(sent.map((c) => '${c.path} ${c.raw}').toSet(), hasLength(1));
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}|\d\d\.000'),
  RegExp('100000|300000|700000|200000'),
  RegExp(r'\d\s*(₫|đ|đồng)(?!\p{L})', unicode: true),
];

void _expectNo(QaApp app, List<Pattern> secrets) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final secret in secrets) {
      expect(text, isNot(contains(secret)));
    }
  }
}

/// Chữ trình đọc màn hình nói ở từng chỗ bấm được.
List<String> _tappables(WidgetTester tester) {
  final out = <String>[];
  bool visit(SemanticsNode node) {
    final d = node.getSemanticsData();
    if (d.hasAction(SemanticsAction.tap)) {
      out.add([d.label, d.value, d.hint, d.tooltip].join(' '));
    }
    node.visitChildren(visit);
    return true;
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return out;
}

/// Mọi nơi vào được chi tiết đơn. Trả mã đơn đang mở.
final _origins = <String, Future<int> Function(QaApp app)>{
  for (final (name, code) in [
    ('Đặt phòng', _code),
    ('Đơn quá giờ', _late),
    ('Lịch phòng', _code),
    ('Khách lưu trú', _code),
  ])
    name: (app) async {
      await _go(app, name);
      await _tapOrder(app, code);
      return code;
    },
  'Khách hàng, lịch sử đặt': (app) async {
    await _go(app, 'Khách hàng');
    await app.tap(find.text(_guest));
    await _tapOrder(app, _code);
    return _code;
  },
  'Báo cáo, đơn còn nợ': (app) async {
    await _go(app, 'Báo cáo');
    await app.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
    await app.tap(find.widgetWithText(ChoiceChip, '7 ngày qua'));
    await _tapOrder(app, _late);
    return _late;
  },
  'Thông báo thu tiền': (app) async {
    _payByOther(app.server, 5000, code: _new);
    await _go(app, 'Thông báo');
    await app.tap(find.textContaining('thêm thanh toán').first);
    await _press(app, 'Mở đơn');
    return _new;
  },
  'đơn vừa tạo từ Tìm phòng': (app) async {
    await _go(app, 'Tìm phòng');
    for (var i = 0; i < 2; i++) {
      await app.tap(find.text('Chọn ngày và giờ').first);
      await app.tap(find.text('OK'));
      await app.tap(find.text('OK'));
    }
    await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
    await _press(app, 'Đặt phòng 302');
    await _type(app, 'Tên khách', 'Khách Mẫu Tạo');
    await app.tap(_methodField);
    await app.tap(find.text('Nguồn mẫu').last);
    await _press(app, _review);
    await _press(app, 'Tạo đơn');
    return app.server.createWrites.single.code;
  },
};

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    (int, Map<String, Object?>) pay(
      Map<String, Object?> more, {
      int code = _code,
      String? key,
    }) {
      final (status, json) = server.act(
        user,
        'POST',
        _path(code),
        body: {'amount': 100000, 'paymentMethodId': _cashId, ...more},
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    test('thân, quyền, khoá, đơn', () {
      for (final bad in <Map<String, Object?>>[
        {'amount': null},
        {'amount': 0},
        {'amount': -1},
        {'amount': 1.5},
        {'amount': 10000000001},
        {'paymentMethodId': null},
        {'paymentMethodId': 0},
        {'bankTransactionRef': 'x' * 101},
        {'note': 'x' * 501},
        {'duplicateConfirmedReason': 'x' * 501},
      ]) {
        expect(pay(bad).$1, 400, reason: '$bad');
      }
      expect(codeOf(pay({}, key: 'ngan')), (400, 'IDEMPOTENCY_KEY_INVALID'));
      expect(codeOf(pay({}, code: 999)), (404, 'NOT_FOUND'));
      user.permissions.remove(permPay);
      expect(codeOf(pay({})), (403, 'FORBIDDEN'));
      expect(server.payWrites, isEmpty);
      expect(server.notifications, isEmpty);
    });

    test('đúng thứ tự: đơn đóng, Còn lại, phương thức, mã giao dịch, nghi '
        'trùng', () {
      _payByOther(server, 100000, ref: 'MA-1', method: _dayId);
      final worst = {
        'amount': 900000,
        'paymentMethodId': 25,
        'bankTransactionRef': 'MA-1',
      };
      expect(codeOf(pay(worst, code: _completed)), (409, 'ORDER_CLOSED'));
      final exceeds = pay(worst);
      expect(codeOf(exceeds), (409, 'PAYMENT_EXCEEDS_BALANCE'));
      expect(exceeds.$2['details'], {'balance': 200000});
      expect(codeOf(pay({...worst, 'amount': 100000})), (404, 'NOT_FOUND'));
      final used = pay({'bankTransactionRef': 'MA-1'});
      expect(codeOf(used), (409, 'DUPLICATE'));
      expect((used.$2['details']! as Map)['orderCode'], _code);
      final suspected = pay({'bankTransactionRef': 'MA-2'});
      expect(codeOf(suspected), (409, 'SUSPECTED_DUPLICATE_PAYMENT'));
      expect((suspected.$2['details']! as Map)['recordedBy'], 'user:letan.2');
      expect(_mine(server), isEmpty);
    });

    test('mã giao dịch: mọi đơn, cả khoản đã đảo, bỏ khoảng trắng, không kể '
        'hoa thường', () {
      _payByOther(server, 50000, code: _new, ref: ' Ft-Ab1 ', method: _dayId);
      final id = server.payWrites.single.paymentId;
      server.reversePayment(_new, id);
      expect(server.booking(_new).balance, 800000);
      expect(codeOf(pay({'bankTransactionRef': 'FT-AB1  '})), (
        409,
        'DUPLICATE',
      ));
      expect(pay({'bankTransactionRef': '  '}).$1, 201);
    });

    test('nghi trùng: 10 phút, bỏ khoản đã đảo, có lý do thì qua', () {
      expect(pay({}).$1, 201);
      expect(pay({'amount': 100001}).$1, 201);
      expect(codeOf(pay({'amount': 99999})), (201, null));
      server.bookings.first.balance += 1000000;
      server.bookings.first.roomCharge += 1000000;
      expect(codeOf(pay({})), (409, 'SUSPECTED_DUPLICATE_PAYMENT'));
      expect(pay({'duplicateConfirmedReason': '  '}).$1, 409);
      expect(pay({'duplicateConfirmedReason': 'Khách trả hai lần'}).$1, 201);
      server.wallClock = () =>
          DateTime.now().add(const Duration(minutes: 10, seconds: 5));
      expect(pay({}).$1, 201);
      server.reversePayment(_code, server.payWrites.last.paymentId);
      server.wallClock = DateTime.now;
      expect(_mine(server), hasLength(5));
    });

    test('khoá: gửi lại thì trả bản cũ kể cả khi đơn đã đóng; khác thân thì '
        '422; bị từ chối thì khoá chưa dùng', () {
      const key = 'khoa-mau-0001';
      expect(pay({'amount': 900000}, key: key).$1, 409);
      final first = pay({}, key: key);
      expect(first.$1, 201);
      final row = (first.$2['payments']! as List).single as Map;
      expect((row['amount'], row['recordedBy']), (100000, 'user:letan.1'));
      expect((first.$2['balance']! as Map)['balance'], 200000);
      server.booking(_code).status = 'COMPLETED';
      expect('${pay({}, key: key)}', '$first');
      expect(codeOf(pay({'note': 'khác'}, key: key)), (
        422,
        'IDEMPOTENCY_KEY_REUSED',
      ));
      expect(_mine(server), [100000]);
      expect(server.booking(_code).version, 1);
    });

    test('thiếu money.view: ghi được, trả rỗng; ai cũng đọc được phương thức '
        'kèm số tài khoản', () {
      user.permissions.clear();
      final (status, json) = server.act(user, 'GET', '/api/payment-methods');
      expect(status, 200);
      final items = (json! as Map)['items'] as List;
      expect(items, hasLength(7));
      expect('$items', allOf([for (final p in _accounts) contains(p)]));
      user.permissions.add(permPay);
      expect('${pay({})}', '${(201, {'payments': [], 'balance': null})}');
      expect(_mine(server), [100000]);
    });
  });

  group('Công tắc mặc định, như bản phát hành:', () {
    for (final MapEntry(key: name, value: open) in _origins.entries) {
      qaTest('$name: không có Thu tiền, không đọc phương thức, không đụng kho '
          'dấu nhắc', (tester) async {
        _screen(tester, const Size(800, 9000));
        final server = _server();
        final pending = QaPendingPayments()
          ..text = jsonEncode([
            for (final code in [_code, _new, _late])
              _markEntry(1, code, const Duration(minutes: 5)),
          ]);
        final saved = pending.text;
        final app = await QaApp.signedIn(tester, server, pending: pending);
        final code = await open(app);
        expect(_bar('Đơn $code'), findsOneWidget);
        expect(server.booking(code).balance, greaterThan(0));
        // Nút cạnh đó vẫn có: đúng đơn, đủ quyền
        expect(_button('Thêm dịch vụ'), findsOneWidget);
        expect(_button(_take), findsNothing);
        await _reopen(app);
        expect(_button(_take), findsNothing);
        expect(find.textContaining(_reminder), findsNothing);
        await _goBack(app);
        await app.settle();
        expect(server.to('/api/payment-methods'), isEmpty);
        expect(server.payCalls, isEmpty);
        expect(pending.ops, isEmpty);
        expect(pending.text, saved);
      });
    }

    qaTest('đăng xuất: không đụng kho dấu nhắc', (tester) async {
      final pending = QaPendingPayments()..text = _mark();
      final app = await QaApp.signedIn(tester, _server(), pending: pending);
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(pending.ops, isEmpty);
    });
  });

  group('T1. Nút theo quyền, trạng thái, Còn lại:', () {
    for (final (code, shown) in [
      (_code, true),
      (_new, true),
      (_late, true),
      (_completed, false),
      (_cancelled, false),
      (_noShow, false),
    ]) {
      qaTest('đơn $code: ${shown ? 'có' : 'không'} nút', (tester) async {
        await _openDetail(tester, _server(), code: code);
        expect(_button(_take), shown ? findsOneWidget : findsNothing);
      });
    }

    for (final (balance, shown) in [(1, true), (0, false), (-20000, false)]) {
      qaTest('Còn lại $balance: ${shown ? 'có' : 'không'} nút', (tester) async {
        final server = _server()..booking(_code).balance = balance;
        await _openDetail(tester, server);
        expect(_button(_take), shown ? findsOneWidget : findsNothing);
      });
    }

    for (final missing in [permPay, permMoney]) {
      qaTest('thiếu $missing: không nút, không gọi phương thức', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server(permissions: _full.difference({missing}));
        final pending = QaPendingPayments()..text = _mark();
        final app = await _openDetail(tester, server, pending: pending);
        expect(_button(_take), findsNothing);
        expect(server.to('/api/payment-methods'), isEmpty);
        if (missing == permMoney) _expectNo(app, _moneySigns);
        handle.dispose();
      });
    }

    for (final MapEntry(key: name, value: open) in _origins.entries) {
      qaTest('bật công tắc, $name: có nút, thu được', (tester) async {
        final server = _server();
        final app = await _signIn(tester, server, size: const Size(800, 9000));
        final code = await open(app);
        await _press(app, _take);
        await _fill(app, amount: '7000');
        await _press(app, _review);
        await _press(app, _write);
        _expectPaid(code);
        expect(_mine(server), [7000]);
        expect(server.payWrites.last.code, code);
      });
    }

    qaTest('vừa có người thu hết khi chi tiết đơn đang mở: báo, không mở '
        'màn', (tester) async {
      final server = _server();
      final app = await _openDetail(tester, server);
      server.collect(_code, 300000);
      await _press(app, _take);
      expect(_bar('Đơn $_code'), findsOneWidget);
      _expectText('Đơn vừa thay đổi');
      expect(_button(_take), findsNothing);
    });
  });

  group('T2, T3. Ghi:', () {
    qaTest('chuyển khoản: đúng đường dẫn, khoá, thân; số gửi là số trong hộp', (
      tester,
    ) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _openForm(tester, server, pending: pending);
      await _fill(app, by: _day, ref: '  FT-Mau-01 ');
      await _type(app, 'Ghi chú', '  Khách đưa trước  ');
      await _press(app, _review);
      _expectDialog([
        'Thu tiền, đơn $_code',
        '301',
        _guest,
        'Thu 100.000 đ',
        _day,
        'Mã giao dịch: FT-Mau-01',
        'Ghi chú: Khách đưa trước',
        'Còn lại đang là 300.000 đ',
        'Còn lại sau khi lưu 200.000 đ',
        'Chưa có ảnh bill',
      ]);
      expect(server.payCalls, isEmpty);
      expect(pending.text, isNull);
      await _press(app, _write);
      _expectPaid();
      _expectSameSends(server, 1);
      final call = server.payCalls.single;
      expect(call.path, _path());
      expect(call.query, isEmpty);
      expect(call.body, {
        'amount': 100000,
        'paymentMethodId': _dayId,
        'bankTransactionRef': 'FT-Mau-01',
        'note': 'Khách đưa trước',
      });
      expect(server.booking(_code).balance, 200000);
      expect(find.textContaining('200.000'), findsWidgets);
      expect(find.textContaining('CK Sáng'), findsWidgets);
      expect(pending.text, isNull);
      expect(find.textContaining(_reminder), findsNothing);
    });

    qaTest('tiền mặt, Thu hết: thân chỉ có số tiền, phương thức; hết nút', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _press(app, _all);
      await _choose(app, _cash);
      expect(_field('Mã giao dịch'), findsNothing);
      await _press(app, _review);
      expect(_inDialog('Chưa có ảnh bill'), findsNothing);
      await _press(app, _write);
      _expectPaid();
      expect(server.payCalls.single.body, {
        'amount': 300000,
        'paymentMethodId': _cashId,
      });
      expect(server.booking(_code).balance, 0);
      expect(_button(_take), findsNothing);
    });

    qaTest('chỉ có phương thức đang dùng, không có Công nợ, không chọn sẵn', (
      tester,
    ) async {
      final app = await _openForm(tester, _server());
      expect(tester.widget<DropdownButton<int>>(_methodField).value, isNull);
      await app.tap(_methodField);
      expect(find.text('Ví mẫu (Ví Mẫu Một)'), findsWidgets);
      expect(find.textContaining('CK đã ngưng'), findsNothing);
      expect(find.textContaining('Công nợ mẫu'), findsNothing);
    });

    qaTest('trống, 0, quá Còn lại, quá dài, chưa chọn phương thức: không mở '
        'hộp', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      for (final (amount, error) in [
        ('', 'Hãy nhập số tiền'),
        ('0', 'Hãy nhập số tiền'),
        ('300001', 'Nhiều hơn Còn lại'),
      ]) {
        await _type(app, 'Số tiền khách trả', amount);
        await _press(app, _review);
        expect(_dialog, findsNothing);
        _expectText(error);
        _expectText('Hãy chọn phương thức');
      }
      await _fill(app, amount: '300000', by: _day, ref: 'x' * 101);
      await _type(app, 'Ghi chú', 'x' * 501);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('Mã giao dịch tối đa 100');
      _expectText('Ghi chú tối đa 500');
      await _type(app, 'Mã giao dịch', 'x' * 100);
      await _type(app, 'Ghi chú', 'x' * 500);
      await _press(app, _review);
      await _press(app, _write);
      expect(_mine(server), [300000]);
    });

    qaTest('Sửa lại rồi ghi: một lệnh, đúng số sau cùng', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      await _press(app, _back);
      expect(server.payCalls, isEmpty);
      expect(pending.text, isNull);
      await _type(app, 'Số tiền khách trả', '50000');
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid();
      expect(_mine(server), [50000]);
    });

    qaTest('bấm đúp Thu tiền, Xem lại, Ghi đã thu, Back khi đang gửi: một '
        'màn, một hộp, một lệnh', (tester) async {
      final server = _server();
      final app = await _openDetail(tester, server);
      Future<void> twice(String label) async {
        final at = tester.getCenter(_button(label).last);
        await tester.tapAt(at);
        await tester.tapAt(at);
        await tester.pump();
        await tester.tapAt(at);
        await app.settle();
      }

      await twice(_take);
      await _fill(app);
      await twice(_review);
      expect(_dialog, findsOneWidget);
      final gate = _holdPay(server);
      await twice(_write);
      await _goBack(app);
      expect(_dialog, findsOneWidget);
      gate.complete();
      await app.settle();
      _expectPaid();
      _expectSameSends(server, 1);
      expect(_mine(server), [100000]);
      await _goBack(app);
      expect(_bar('Đặt phòng'), findsOneWidget);
    });

    qaTest('không đọc lại được quyền, đơn, phương thức: nói, không mở hộp', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      for (final path in [
        '/api/auth/me',
        '/api/orders/$_code',
        '/api/payment-methods',
      ]) {
        server.down.add(path);
        await _press(app, _review);
        expect(_dialog, findsNothing, reason: path);
        _expectText('Chưa tải lại được');
        server.down.clear();
      }
      expect(server.payCalls, isEmpty);
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid();
    });

    qaTest('không đọc lại được đơn ngay trước khi gửi: không gửi, không để '
        'dấu nhắc', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      server.down.add('/api/orders/$_code');
      await _press(app, _write);
      _expectDialog(['chưa gửi']);
      server.down.clear();
      await _press(app, _close);
      expect(server.payCalls, isEmpty);
      expect(pending.text, isNull);
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid();
    });
  });

  group('T4, P1, P2. Chưa rõ kết quả:', () {
    for (final wrote in [true, false]) {
      final how = wrote ? 'đã ghi, mất câu trả lời' : 'chưa tới máy chủ';
      void lose(QaServer server) =>
          (wrote ? server.loseReplyOnce : server.dropRequestOnce).add(_path());

      qaTest('$how: Gửi lại trong hộp', (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        lose(server);
        await _press(app, _write);
        _expectDialog([_uncertain]);
        expect(pending.text, contains(server.payCalls.single.key));
        await _press(app, _resend);
        _expectPaid();
        _expectSameSends(server, 2);
        expect(_mine(server), [100000]);
        expect(pending.text, isNull);
      });

      qaTest('P1. thu hết, $how, đóng hộp, gửi lại: một khoản, Còn lại 0', (
        tester,
      ) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(
          tester,
          server,
          amount: '300000',
          by: _day,
          ref: 'FT-1',
          pending: pending,
        );
        lose(server);
        await _press(app, _write);
        await _press(app, _close);
        _expectFrozen(pending);
        _expectText(_unclear);
        _expectText('Thu 300.000 đ');
        await _reopen(app);
        _expectFrozen(pending);
        await _press(app, _resend);
        _expectDialog(['Đây là lần gửi trước', 'Thu 300.000 đ', 'FT-1']);
        expect(_inDialog('Còn lại'), findsNothing);
        await _press(app, _resend);
        _expectPaid();
        _expectSameSends(server, 2);
        expect(_mine(server), [300000]);
        expect(server.booking(_code).balance, 0);
        expect(pending.text, isNull);
      });
    }

    qaTest('P2. đã ghi, đơn vừa được trả phòng: gửi lại vẫn nhận kết quả cũ', (
      tester,
    ) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(
        tester,
        server,
        amount: '300000',
        pending: pending,
      );
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      server.checkOut(_code);
      await _press(app, _close);
      _expectFrozen(pending);
      await _press(app, _resend);
      await _press(app, _resend);
      _expectPaid();
      _expectSameSends(server, 2);
      expect(_mine(server), [300000]);
      expect(_button(_take), findsNothing);
    });

    qaTest('máy chủ im hơn 20 giây: coi là chưa rõ, gửi lại một khoản', (
      tester,
    ) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      _holdPay(server);
      await _press(app, _write);
      await tester.pump(const Duration(seconds: 21));
      await app.settle();
      _expectDialog([_uncertain]);
      await _press(app, _close);
      _expectFrozen(pending);
      await _press(app, _resend);
      await _press(app, _resend);
      _expectPaid();
      _expectSameSends(server, 2);
      expect(_mine(server), [100000]);
    });

    // Không câu nào trong số này nói chắc là khoản chưa được ghi
    for (final (status, code) in [
      (401, 'UNAUTHORIZED'),
      (403, 'FORBIDDEN'),
      (409, 'IN_PROGRESS'),
      (422, 'IDEMPOTENCY_KEY_REUSED'),
      (429, 'TOO_MANY_REQUESTS'),
      (500, 'INTERNAL_ERROR'),
      (502, 'BAD_REQUEST'),
      (503, 'BUSY'),
      (400, 'IDEMPOTENCY_KEY_INVALID'),
      (404, 'BAD_REQUEST'),
      (409, 'RANGE_OVERLAP'),
      (418, 'LA'),
    ]) {
      qaTest('$status $code: nội dung còn khoá, còn dấu nhắc, gửi lại cùng '
          'khoá, cùng thân', (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(
          tester,
          server,
          by: _day,
          ref: 'FT-2',
          pending: pending,
        );
        // Hai mã này hộp dùng câu máy chủ, câu thật không có tiền
        final said = switch (code) {
          'IN_PROGRESS' =>
            'Yêu cầu này đang được xử lý, vui lòng chờ giây lát.',
          'BUSY' => 'Hệ thống đang bận, bấm thử lại.',
          _ => 'Câu mẫu 100.000 đồng',
        };
        server.failWith[_path()] = (status, code, said);
        await _press(app, _write);
        expect(find.textContaining('Chưa ghi khoản nào'), findsNothing);
        expect(find.textContaining('Câu mẫu'), findsNothing);
        await _press(app, _close);
        _expectFrozen(pending);
        // Lại bị từ chối kiểu đó: vẫn khoá
        await _press(app, _resend);
        await _press(app, _resend);
        await _press(app, _close);
        _expectFrozen(pending);
        server.failWith.clear();
        await _press(app, _resend);
        await _press(app, _resend);
        _expectPaid();
        _expectSameSends(server, status == 401 ? 5 : 3);
        expect(_mine(server), [100000]);
        expect(pending.text, isNull);
        app.expectNoReuse();
      });
    }

    for (final (name, refuse, undo) in [
      (
        'đơn đóng',
        (QaServer s) => s.checkOut(_code),
        (QaServer s) => s.undoCheckOut(_code),
      ),
      (
        'quá Còn lại',
        (QaServer s) => s.collect(_code, 250000),
        (QaServer s) => s.collect(_code, -250000),
      ),
      (
        'phương thức ngừng dùng',
        (QaServer s) => s.payMethods.first.active = false,
        (QaServer s) => s.payMethods.first.active = true,
      ),
      (
        'nghi trùng',
        (QaServer s) => _payByOther(s, 100000),
        (QaServer s) => s.reversePayment(_code, s.payWrites.first.paymentId),
      ),
    ]) {
      qaTest('lệnh đầu còn trên đường, gửi lại bị từ chối vì $name, rồi lệnh '
          'đầu mới tới: vẫn khoá, một khoản', (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        server.delayRequestOnce.add(_path());
        await _press(app, _write);
        _expectDialog([_uncertain]);
        refuse(server);
        await _press(app, _resend);
        expect(find.textContaining('Chưa ghi khoản nào'), findsNothing);
        // Nghi trùng thì hộp đã đổi sang hộp hỏi
        if (_button(_close).evaluate().isNotEmpty) {
          expect(_button(_resend), findsNothing);
          await _press(app, _close);
        } else {
          await _goBack(app);
        }
        _expectFrozen(pending);
        expect(_mine(server), isEmpty);
        undo(server);
        expect(server.deliverLate(), [201]);
        expect(_mine(server), [100000]);
        await _reopen(app);
        _expectFrozen(pending);
        await _press(app, _resend);
        await _press(app, _resend);
        _expectPaid();
        _expectSameSends(server, 3);
        expect(_mine(server), [100000]);
        expect(pending.text, isNull);
      });
    }

    // Máy đọc lại phương thức ở mỗi lần gửi xong, mỗi lần quay lại app
    qaTest('phương thức ngừng dùng khi lần gửi còn lửng: vẫn nói chưa rõ kết '
        'quả, không xui chọn phương thức khác', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      server.payMethods.first.active = false;
      await _press(app, _close);
      _expectFrozen(pending);
      expect(find.textContaining('Chọn phương thức khác'), findsNothing);
      _expectText(_unclear);
    });

    qaTest('lệnh đầu còn trên đường, tới ngay trước lần gửi lại: một khoản', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.delayRequestOnce.add(_path());
      await _press(app, _write);
      await _press(app, _close);
      expect(server.deliverLate(), [201]);
      await _press(app, _resend);
      await _press(app, _resend);
      _expectPaid();
      expect(_mine(server), [100000]);
    });

    qaTest('access token hết hạn lúc gửi: làm mới rồi gửi lại cùng khoá', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforePay = null;
      // Hết hạn ngay sau lần đọc lại đơn sau cùng
      server.holdReply = (c) {
        if (c.path == '/api/orders/$_code') server.expireAccessTokens();
        return null;
      };
      await _press(app, _write);
      _expectPaid();
      _expectSameSends(server, 2);
      expect(_mine(server), [100000]);
      app.expectNoReuse();
    });
  });

  group('Bị từ chối rõ ngay lần đầu: sửa tiếp được, không để dấu nhắc:', () {
    for (final (name, by, race, said) in [
      (
        'T5. người khác vừa thu, quá Còn lại',
        _cash,
        (QaServer s) => s.collect(_code, 250000),
        'Đơn chỉ còn thiếu ít hơn',
      ),
      (
        'T10. phương thức vừa ngừng',
        _cash,
        (QaServer s) => s.payMethods.first.active = false,
        'Phương thức vừa ngừng dùng',
      ),
      (
        'T7. mã giao dịch vừa dùng ở đơn khác',
        _day,
        (QaServer s) =>
            _payByOther(s, 9000, code: _new, ref: 'ft-3', method: _dayId),
        'Mã giao dịch này đã ghi ở đơn $_new',
      ),
    ]) {
      qaTest(name, (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(
          tester,
          server,
          by: by,
          ref: by == _day ? 'FT-3' : null,
          pending: pending,
        );
        server.beforePay = () => race(server);
        await _press(app, _write);
        _expectDialog([said, 'Chưa ghi khoản nào']);
        expect(_button(_resend), findsNothing);
        await _press(app, _close);
        expect(_amount, findsOneWidget);
        expect(pending.text, isNull);
        expect(_mine(server), isEmpty);
        await _fill(app, amount: '40000', by: 'Ví mẫu (Ví Mẫu Một)');
        await _press(app, _review);
        await _press(app, _write);
        _expectPaid();
        expect(_mine(server), [40000]);
        expect(server.payCalls.map((c) => c.key).toSet(), hasLength(2));
      });
    }

    qaTest('T5. quá Còn lại: ô số tiền bị xoá, Còn lại là số mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforePay = () => server.collect(_code, 250000);
      await _press(app, _write);
      await _press(app, _close);
      _expectText('Còn lại: 50.000 đ');
      expect(tester.widget<TextField>(_amount).controller!.text, isEmpty);
    });
  });

  group('T5, P5. Người khác cùng thu:', () {
    qaTest('khác số tiền, trước khi xem lại: dừng, hiện số mới, giữ số đã gõ', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      _payByOther(server, 120000);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('Đơn vừa có thay đổi về tiền');
      _expectText('Còn lại: 180.000 đ');
      expect(tester.widget<TextField>(_amount).controller!.text, '100.000');
      expect(server.payCalls, isEmpty);
      await _press(app, _review);
      _expectDialog(['Còn lại sau khi lưu 80.000 đ']);
      await _press(app, _write);
      _expectPaid();
      expect(_mine(server), [100000]);
    });

    for (final resume in [false, true]) {
      qaTest('P5. thu một phần khi hộp đang mở, '
          '${resume ? 'app ẩn rồi hiện' : 'bấm ghi'}: không gửi', (
        tester,
      ) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        server.collect(_code, 120000);
        await (resume ? _reopen(app) : _press(app, _write));
        expect(_dialog, findsNothing);
        expect(server.payCalls, isEmpty);
        expect(pending.text, isNull);
        _expectText('Đơn vừa thay đổi');
        _expectText('Còn lại: 180.000 đ');
      });
    }
  });

  group('T6, P4, P6. Nghi trùng:', () {
    /// Hộp nghi trùng đang mở, khoản kia do lễ tân 2 ghi.
    Future<QaApp> suspected(
      WidgetTester tester,
      QaServer server, [
      QaPendingPayments? pending,
    ]) async {
      final app = await _reviewing(tester, server, pending: pending);
      server.beforePay = () => _payByOther(server, 100000);
      await _press(app, _write);
      _expectDialog([
        'Đơn vừa ghi đúng số tiền này',
        '100.000 đ',
        'letan.2',
        'Khoản mới chưa được ghi',
      ]);
      expect(_inDialog('bạn vừa gửi'), findsNothing);
      return app;
    }

    qaTest('Xem lại đơn: về chi tiết đơn, không ghi, không để dấu nhắc', (
      tester,
    ) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await suspected(tester, server, pending);
      await _press(app, _viewOrder);
      expect(_bar('Đơn $_code'), findsOneWidget);
      expect(find.textContaining(_done), findsNothing);
      expect(server.payCalls, hasLength(1));
      expect(_mine(server), isEmpty);
      expect(pending.text, isNull);
    });

    qaTest('P6. Vẫn thu thêm: không lý do thì không gửi; có lý do thì khoá '
        'mới, một khoản', (tester) async {
      final server = _server();
      final app = await suspected(tester, server);
      await _press(app, _addAnyway);
      expect(server.payCalls, hasLength(1));
      for (final (reason, error) in [
        ('', 'Hãy ghi vì sao'),
        ('   ', 'Hãy ghi vì sao'),
        ('x' * 501, 'tối đa 500'),
      ]) {
        await _type(app, 'Lý do', reason);
        await _press(app, _writeAnyway);
        _expectDialog([error]);
      }
      expect(server.payCalls, hasLength(1));
      await _type(app, 'Lý do', ' Khách trả hai lần ');
      final at = tester.getCenter(_button(_writeAnyway));
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      _expectPaid();
      final [first, second] = server.payCalls.toList();
      expect(second.key, isNot(first.key));
      expect(second.body, {
        ...first.body,
        'duplicateConfirmedReason': 'Khách trả hai lần',
      });
      expect(first.body, isNot(contains('duplicateConfirmedReason')));
      expect(_mine(server), [100000]);
      expect(server.booking(_code).balance, 100000);
    });

    qaTest('Vẫn thu thêm, đã ghi mà mất câu trả lời, đóng, gửi lại: cùng khoá, '
        'cùng lý do, một khoản', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await suspected(tester, server, pending);
      await _press(app, _addAnyway);
      await _type(app, 'Lý do', 'Hai phòng');
      server.loseReplyOnce.add(_path());
      await _press(app, _writeAnyway);
      await _press(app, _close);
      _expectFrozen(pending);
      _expectText('Lý do ghi thêm: Hai phòng');
      await _press(app, _resend);
      await _press(app, _resend);
      _expectPaid();
      final [_, a, b] = server.payCalls.toList();
      expect((a.key, a.raw), (b.key, b.raw));
      expect(_mine(server), [100000]);
    });

    qaTest('người khác thu thêm khi đang gõ lý do: không gửi', (tester) async {
      final server = _server();
      final app = await suspected(tester, server);
      await _press(app, _addAnyway);
      await _type(app, 'Lý do', 'Hai phòng');
      server.collect(_code, 150000);
      await _press(app, _writeAnyway);
      expect(server.payCalls, hasLength(1));
      expect(_mine(server), isEmpty);
      _expectText('Còn lại: 50.000 đ');
    });

    qaTest('P4. đã ghi, mất câu trả lời, rời màn, thu lại cùng số: nói có thể '
        'là lần vừa gửi', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      await _press(app, _close);
      await _goBack(app);
      _expectDialog(['có thể đã được ghi']);
      await _press(app, 'Ở lại');
      _expectFrozen(pending);
      await _leave(app);
      _expectText(_reminder);
      await _press(app, _take);
      await _fill(app);
      await _press(app, _review);
      _expectDialog([_reminder]);
      await _press(app, _write);
      _expectDialog(['ghi bởi bạn', 'chính là lần bạn vừa gửi']);
      await _press(app, _viewOrder);
      expect(_mine(server), [100000]);
      expect(server.payCalls.map((c) => c.key).toSet(), hasLength(2));
      // Lần đầu vẫn chưa có câu trả lời
      _expectText(_reminder);
    });
  });

  group('T7, P7. Mã giao dịch:', () {
    qaTest('viết khác hoa thường, khoảng trắng: nêu đơn đã dùng, mở được đơn '
        'đó, không cho vượt', (tester) async {
      final server = _server();
      _payByOther(server, 9000, code: _new, ref: 'ft-Mau-9', method: _dayId);
      final app = await _reviewing(tester, server, by: _day, ref: ' FT-MAU-9 ');
      await _press(app, _write);
      _expectDialog(['đã ghi ở đơn $_new']);
      expect(_button(_resend), findsNothing);
      expect(_button(_addAnyway), findsNothing);
      await _press(app, 'Mở đơn $_new');
      expect(_bar('Đơn $_new'), findsOneWidget);
      expect(_mine(server), isEmpty);
    });

    qaTest('mã của khoản đã đảo vẫn bị chặn', (tester) async {
      final server = _server();
      _payByOther(server, 9000, ref: 'FT-4', method: _dayId);
      server.reversePayment(_code, server.payWrites.single.paymentId);
      final app = await _reviewing(tester, server, by: _day, ref: 'ft-4');
      await _press(app, _write);
      _expectDialog(['đã ghi ở đơn $_code']);
      expect(_button('Mở đơn $_code'), findsNothing);
    });

    qaTest('đã gõ mã rồi đổi sang tiền mặt: không gửi, không hiện mã', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app, by: _day, ref: 'FT-5');
      await _choose(app, _cash);
      await _press(app, _review);
      expect(_inDialog('FT-5'), findsNothing);
      await _press(app, _write);
      _expectPaid();
      expect(server.payCalls.single.body, {
        'amount': 100000,
        'paymentMethodId': _cashId,
      });
    });
  });

  group('P8. Ca:', () {
    test('mốc ca theo giờ Việt Nam', () {
      for (final (time, shift) in [
        ('05:59', PaymentShift.night),
        ('06:00', PaymentShift.day),
        ('16:59', PaymentShift.day),
        ('17:00', PaymentShift.evening),
        ('22:59', PaymentShift.evening),
        ('23:00', PaymentShift.night),
        ('00:00', PaymentShift.night),
      ]) {
        expect(PaymentShift.at(_at(time)), shift, reason: time);
        expect(PaymentShift.at(_at(time).toLocal()), shift, reason: time);
      }
    });

    /// Vị trí của ca lúc này trong ba phương thức chuyển khoản.
    int current() {
      final hour = DateTime.now().toUtc().add(const Duration(hours: 7)).hour;
      return hour >= 6 && hour < 17
          ? 0
          : hour >= 17 && hour < 23
          ? 1
          : 2;
    }

    const names = ['Sáng', 'Tối', 'Đêm'];
    String label(int i) => 'CK ${names[i]} (TK Mẫu ${names[i]})';

    qaTest('chọn sai ca: nhắc đúng tài khoản, không tự đổi; bấm mới đổi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      final right = current();
      final wrong = (right + 1) % 3;
      await _fill(app, by: label(wrong));
      _expectText('tài khoản nhận là ${label(right)}');
      int? selected() => tester.widget<DropdownButton<int>>(_methodField).value;
      expect(selected(), _dayId + wrong);
      await _press(app, 'Dùng tài khoản này');
      expect(selected(), _dayId + right);
      expect(_button('Dùng tài khoản này'), findsNothing);
      await _press(app, _review);
      _expectDialog([label(right)]);
      await _press(app, _write);
      expect(server.payCalls.single.body['paymentMethodId'], _dayId + right);
    });

    qaTest('ca này không có tài khoản: nói, vẫn thu được', (tester) async {
      final server = _server();
      final right = current();
      server.payMethods[1 + right].active = false;
      final app = await _openForm(tester, server);
      await _fill(app, by: label((right + 1) % 3));
      _expectText('Chưa có tài khoản nào gắn với');
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid();
    });

    qaTest('tiền mặt: không nhắc ca', (tester) async {
      final app = await _openForm(tester, _server());
      await _fill(app);
      expect(find.textContaining('tài khoản nhận là'), findsNothing);
      expect(find.textContaining('Chưa có tài khoản nào'), findsNothing);
    });
  });

  group('T10. Đơn, phương thức vừa đổi:', () {
    qaTest('trả phòng khi đang nhập: không mở hộp, khoá màn', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      server.checkOut(_code);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText(_locked);
      expect(server.payCalls, isEmpty);
    });

    for (final (code, close) in [
      (_code, (QaServer s) => s.checkOut(_code)),
      (
        _new,
        (QaServer s) => s.booking(_new)
          ..status = 'CANCELLED'
          ..version += 1,
      ),
    ]) {
      qaTest('đơn $code vừa ${code == _new ? 'huỷ' : 'trả phòng'}, ngay lúc '
          'gửi: không ghi, đóng thì khoá màn', (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(
          tester,
          server,
          code: code,
          pending: pending,
        );
        server.beforePay = () => close(server);
        await _press(app, _write);
        _expectDialog(['Đơn đã đóng nên không ghi thu được nữa']);
        await _press(app, _close);
        _expectText(_locked);
        expect(_mine(server), isEmpty);
        expect(pending.text, isNull);
        await _goBack(app);
        expect(_button(_take), findsNothing);
      });
    }

    qaTest('phương thức ngừng dùng trước khi xem lại: bỏ chọn, nói tên', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      server.payMethods.first.active = false;
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('Phương thức Tiền mặt vừa ngừng dùng');
      expect(tester.widget<DropdownButton<int>>(_methodField).value, isNull);
      expect(server.payCalls, isEmpty);
    });

    qaTest('tài khoản nhận đổi khi hộp đang mở, app ẩn rồi hiện: gỡ hộp', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server, by: _day);
      server.payMethods[1].account = 'TK Mẫu Khác';
      await _reopen(app);
      expect(_dialog, findsNothing);
      _expectText('vừa được sửa');
      expect(server.payCalls, isEmpty);
    });
  });

  group('P9, P10. Không lộ:', () {
    qaTest('P9. số tài khoản, mã ngân hàng không có ở màn nào, log nào', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final logs = <String?>[];
      final before = debugPrint;
      debugPrint = (text, {wrapWidth}) => logs.add(text);
      try {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _openForm(tester, server, pending: pending);
        await app.tap(_methodField);
        _expectNo(app, _accounts);
        await app.tap(find.text(_day).last);
        await _type(app, 'Số tiền khách trả', '100000');
        _expectNo(app, _accounts);
        await _press(app, _review);
        _expectNo(app, _accounts);
        server.refuseWriteOnce = QaRefusal.internal;
        await _press(app, _write);
        _expectNo(app, _accounts);
        await _press(app, _close);
        _expectNo(app, _accounts);
        await _press(app, _resend);
        await _press(app, _resend);
        _expectPaid();
        _expectNo(app, _accounts);
        for (final secret in _accounts) {
          expect('$logs ${pending.text}', isNot(contains(secret)));
          expect(
            server.calls.map((c) => c.raw).join(),
            isNot(contains(secret)),
          );
        }
        expect('$logs', isNot(contains(RegExp('100[.]?000'))));
      } finally {
        debugPrint = before;
      }
      handle.dispose();
    });

    qaTest('P10. câu máy chủ có số tiền không hiện nguyên', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforePay = () => server.collect(_code, 250000);
      await _press(app, _write);
      expect(app.allText, isNot(contains(RegExp('vượt số còn lại|đồng'))));
      expect(app.allText, isNot(contains('50.000 đồng')));
      await _press(app, _close);
      await _fill(app, amount: '20000');
      await _press(app, _review);
      server.beforePay = () => _payByOther(server, 20000);
      await _press(app, _write);
      expect(app.allText, isNot(contains(RegExp('vừa ghi 20|nhập lý do để'))));
    });

    qaTest('dấu nhắc: chỉ khoá, người, đơn, giờ; ghi trước khi gửi', (
      tester,
    ) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _openForm(tester, server, pending: pending);
      await _fill(app, by: _day, ref: 'FT-KIN');
      await _type(app, 'Ghi chú', 'Ghi chú kín');
      await _press(app, _review);
      String? whenSent;
      server.beforePay = () => whenSent = pending.text;
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      expect(whenSent, isNotNull);
      final entry = (jsonDecode(whenSent!) as List).single as Map;
      expect(entry.keys.toSet(), {'key', 'user', 'order', 'at'});
      expect(entry['key'], server.payCalls.single.key);
      expect((entry['user'], entry['order']), (1, _code));
      expect(pending.text, whenSent);
    });
  });

  group('P3, V-Q7. Dấu nhắc:', () {
    qaTest('P3. mất câu trả lời, rời màn, thu lại khác số tiền: nhắc ở chi '
        'tiết đơn, ở màn, ở hộp', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      await _press(app, _close);
      await _leave(app);
      _expectText(_reminder);
      expect(find.textContaining('100.000'), findsWidgets);
      await _press(app, _take);
      _expectText(_reminder);
      _expectText('Còn lại: 200.000 đ');
      await _fill(app, amount: '50000');
      await _press(app, _review);
      _expectDialog([_reminder]);
      // Đơn khác thì không nhắc
      await _press(app, _back);
      await _leave(app);
      await _goBack(app);
      await _tapOrder(app, _late);
      expect(find.textContaining(_reminder), findsNothing);
      expect(server.payCalls, hasLength(1));
    });

    qaTest('app bị tắt giữa lúc gửi, mở lại: nhắc, không tự gửi, thu tiếp '
        'được', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      _holdPay(server);
      await _press(app, _write);
      expect(_mine(server), [100000]);
      final again = QaApp(tester, server, app.store, true, pending);
      await again.open();
      expect(scheduleBar, findsOneWidget);
      await _toDetail(again);
      _expectText(_reminder);
      expect(server.payCalls, hasLength(1));
      await _press(again, _take);
      _expectText(_reminder);
      await _fill(again, amount: '30000');
      await _press(again, _review);
      await _press(again, _write);
      _expectPaid();
      expect(_mine(server), [100000, 30000]);
      // Chỉ xoá dấu của lần vừa rõ
      _expectText(_reminder);
      expect(jsonDecode(pending.text!), hasLength(1));
    });

    qaTest('đăng xuất: xoá dấu của mình, giữ của người khác; vào lại không '
        'nhắc', (tester) async {
      final server = _server();
      final pending = QaPendingPayments()
        ..text = jsonEncode([
          _markEntry(1, _code, const Duration(minutes: 5)),
          _markEntry(2, _code, const Duration(minutes: 5)),
        ]);
      final app = await _openDetail(tester, server, pending: pending);
      _expectText(_reminder);
      await _goBack(app);
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      final left = (jsonDecode(pending.text!) as List).single as Map;
      expect(left['user'], 2);
      await app.logIn(server.users.first);
      await _toDetail(app);
      expect(find.textContaining(_reminder), findsNothing);
    });

    for (final same in [true, false]) {
      qaTest('hết phiên khi lần gửi còn lửng, '
          '${same ? 'chính người đó vào lại: nhắc' : 'người khác vào: không '
                    'thấy gì'}', (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        server.loseReplyOnce.add(_path());
        await _press(app, _write);
        await _press(app, _close);
        server.revokeAllSessions();
        await _reopen(app);
        expect(loginButton, findsOneWidget);
        expect(pending.text, isNotNull);
        await app.logIn(same ? server.users.first : server.users.last);
        await _go(app, 'Lịch out');
        await _toDetail(app);
        expect(
          find.textContaining(_reminder),
          same ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining(_waiting), findsNothing);
        expect(server.payCalls, hasLength(1));
      });
    }

    for (final (hours, shown) in [(23, true), (25, false)]) {
      qaTest('dấu cách đây $hours giờ: ${shown ? 'nhắc' : 'không nhắc'}', (
        tester,
      ) async {
        final pending = QaPendingPayments()
          ..text = _mark(ago: Duration(hours: hours));
        await _openDetail(tester, _server(), pending: pending);
        expect(
          find.textContaining(_reminder),
          shown ? findsOneWidget : findsNothing,
        );
      });
    }

    for (final (op, how) in [('ghi', 'lỗi'), ('ghi', 'treo'), ('đọc', 'lỗi')]) {
      qaTest('kho $how khi $op: không gửi, nói rõ', (tester) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        (how == 'treo' ? pending.stuck : pending.broken).add(op);
        await _press(app, _write);
        await tester.pump(const Duration(seconds: 6));
        await app.settle();
        _expectDialog(['Máy chưa lưu được dấu nhắc nên chưa gửi']);
        expect(server.payCalls, isEmpty);
        // Kho lành lại thì thu được
        pending
          ..stuck.clear()
          ..broken.clear();
        await _press(app, _close);
        await _press(app, _review);
        await _press(app, _write);
        _expectPaid();
        expect(_mine(server), [100000]);
      });
    }

    for (final (name, breakIt) in [
      ('đọc lỗi', (QaPendingPayments p) => p.broken.add('đọc')),
      ('đọc treo', (QaPendingPayments p) => p.stuck.add('đọc')),
      ('chữ hỏng', (QaPendingPayments p) => p.text = '{hỏng'),
    ]) {
      qaTest('kho $name khi mở đơn: đơn vẫn mở, nhắc xem mục Thanh toán', (
        tester,
      ) async {
        final server = _server();
        final pending = QaPendingPayments();
        breakIt(pending);
        final app = await _openDetail(tester, server, pending: pending);
        expect(_button(_take), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
        await app.settle();
        _expectText(_unreadable);
      });
    }

    for (final how in ['lỗi', 'treo']) {
      qaTest('xoá dấu $how sau khi đã ghi: vẫn báo đã ghi, một khoản', (
        tester,
      ) async {
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        (how == 'treo' ? pending.stuck : pending.broken).add('xoá');
        await _press(app, _write);
        await tester.pump(const Duration(seconds: 6));
        await app.settle();
        _expectPaid();
        _expectSameSends(server, 1);
        expect(_mine(server), [100000]);
      });
    }
  });

  group('T13. Quyền và phiên đổi giữa chừng:', () {
    for (final permission in [permPay, permMoney]) {
      qaTest('mất $permission khi hộp đang mở: hộp mất, không lộ, không gửi', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _reviewing(tester, server);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        _expectText(_locked);
        if (permission == permMoney) _expectNo(app, _moneySigns);
        expect(server.payCalls, isEmpty);
        handle.dispose();
      });

      qaTest('mất $permission khi hộp nghi trùng đang mở', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _reviewing(tester, server);
        server.beforePay = () => _payByOther(server, 100000);
        await _press(app, _write);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        if (permission == permMoney) _expectNo(app, _moneySigns);
        expect(_mine(server), isEmpty);
        handle.dispose();
      });

      qaTest('mất $permission khi lần gửi còn lửng, có lại quyền: gửi lại '
          'cùng khoá', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        server.loseReplyOnce.add(_path());
        await _press(app, _write);
        await _press(app, _close);
        await _setPermission(app, permission, false);
        _expectText(_locked);
        _expectText('có thể đã được ghi');
        expect(_button(_resend), findsNothing);
        if (permission == permMoney) _expectNo(app, _moneySigns);
        await _setPermission(app, permission, true);
        _expectFrozen(pending);
        await _press(app, _resend);
        await _press(app, _resend);
        _expectPaid();
        _expectSameSends(server, 2);
        expect(_mine(server), [100000]);
        handle.dispose();
      });

      qaTest('mất $permission khi lệnh đang bay, lệnh về muộn: nói đã ghi, '
          'một khoản', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final pending = QaPendingPayments();
        final app = await _reviewing(tester, server, pending: pending);
        final gate = _holdPay(server);
        await _press(app, _write);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        _expectText('có thể đã được ghi');
        gate.complete();
        await app.settle();
        _expectText('Lần gửi trước đã được ghi');
        if (permission == permMoney) _expectNo(app, _moneySigns);
        expect(pending.text, isNull);
        await _setPermission(app, permission, true);
        await _reopen(app);
        expect(_button(_resend), findsNothing);
        expect(server.payCalls, hasLength(1));
        expect(_mine(server), [100000]);
        expect(tester.takeException(), isNull);
        handle.dispose();
      });
    }

    qaTest('mất quyền xem tiền ở chi tiết đơn vừa ghi thu: không còn số nào', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _reviewing(tester, server);
      await _press(app, _write);
      _expectPaid();
      await _setPermission(app, permMoney, false);
      _expectNo(app, _moneySigns);
      handle.dispose();
    });

    qaTest('rút quyền ngay lúc gửi, app chưa biết: 403, không nói chưa ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforePay = () => server.users.first.permissions.remove(permPay);
      await _press(app, _write);
      expect(find.textContaining('Chưa ghi khoản nào'), findsNothing);
      if (_dialog.evaluate().isNotEmpty) await _press(app, _close);
      _expectText(_locked);
      expect(_mine(server), isEmpty);
    });

    qaTest('hết phiên khi hộp đang mở, người khác vào: không còn gì của người '
        'trước', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _reviewing(tester, server, by: _day, ref: 'FT-KIN');
      server.revokeAllSessions();
      await _reopen(app);
      expect(loginButton, findsOneWidget);
      _expectNo(app, [_guest, 'FT-KIN', '100.000']);
      await app.logIn(server.users.last);
      expect(_dialog, findsNothing);
      _expectNo(app, ['FT-KIN', '100.000']);
      expect(server.payCalls, isEmpty);
      handle.dispose();
    });

    qaTest('phiên bị khoá khi lệnh đang bay, người khác vào rồi lệnh mới về: '
        'không hiện cho người sau, dấu của người trước còn', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      final gate = _holdPay(server);
      await _press(app, _write);
      server.revokeAllSessions();
      await _reopen(app);
      await app.logIn(server.users.last);
      gate.complete();
      await app.settle();
      expect(_dialog, findsNothing);
      _expectNo(app, ['đã được ghi', _done, '100.000']);
      expect(_mine(server), [100000]);
      expect(pending.text, isNotNull);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    qaTest('đăng xuất khi đang nhập: ra được, không hỏi, không gửi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await app.tap(find.byTooltip('Tài khoản').last);
      await app.tap(find.text('Đăng xuất'));
      expect(loginButton, findsOneWidget);
      expect(_dialog, findsNothing);
      expect(server.payCalls, isEmpty);
    });

    qaTest('đăng xuất khi lần gửi còn lửng: xoá dấu', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _reviewing(tester, server, pending: pending);
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      await _press(app, _close);
      await app.tap(find.byTooltip('Tài khoản').last);
      await app.tap(find.text('Đăng xuất'));
      expect(loginButton, findsOneWidget);
      expect(pending.text, isNull);
    });
  });

  group('T14. Màn khác có số mới:', () {
    /// Thu 7.000 của đơn quá giờ đang thiếu 120.000.
    Future<void> take(QaApp app, {bool lose = false}) async {
      await _press(app, _take);
      await _fill(app, amount: '7000');
      await _press(app, _review);
      if (lose) app.server.loseReplyOnce.add(_path(_late));
      await _press(app, _write);
      if (lose) {
        await _press(app, _close);
        await _leave(app, _late);
      } else {
        _expectPaid(_late);
      }
      await _goBack(app);
    }

    for (final lose in [false, true]) {
      for (final origin in ['Đặt phòng', 'Đơn quá giờ', 'Báo cáo']) {
        qaTest('$origin${lose ? ', mất câu trả lời rồi rời màn' : ''}', (
          tester,
        ) async {
          final app = await _signIn(
            tester,
            _server(),
            size: const Size(800, 9000),
          );
          await _go(app, origin);
          if (origin == 'Báo cáo') {
            await app.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
            await app.tap(find.widgetWithText(ChoiceChip, '7 ngày qua'));
          }
          expect(find.textContaining('120.000'), findsWidgets);
          await _tapOrder(app, _late);
          await take(app, lose: lose);
          expect(_bar(origin), findsOneWidget);
          expect(find.textContaining('113.000'), findsWidgets);
          expect(find.textContaining('120.000'), findsNothing);
        });
      }
    }

    qaTest('Tổng quan', (tester) async {
      final app = await _signIn(tester, _server());
      await _go(app, 'Tổng quan');
      expect(find.textContaining('420.000'), findsOneWidget);
      await _toDetail(app, _late);
      await take(app);
      await _go(app, 'Tổng quan');
      expect(find.textContaining('413.000'), findsOneWidget);
      expect(find.textContaining('420.000'), findsNothing);
    });

    qaTest('thu hết đơn quá giờ: hết khỏi phần còn nợ của báo cáo', (
      tester,
    ) async {
      final app = await _signIn(tester, _server(), size: const Size(800, 9000));
      await _go(app, 'Báo cáo');
      await app.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
      await app.tap(find.widgetWithText(ChoiceChip, '7 ngày qua'));
      await _tapOrder(app, _late);
      await _press(app, _take);
      await _press(app, _all);
      await _choose(app, _cash);
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid(_late);
      await _goBack(app);
      expect(find.textContaining('Khách Mẫu Trễ'), findsNothing);
    });
  });

  group('T15. Khổ màn, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    for (final size in const [Size(360, 640), Size(640, 360)]) {
      qaTest('${size.width.round()}x${size.height.round()}, chữ 200%, bàn '
          'phím mở: nhập, xem lại, gửi lại, nghi trùng, gõ lý do được', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        // Không gắn ca nên giờ nào cũng có câu nhắc ca; tên ngắn vì ô đã chọn cắt
        // bớt tên dài theo thiết kế
        server.payMethods.add(
          QaMethod(28, 'CK', 'BANK_TRANSFER', account: 'A'),
        );
        final app = await _openForm(tester, server);
        _screen(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final keyboard = FakeViewPadding(
          bottom: size.width > size.height ? 180 : 280,
        );
        final list = find.byType(Scrollable).first;
        await app.settle();
        expectNoClippedText(tester);
        await tester.scrollUntilVisible(_amount, 60, scrollable: list);
        await app.tap(_amount);
        tester.view.viewInsets = keyboard;
        await app.settle();
        expect(_amount.hitTestable(), findsOneWidget);
        await tester.enterText(_amount, '100000');
        await app.settle();
        expectNoClippedText(tester);
        tester.view.resetViewInsets();
        await app.settle();
        await tester.scrollUntilVisible(_methodField, 60, scrollable: list);
        await app.tap(_methodField);
        expectNoClippedText(tester);
        await tester.ensureVisible(find.text('CK (A)').last);
        await app.settle();
        await app.tap(find.text('CK (A)').last);
        expect(tester.widget<DropdownButton<int>>(_methodField).value, 28);
        await tester.scrollUntilVisible(
          _button('Dùng tài khoản này'),
          60,
          scrollable: list,
        );
        expectNoClippedText(tester);
        final ref = _field('Mã giao dịch');
        await tester.scrollUntilVisible(ref, 60, scrollable: list);
        await tester.enterText(ref, 'FT-DAI-${'9' * 60}');
        await app.settle();
        expectNoClippedText(tester);
        await tester.ensureVisible(_button(_review));
        await app.settle();
        expect(_button(_review).hitTestable(), findsOneWidget);
        await app.tap(_button(_review));
        expectNoClippedText(tester);
        server.dropRequestOnce.add(_path());
        await _press(app, _write);
        final error = tester.getRect(find.textContaining(_uncertain));
        expect(error.top, greaterThanOrEqualTo(0));
        expect(error.bottom, lessThanOrEqualTo(size.height));
        expectNoClippedText(tester);
        await _press(app, _close);
        expectNoClippedText(tester);
        _payByOther(server, 100000);
        await _press(app, _resend);
        expectNoClippedText(tester);
        await _press(app, _resend);
        _expectDialog(['Đơn vừa ghi đúng số tiền này']);
        expectNoClippedText(tester);
        await _press(app, _addAnyway);
        final reason = _field('Lý do');
        await tester.ensureVisible(reason);
        await app.settle();
        await app.tap(reason);
        tester.view.viewInsets = keyboard;
        await app.settle();
        await tester.enterText(reason, 'Khách trả hai lần');
        await app.settle();
        expect(reason.hitTestable(), findsOneWidget);
        await _press(app, _writeAnyway);
        tester.view.resetViewInsets();
        await app.settle();
        expect(app.allSemantics, contains('$_done $_code'));
        expect(_mine(server), [100000]);
        expectNoClippedText(tester);
        handle.dispose();
      });
    }

    qaTest('360 dp, chữ 200%, hộp Vẫn thu thêm: tên ô lý do không bị cắt', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforePay = () => _payByOther(server, 100000);
      await _press(app, _write);
      _screen(tester, const Size(360, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await app.settle();
      await _press(app, _addAnyway);
      expectNoClippedText(tester);
    });

    qaTest('ô Mã giao dịch vừa hiện: khung của trình đọc màn hình đủ 48 dp', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final app = await _openForm(tester, _server());
      await _choose(app, _day);
      final node = tester.getSemantics(_field('Mã giao dịch'));
      expect(node.rect.height, greaterThanOrEqualTo(48));
      handle.dispose();
    });

    qaTest('mọi chỗ bấm có tên, vùng chạm đủ 48 dp', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openDetail(tester, server);
      Future<void> check(List<String> labels) async {
        final all = _tappables(tester);
        for (final label in labels) {
          expect(all, contains(contains(label)), reason: label);
        }
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await check([_take]);
      await _press(app, _take);
      // Ô mã vừa hiện có ca riêng ở dưới
      await _fill(app, by: _day, ref: 'FT-6');
      await check([
        'Số tiền khách trả',
        _all,
        'Phương thức',
        'Mã giao dịch',
        'Ghi chú',
        _review,
      ]);
      await _press(app, _review);
      await check([_back, _write]);
      server.beforePay = () => _payByOther(server, 100000);
      await _press(app, _write);
      await check([_viewOrder, _addAnyway]);
      await _press(app, _addAnyway);
      await check(['Lý do', _writeAnyway]);
      handle.dispose();
    });
  });
}
