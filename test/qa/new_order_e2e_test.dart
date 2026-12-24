// QA F014b: tạo đơn từ kết quả Tìm phòng. Chạy cả app thật với máy chủ giả chép
// PricingController.quote, BookingSourceService.list, OrderWriter.create. Mã
// đơn, tên khách, số điện thoại, số tiền đều là giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _full = {
  ...{permShort, permFull, permBooking, permCreate, permOverride},
  ...{permMoney, permContact, permCancel, permCheckIn},
};
final _noOverride = _full.difference({permOverride});

const _review = 'Xem lại';
const _create = 'Tạo đơn';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _maybeOurs = 'có thể là đơn bạn vừa tạo';
const _priceChanged = 'Giá hệ thống vừa thay đổi';

const _guest = 'Khách Mẫu Kín';
const _phone = '000 111 2233';
const _note = 'Ghi chú mẫu kín';

const _ordersPath = '/api/orders';
const _pricePath = '/api/price-quote';
const _sourcesPath = '/api/booking-sources';

/// Giá đủ lạ để dò rò rỉ.
const _price = 731000;
const _newPrice = 768000;

/// Mã máy chủ giả cấp cho đơn đầu tiên.
const _code = 9001;

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// 301, 302 có giá; 501 ở cơ sở 2 chưa có bảng giá.
QaServer _server({Set<String> permissions = _full}) =>
    QaServer(users: [_user(1, permissions), _user(2, _full)])
      ..backend = QaBackend.current
      ..sources = [(1, 'Nguồn A'), (2, 'Nguồn B'), (3, 'Nguồn cũ')]
      ..inactiveSources.add(3)
      ..rooms = [
        QaRoom(11, '301', 'CLEAN', price: _price),
        QaRoom(12, '302', 'CLEAN', price: 842000),
        QaRoom(21, '501', 'CLEAN', facilityId: 2),
      ];

/// Giờ Việt Nam [time] (`HH:mm`) của hôm nay cộng [addDays].
DateTime _at(String time, [int addDays = 0]) =>
    DateTime.parse('${todayInVietnam(addDays)}T$time:00+07:00');

String _iso(DateTime t) => t.toUtc().toIso8601String();

String _shownDay([int addDays = 0]) =>
    todayInVietnam(addDays).split('-').reversed.join('/');

/// Thân lệnh tạo cho điều kiện mặc định của màn Tìm phòng, phòng 301.
Map<String, Object?> _body([Map<String, Object?> more = const {}]) => {
  'roomId': 11,
  'checkInAt': _iso(_at('14:00')),
  'checkOutAt': _iso(_at('12:00', 1)),
  'guestCount': 2,
  'bookingSourceId': 1,
  'guestName': _guest,
  'phone': _phone,
  'roomCharge': _price,
  'priceOverrideReason': null,
  'note': _note,
  'initialPayment': null,
  ...more,
};

/// Lễ tân thứ hai đặt phòng 301 cùng giờ từ máy của họ.
void _bookByOther(QaServer server) {
  final (status, _) = server.act(
    server.users.last,
    'POST',
    _ordersPath,
    body: _body({'guestName': 'Khách Máy Khác', 'phone': null}),
  );
  expect(status, 201);
}

final _dialog = find.byType(AlertDialog);
final _dropdown = find.byType(DropdownButton<int>);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);
Finder _field(String label) => find.widgetWithText(TextField, label);
Finder _inDialog(Finder f) => find.descendant(of: _dialog, matching: f);
Finder _bar(String title) => find.widgetWithText(AppBar, title);
Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(_button(label)).enabled;

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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

/// Mở app, tìm phòng 14:00 hôm nay tới 12:00 mai.
Future<QaApp> _search(WidgetTester tester, QaServer server) async {
  _screen(tester, const Size(800, 3000));
  final app = await QaApp.signedIn(tester, server);
  await _searchDefault(app);
  return app;
}

Future<void> _searchDefault(QaApp app) async {
  await _go(app, 'Tìm phòng');
  for (var i = 0; i < 2; i++) {
    await app.tap(find.text('Chọn ngày và giờ').first);
    await app.tap(find.text('OK'));
    await app.tap(find.text('OK'));
  }
  await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
}

Finder _book([String room = '301']) => _button('Đặt phòng $room');

Future<QaApp> _openForm(
  WidgetTester tester,
  QaServer server, [
  String room = '301',
]) async {
  final app = await _search(tester, server);
  await app.tap(_book(room));
  expect(_bar('Đặt phòng $room'), findsOneWidget);
  return app;
}

Future<void> _type(QaApp app, String label, String text) async {
  await app.tester.ensureVisible(_field(label));
  await app.tester.enterText(_field(label), text);
  await app.tester.pump();
}

Future<void> _pickSource(QaApp app, [String name = 'Nguồn A']) async {
  await app.tester.ensureVisible(_dropdown);
  await app.settle();
  await app.tap(_dropdown);
  await app.tap(find.text(name).last);
}

Future<void> _fill(QaApp app) async {
  await _type(app, 'Tên khách', _guest);
  await _type(app, 'Số điện thoại', _phone);
  await _type(app, 'Ghi chú', _note);
  await _pickSource(app);
}

Future<void> _press(QaApp app, String label) async {
  await app.tester.ensureVisible(_button(label));
  await app.settle();
  await app.tap(_button(label));
}

/// Form đã điền, hộp xem lại đang mở.
Future<QaApp> _reviewing(WidgetTester tester, QaServer server) async {
  final app = await _openForm(tester, server);
  await _fill(app);
  await _press(app, _review);
  expect(_dialog, findsOneWidget);
  return app;
}

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

Future<void> _reopen(QaApp app) async {
  app
    ..background()
    ..foreground();
  await app.settle();
}

/// Quản lý cấp [permission] cho người đang dùng, app đọc lại quyền.
Future<void> _grant(QaApp app, String permission) async {
  app.server.users.first.permissions.add(permission);
  unawaited(app.dependencies.session.reloadPermissions());
  await app.settle();
}

bool _isCreate(QaCall c) => c.method == 'POST' && c.path == _ordersPath;

/// Giữ câu trả lời của yêu cầu kế tiếp thoả [test].
Completer<void> _hold(QaServer server, bool Function(QaCall c) test) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || !test(c)) return null;
    held = true;
    return gate;
  };
  return gate;
}

void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget);

/// Đơn đã tạo, chi tiết đơn đó đang mở.
void _expectCreated([int code = _code]) {
  expect(_dialog, findsNothing);
  expect(_bar('Đơn $code'), findsOneWidget);
  expect(find.text('Đã tạo đơn $code'), findsOneWidget);
}

void _expectOneOrder(QaServer server, {String by = 'letan.1'}) {
  expect(server.createWrites, [(code: _code, by: by)]);
  expect(server.bookings, hasLength(1));
}

/// Mọi lần gửi cùng một khoá, cùng một thân.
void _expectSameSends(QaServer server, int sends) {
  final sent = server.createCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((s) => s.key).toSet(), hasLength(1));
  expect(sent.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect(sent.map((s) => s.raw).toSet(), hasLength(1));
}

/// Không thông tin khách ở chữ trên màn, trình đọc màn hình, kho lưu.
void _expectNoGuest(QaApp app) {
  for (final text in [
    app.allText,
    app.allSemantics,
    '${app.store.token}',
    ...app.store.written,
  ]) {
    for (final secret in [_guest, _phone, _note]) {
      expect(text, isNot(contains(secret)));
    }
  }
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}'),
  RegExp('$_price|$_newPrice|842000|650000'),
  RegExp(r'\d\s*(₫|đ|đồng)(?!\p{L})', unicode: true),
];

void _expectNoMoney(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final sign in _moneySigns) {
      expect(text, isNot(contains(sign)));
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

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    (int, Map<String, Object?>) send([
      Map<String, Object?> more = const {},
      String? key,
    ]) {
      final (status, json) = server.act(
        user,
        'POST',
        _ordersPath,
        body: _body(more),
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    test('quyền, khoá, dạng thân', () {
      user.permissions.remove(permCreate);
      expect(codeOf(send()), (403, 'FORBIDDEN'));
      user.permissions.add(permCreate);
      expect(codeOf(send(const {}, 'ngan')), (400, 'IDEMPOTENCY_KEY_INVALID'));
      for (final bad in <Map<String, Object?>>[
        {'bookingSourceId': null},
        {'guestName': '  '},
        {'guestName': 'x' * 151},
        {'phone': '09a'},
        {'phone': '0' * 31},
        {'roomId': null},
        {'checkInAt': null},
        {'checkInAt': '2026-12-23T14:00:00'},
        {'guestCount': 0},
        {'guestCount': 51},
        {'roomCharge': null},
        {'roomCharge': -1},
        {'roomCharge': 10000000001},
        {'priceOverrideReason': 'x' * 501},
        {'note': 'x' * 2001},
        {'checkOutAt': _iso(_at('14:00'))},
        {'checkOutAt': _iso(_at('14:00', 32))},
      ]) {
        expect(send(bad).$1, 400, reason: '$bad');
      }
      expect(server.createWrites, isEmpty);
    });

    test('phòng, nguồn, khoá, giá, trùng giờ: đúng thứ tự và mã', () {
      expect(codeOf(send({'roomId': 99})), (404, 'NOT_FOUND'));
      server.room(11).salesSuspended = true;
      expect(codeOf(send({'bookingSourceId': 3})), (409, 'ROOM_SUSPENDED'));
      server.room(11).salesSuspended = false;
      server.locks = [QaLock(11, _at('12:00', 1), _at('13:00', 1))];
      expect(codeOf(send({'bookingSourceId': 3})), (404, 'NOT_FOUND'));
      expect(codeOf(send({'bookingSourceId': 9})), (404, 'NOT_FOUND'));
      // Khoá chạm phần phút dọn, xét trước giá
      expect(codeOf(send({'roomCharge': 1})), (409, 'ROOM_LOCKED'));
      server.locks.single.deleted = true;

      final (status, body) = send({'roomCharge': 1});
      expect((status, body['code']), (422, 'INVALID'));
      expect(body['message'], contains('731000 đồng'));
      user.permissions.remove(permOverride);
      final (denied, reply) = send({
        'roomCharge': 1,
        'priceOverrideReason': 'x',
      });
      expect((denied, reply['code']), (403, 'FORBIDDEN'));
      expect(reply['message'], contains('731000 đồng'));
      // Chưa có bảng giá: giá hệ thống là 0
      expect(send({'roomId': 21, 'roomCharge': 1}).$1, 403);
      user.permissions.add(permOverride);
      expect(
        send({'roomId': 21, 'roomCharge': 1}).$2['priceOverrideReason'],
        startsWith('Chưa có giá hệ thống'),
      );
    });

    test('trùng giờ kèm 30 phút dọn, chạm mép thì được', () {
      expect(send().$1, 201);
      String at(DateTime t, int minutes) =>
          _iso(t.add(Duration(minutes: minutes)));
      final (start, end) = (_at('14:00'), _at('12:00', 1));
      final (status, body) = send({
        'checkInAt': at(end, 29),
        'checkOutAt': at(end, 300),
      });
      expect((status, body['code']), (409, 'ORDER_OVERLAP'));
      expect((body['details']! as Map)['orderCode'], _code);
      expect(body['message'], contains('(tính cả 30 phút dọn)'));
      expect(
        send({'checkInAt': at(start, -300), 'checkOutAt': at(start, -29)}).$1,
        409,
      );
      expect(
        send({'checkInAt': at(end, 30), 'checkOutAt': at(end, 300)}).$1,
        201,
      );
      expect(
        send({'checkInAt': at(start, -300), 'checkOutAt': at(start, -30)}).$1,
        201,
      );
      server.booking(_code).status = 'CANCELLED';
      expect(send().$1, 201);
    });

    test('cùng khoá: trả lại đơn cũ dù giá đã đổi, khác nội dung thì 422, bị '
        'từ chối thì khoá không bị giữ; lọc theo quyền lúc trả', () {
      server.room(11).salesSuspended = true;
      expect(send(const {}, 'khoa-mau-1').$1, 409);
      server.room(11).salesSuspended = false;
      final first = send(const {}, 'khoa-mau-1');
      expect(codeOf(first), (201, _code));
      server.room(11).price = 1;
      final again = send(const {}, 'khoa-mau-1');
      expect(again.$1, 201);
      expect(jsonEncode(again.$2), jsonEncode(first.$2));
      expect(codeOf(send({'note': null}, 'khoa-mau-1')), (
        422,
        'IDEMPOTENCY_KEY_REUSED',
      ));
      user.permissions.removeAll([permMoney, permContact]);
      final masked = send(const {}, 'khoa-mau-1').$2;
      expect((masked['money'], masked['customerPhone']), (null, null));
      server.refuseWriteOnce = QaRefusal.inProgress;
      expect(codeOf(send(const {}, 'khoa-mau-1')), (409, 'IN_PROGRESS'));
      _expectOneOrder(server);
      expect(server.notifications.single.type, 'BOOKING_CREATED');
      expect(server.customers.single.phone, _phone);
    });

    test('báo giá: đòi booking.view, theo số khách, 422 khi chưa có bảng '
        'giá; nguồn: có cả dòng đã ngừng', () {
      (int, Map<String, Object?>) quote(Map<String, String> more) {
        final (status, json) = server.act(
          user,
          'GET',
          _pricePath,
          query: {
            'roomId': '11',
            'checkInAt': _iso(_at('14:00')),
            'checkOutAt': _iso(_at('12:00', 1)),
            ...more,
          },
        );
        return (status, (json! as Map).cast());
      }

      expect(quote({}).$2['price'], _price);
      expect(
        quote({'guestCount': '3'}).$2['price'],
        _price + QaRoom.extraGuestPrice,
      );
      expect(codeOf(quote({'roomId': '21'})), (422, 'INVALID'));
      expect(codeOf(quote({'roomId': '99'})), (404, 'NOT_FOUND'));
      expect(quote({'roomId': ''}).$1, 400);
      expect(quote({'checkOutAt': ''}).$1, 400);
      user.permissions.remove(permMoney);
      expect(quote({}).$1, 200);
      user.permissions.clear();
      expect(quote({}).$1, 403);
      final (_, json) = server.act(user, 'GET', _sourcesPath);
      expect(
        [for (final s in (json! as Map)['items'] as List) (s as Map)['active']],
        [true, true, false],
      );
    });
  });

  group('Nút Đặt phòng:', () {
    for (final (missing, shown) in [
      (<String>{}, true),
      ({permOverride}, true),
      ({permCreate}, false),
      ({permMoney}, false),
    ]) {
      qaTest('thiếu ${missing.isEmpty ? 'không gì' : missing.single}: '
          '${shown ? 'có' : 'không có'} nút', (tester) async {
        await _search(tester, _server(permissions: _full.difference(missing)));
        expect(find.textContaining('Phòng 301'), findsWidgets);
        for (final room in ['301', '302', '501']) {
          expect(_book(room), shown ? findsOneWidget : findsNothing);
        }
      });
    }

    qaTest('bấm đúp chỉ mở một form; Back về đúng kết quả đang xem', (
      tester,
    ) async {
      final app = await _search(tester, _server());
      await tester.tap(_book());
      await tester.tap(_book(), warnIfMissed: false);
      await app.settle();
      await _back(app);
      expect(_bar('Tìm phòng'), findsOneWidget);
      expect(_book(), findsOneWidget);
    });
  });

  group('Cả luồng:', () {
    qaTest('đúng nội dung đã xem lại, một đơn, mở chi tiết, Back về Tìm phòng '
        'thì phòng hết trống', (tester) async {
      final server = _server();
      final app = await _search(tester, server);
      // Số khách khác mặc định để giá có phụ thu
      await app.tap(find.text('Đổi điều kiện'));
      await app.tap(find.byTooltip('Thêm khách'));
      await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
      await app.tap(_book());
      expect(find.text('Giá hệ thống 842.000 đ'), findsOneWidget);
      await _type(app, 'Tên khách', '  $_guest ');
      await _type(app, 'Số điện thoại', ' $_phone ');
      await _type(app, 'Ghi chú', ' $_note ');
      await _pickSource(app, 'Nguồn B');
      await _press(app, _review);
      expect(server.createCalls, isEmpty);
      for (final text in [
        'Tạo đơn phòng 301',
        'Cơ sở Mẫu Một',
        'Giờ nhận 14:00 ${_shownDay()}',
        'Giờ trả 12:00 ${_shownDay(1)}',
        'Khách $_guest',
        'Điện thoại $_phone',
        'Nguồn Nguồn B',
        'Tiền phòng 842.000 đ',
        'Ghi chú: $_note',
        'Đơn tạo ra chưa thu tiền.',
      ]) {
        expect(_inDialog(find.text(text)), findsOneWidget, reason: text);
      }
      expect(_inDialog(find.textContaining('3 khách')), findsOneWidget);
      await _press(app, _create);
      _expectCreated();
      _expectOneOrder(server);
      expect(
        server.createCalls.single.body,
        _body({'guestCount': 3, 'bookingSourceId': 2, 'roomCharge': 842000}),
      );
      expect(server.priceQuotes.last.query, {
        'roomId': '11',
        'checkInAt': _iso(_at('14:00')),
        'checkOutAt': _iso(_at('12:00', 1)),
        'guestCount': '3',
      });
      final searches = server.searches.length;
      await _back(app);
      expect(_bar('Tìm phòng'), findsOneWidget);
      expect(server.searches.length, greaterThanOrEqualTo(searches));
      expect(_book(), findsNothing);
      expect(_book('302'), findsOneWidget);
      app.expectNoReuse();
    });

    qaTest('Lịch phòng, Đặt phòng, Tổng quan có số mới', (tester) async {
      final server = _server();
      final app = await _search(tester, server);
      String arrivals() => tester
          .widgetList<Text>(
            find.descendant(
              of: find
                  .ancestor(
                    of: find.text('Đơn sắp nhận hôm nay'),
                    matching: find.byType(Card),
                  )
                  .first,
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data)
          .join('|');
      await _go(app, 'Tổng quan');
      expect(arrivals(), contains('0'));
      for (final screen in ['Lịch phòng', 'Đặt phòng']) {
        await _go(app, screen);
        expect(find.textContaining(_guest), findsNothing);
      }
      await _go(app, 'Tìm phòng');
      await app.tap(_book());
      await _fill(app);
      await _press(app, _review);
      await _press(app, _create);
      _expectCreated();
      await _back(app);
      for (final screen in ['Lịch phòng', 'Đặt phòng']) {
        await _go(app, screen);
        expect(find.textContaining(_guest), findsWidgets, reason: screen);
      }
      await _go(app, 'Tổng quan');
      expect(arrivals(), contains('1'));
    });

    qaTest('không tải được chi tiết vẫn nói đã tạo đơn số mấy', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.down.add('/api/orders/$_code');
      await _press(app, _create);
      _expectCreated();
      _expectOneOrder(server);
    });
  });

  group('Giá:', () {
    qaTest('giá về muộn bị bỏ, gửi giá mới', (tester) async {
      final server = _server();
      final app = await _search(tester, server);
      final late = _hold(server, (c) => c.path == _pricePath);
      await app.tap(_book());
      expect(find.text('Đang tính giá…'), findsOneWidget);
      server.room(11).price = _newPrice;
      await _reopen(app);
      expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
      late.complete();
      await app.settle();
      expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
      expect(find.text('768.000'), findsOneWidget);
      await _fill(app);
      await _press(app, _review);
      await _press(app, _create);
      expect(server.createCalls.single.body['roomCharge'], _newPrice);
      _expectCreated();
    });

    for (final permissions in [_full, _noOverride]) {
      final who = permissions == _full ? 'được chốt giá' : 'không được chốt';

      qaTest('$who: giá đổi trước khi xem lại thì dừng, hiện giá mới', (
        tester,
      ) async {
        final server = _server(permissions: permissions);
        final app = await _openForm(tester, server);
        await _fill(app);
        server.room(11).price = _newPrice;
        await _press(app, _review);
        expect(_dialog, findsNothing);
        _expectText(_priceChanged);
        expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
        // Màn Tìm phòng bên dưới còn giá lúc tìm
        expect(find.textContaining('731.000'), findsNothing);
        expect(find.text('731.000'), findsNothing);
        await _press(app, _review);
        await _press(app, _create);
        expect(server.createCalls.single.body['roomCharge'], _newPrice);
        expect(server.createCalls.single.body['priceOverrideReason'], isNull);
        _expectCreated();
      });

      qaTest('$who: giá đổi khi hộp mở, app trở lại thì gỡ hộp', (
        tester,
      ) async {
        final server = _server(permissions: permissions);
        final app = await _reviewing(tester, server);
        server.room(11).price = _newPrice;
        await _reopen(app);
        expect(_dialog, findsNothing);
        _expectText(_priceChanged);
        expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
        expect(server.createCalls, isEmpty);
      });

      qaTest('$who: giá đổi đúng lúc bấm gửi: máy chủ chặn, câu không có số '
          'tiền, đóng thì thấy giá mới, gửi lại bằng khoá mới', (tester) async {
        final server = _server(permissions: permissions);
        final app = await _reviewing(tester, server);
        server.beforeCreate = () => server.room(11).price = _newPrice;
        await _press(app, _create);
        expect(
          server.createCalls.single.status,
          permissions == _full ? 422 : 403,
        );
        expect(_dialog, findsOneWidget);
        for (final text in ['768', 'đồng', '731000']) {
          expect(app.allText, isNot(contains(text)));
        }
        expect(_inDialog(_button(_resend)), findsNothing);
        await _press(app, _close);
        expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
        expect(find.text(_guest), findsOneWidget);
        await _press(app, _review);
        await _press(app, _create);
        _expectCreated();
        _expectOneOrder(server);
        expect(server.createCalls.map((c) => c.key).toSet(), hasLength(2));
        expect(server.createCalls.last.body['roomCharge'], _newPrice);
      });
    }

    qaTest('chốt tay: cần lý do, gửi giá và lý do; giá hệ thống đổi thì giữ '
        'giá chốt nhưng dừng lại', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await _type(app, 'Tiền phòng', '650000');
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('hãy ghi lý do');
      await _type(app, 'Lý do chốt giá', 'Khách quen mẫu');
      server.room(11).price = _newPrice;
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText(_priceChanged);
      expect(find.text('650.000'), findsOneWidget);
      await _press(app, _review);
      expect(
        _inDialog(find.text('Giá chốt tay, giá hệ thống 768.000 đ.')),
        findsOneWidget,
      );
      await _press(app, _create);
      _expectCreated();
      final order = server.booking(_code);
      expect((order.roomCharge, order.systemPrice), (650000, _newPrice));
      expect(order.priceOverrideReason, 'Khách quen mẫu');
    });

    qaTest('chưa có bảng giá: có quyền thì gõ giá, không cần lý do; thiếu '
        'quyền thì không tạo được', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server, '501');
      expect(find.text('Chưa có giá hệ thống'), findsOneWidget);
      await _fill(app);
      await _type(app, 'Tiền phòng', '650000');
      await _press(app, _review);
      await _press(app, _create);
      _expectCreated();
      expect(server.booking(_code).roomCharge, 650000);

      final other = _server(permissions: _noOverride);
      await _openForm(tester, other, '501');
      expect(_enabled(tester, _review), isFalse);
      _expectText('Nhờ người được chốt giá');
    });

    qaTest('loại phòng vừa có bảng giá lúc gửi giá tự gõ: không lộ giá, đóng '
        'thì phải ghi lý do', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server, '501');
      await _fill(app);
      await _type(app, 'Tiền phòng', '650000');
      await _press(app, _review);
      server.beforeCreate = () => server.room(21).price = _newPrice;
      await _press(app, _create);
      expect(server.createCalls.single.status, 422);
      expect(app.allText, isNot(contains('768')));
      await _press(app, _close);
      expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
      expect(find.text('650.000'), findsOneWidget);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('hãy ghi lý do');
      expect(server.createWrites, isEmpty);
    });

    qaTest('không lấy lại được giá: không mở hộp, thử lại được', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      server.down.add(_pricePath);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('Chưa lấy lại được giá');
      server.down.clear();
      await _press(app, 'Thử lại');
      await _press(app, _review);
      expect(_dialog, findsOneWidget);
    });
  });

  group('Tối đa một đơn:', () {
    qaTest('bấm đúp Xem lại, Tạo đơn, Back khi đang gửi', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await tester.tap(_button(_review));
      await tester.tap(_button(_review), warnIfMissed: false);
      await app.settle();
      expect(_dialog, findsOneWidget);
      final gate = _hold(server, _isCreate);
      final go = _inDialog(_button(_create));
      await tester.tap(go);
      await tester.tap(go, warnIfMissed: false);
      await tester.pump();
      await tester.tap(_inDialog(_button('Đang gửi…')), warnIfMissed: false);
      await _back(app);
      expect(_dialog, findsOneWidget);
      gate.complete();
      await app.settle();
      _expectCreated();
      _expectSameSends(server, 1);
      _expectOneOrder(server);
    });

    qaTest('rơi trước khi tới, lỗi 500, đang xử lý, bận, mất câu trả lời, hết '
        'hạn token: gửi lại cùng khoá', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.dropRequestOnce.add(_ordersPath);
      await _press(app, _create);
      _expectText(_uncertain);
      server.refuseWriteOnce = QaRefusal.internal;
      await _press(app, _resend);
      _expectText(_uncertain);
      server.refuseWriteOnce = QaRefusal.inProgress;
      await _press(app, _resend);
      _expectText('đang được xử lý');
      server.refuseWriteOnce = QaRefusal.busy;
      await _press(app, _resend);
      _expectText('đang bận');
      expect(server.createWrites, isEmpty);
      server.loseReplyOnce.add(_ordersPath);
      await _press(app, _resend);
      _expectText(_uncertain);
      server.expireAccessTokens();
      await _press(app, _resend);
      _expectCreated();
      expect(server.createCalls.map((c) => c.status), [
        ...[null, 500, 409, 503, 201, 401, 201],
      ]);
      _expectSameSends(server, 7);
      _expectOneOrder(server);
      app.expectNoReuse();
    });

    for (final landed in [true, false]) {
      final when = landed ? 'sau khi máy chủ ghi' : 'trước khi tới máy chủ';
      Future<QaApp> closedUnclear(WidgetTester tester, QaServer server) async {
        final app = await _reviewing(tester, server);
        (landed ? server.loseReplyOnce : server.dropRequestOnce).add(
          _ordersPath,
        );
        await _press(app, _create);
        _expectText(_uncertain);
        await _press(app, _close);
        _expectText('chưa rõ kết quả, đơn có thể đã được tạo');
        return app;
      }

      qaTest('mất câu trả lời $when, đóng hộp, tạo lại nguyên nội dung', (
        tester,
      ) async {
        final server = _server();
        final app = await closedUnclear(tester, server);
        await _press(app, _review);
        await _press(app, _create);
        _expectCreated();
        _expectSameSends(server, 2);
        _expectOneOrder(server);
      });

      qaTest('mất câu trả lời $when, đóng hộp, sửa rồi tạo', (tester) async {
        final server = _server();
        final app = await closedUnclear(tester, server);
        await _type(app, 'Ghi chú', 'Sửa mẫu');
        await _press(app, _review);
        await _press(app, _create);
        expect(server.createCalls.map((c) => c.key).toSet(), hasLength(2));
        _expectOneOrder(server);
        if (!landed) {
          _expectCreated();
          expect(server.booking(_code).note, 'Sửa mẫu');
          return;
        }
        _expectText(_maybeOurs);
        _expectText('cũng có thể là đơn của người khác');
        expect(_inDialog(_button(_resend)), findsNothing);
        await _press(app, 'Mở đơn $_code');
        expect(_bar('Đơn $_code'), findsOneWidget);
        // Chưa chắc là của mình thì không nói đã tạo
        expect(find.text('Đã tạo đơn $_code'), findsNothing);
        await _back(app);
        expect(_bar('Đặt phòng 301'), findsOneWidget);
        // Trả nội dung về như lần đầu: cùng khoá, máy chủ trả đơn đã ghi
        await _type(app, 'Ghi chú', _note);
        await _press(app, _review);
        await _press(app, _create);
        _expectCreated();
        expect(server.createCalls.last.key, server.createCalls.first.key);
        _expectOneOrder(server);
      });

      qaTest('mất câu trả lời $when, giá đổi rồi tạo lại', (tester) async {
        final server = _server();
        final app = await closedUnclear(tester, server);
        server.room(11).price = _newPrice;
        await _press(app, _review);
        expect(_dialog, findsNothing);
        _expectText(_priceChanged);
        await _press(app, _review);
        await _press(app, _create);
        _expectOneOrder(server);
        if (landed) {
          _expectText(_maybeOurs);
        } else {
          _expectCreated();
          expect(server.booking(_code).roomCharge, _newPrice);
        }
      });

      qaTest('mất câu trả lời $when, giá đổi lúc app bị che khi hộp còn mở, '
          'gửi lại', (tester) async {
        final server = _server(permissions: _noOverride);
        final app = await _reviewing(tester, server);
        (landed ? server.loseReplyOnce : server.dropRequestOnce).add(
          _ordersPath,
        );
        await _press(app, _create);
        server.room(11).price = _newPrice;
        await _reopen(app);
        // Hộp đã gửi thì giữ, nội dung không đổi
        expect(_inDialog(find.text('Tiền phòng 731.000 đ')), findsOneWidget);
        await _press(app, _resend);
        _expectSameSends(server, 2);
        if (landed) {
          _expectCreated();
          _expectOneOrder(server);
        } else {
          expect(server.createCalls.last.status, 403);
          expect(server.createWrites, isEmpty);
        }
      });

      qaTest('mất câu trả lời $when, rời form: có hỏi, nói đơn có thể đã được '
          'tạo; về Tìm phòng thấy đúng phòng còn trống', (tester) async {
        final server = _server();
        final app = await closedUnclear(tester, server);
        await _back(app);
        expect(
          _inDialog(find.textContaining('có thể đã được tạo')),
          findsOneWidget,
        );
        await _press(app, 'Bỏ');
        expect(_bar('Tìm phòng'), findsOneWidget);
        expect(_book(), landed ? findsNothing : findsOneWidget);
      });
    }

    qaTest('chưa rõ, giá đổi khi hộp còn mở, đóng hộp rồi tạo lại: vẫn một '
        'đơn, form theo giá mới', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.loseReplyOnce.add(_ordersPath);
      await _press(app, _create);
      server.room(11).price = _newPrice;
      await _reopen(app);
      await _press(app, _close);
      expect(find.text('Giá hệ thống 768.000 đ'), findsOneWidget);
      await _press(app, _review);
      expect(_inDialog(find.text('Tiền phòng 768.000 đ')), findsOneWidget);
      await _press(app, _create);
      _expectText(_maybeOurs);
      _expectOneOrder(server);
    });

    qaTest('hộp bị gỡ khi đang gửi, tạo lại lúc lệnh đầu chưa về: cùng khoá, '
        'một đơn, mở một chi tiết', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      final gate = _hold(server, _isCreate);
      await _press(app, _create);
      server.users.first.permissions.remove(permOverride);
      await _reopen(app);
      expect(_dialog, findsNothing);
      await _press(app, _review);
      await _press(app, _create);
      _expectCreated();
      gate.complete();
      await app.settle();
      _expectCreated();
      _expectSameSends(server, 2);
      _expectOneOrder(server);
      await _back(app);
      expect(_bar('Tìm phòng'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    qaTest('hộp bị gỡ khi đang gửi, đơn về lúc hộp sau đang mở: đóng hộp thì '
        'thấy đã tạo, mở được', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      final gate = _hold(server, _isCreate);
      await _press(app, _create);
      server.users.first.permissions.remove(permOverride);
      await _reopen(app);
      await _press(app, _review);
      gate.complete();
      await app.settle();
      if (_dialog.evaluate().isNotEmpty) await _press(app, 'Sửa lại');
      _expectText('Đã tạo đơn $_code');
      await _press(app, 'Mở đơn');
      _expectCreated();
      _expectSameSends(server, 1);
      _expectOneOrder(server);
    });

    qaTest('bấm Back lúc đang kiểm lại giá: không gửi, không có hai hộp', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      final gate = _hold(server, (c) => c.path == _pricePath);
      await _press(app, _review);
      expect(_button('Đang kiểm lại giá…'), findsOneWidget);
      await _back(app);
      gate.complete();
      await app.settle();
      expect(_dialog, findsOneWidget);
      expect(find.text('Bỏ đơn đang nhập?'), findsOneWidget);
      await _press(app, 'Ở lại');
      expect(_dialog, findsNothing);
      expect(find.text(_guest), findsOneWidget);
      await _press(app, _review);
      await _press(app, _create);
      _expectCreated();
      _expectOneOrder(server);
    });

    qaTest('hai lần chưa rõ với hai nội dung: vẫn một đơn, nói có thể là đơn '
        'của mình', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.loseReplyOnce.add(_ordersPath);
      await _press(app, _create);
      await _press(app, _close);
      await _type(app, 'Ghi chú', 'Sửa mẫu');
      await _press(app, _review);
      server.dropRequestOnce.add(_ordersPath);
      await _press(app, _create);
      _expectText(_uncertain);
      await _press(app, _resend);
      _expectText(_maybeOurs);
      _expectOneOrder(server);
    });

    qaTest('người khác vừa đặt, chưa từng mất câu trả lời: chỉ câu máy chủ; '
        'giữ nội dung', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforeCreate = () => _bookByOther(server);
      await _press(app, _create);
      _expectText('Phòng 301 đã có đơn $_code từ 14:00 ${_shownDay()}');
      expect(find.textContaining('vừa tạo'), findsNothing);
      expect(find.textContaining('chưa rõ'), findsNothing);
      await _press(app, _close);
      expect(find.textContaining('chưa rõ'), findsNothing);
      expect(find.text(_guest), findsOneWidget);
      _expectOneOrder(server, by: 'letan.2');
      await _press(app, _review);
      await _press(app, _create);
      expect(server.createCalls.map((c) => c.key).toSet(), hasLength(2));
      expect(find.textContaining('vừa tạo'), findsNothing);
      await _press(app, 'Mở đơn $_code');
      expect(find.textContaining('Khách Máy Khác'), findsWidgets);
      expect(find.text('Đã tạo đơn $_code'), findsNothing);
    });

    qaTest('rơi trước khi tới, người khác đặt mất, gửi lại: không nhận là đơn '
        'của mình', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.dropRequestOnce.add(_ordersPath);
      await _press(app, _create);
      _bookByOther(server);
      await _press(app, _resend);
      expect(server.createCalls.last.status, 409);
      expect(find.textContaining('Đã tạo đơn'), findsNothing);
      expect(_button('Mở đơn $_code'), findsOneWidget);
      _expectOneOrder(server, by: 'letan.2');
    });
  });

  group('Phòng, nguồn đổi giữa chừng:', () {
    for (final (name, change, message)
        in <(String, void Function(QaServer), String)>[
          (
            'phòng bị khoá',
            (s) => s.locks = [QaLock(11, _at('20:00'), _at('22:00'))],
            'Phòng 301 đang khoá (Khác)',
          ),
          (
            'phòng ngừng bán',
            (s) => s.room(11).salesSuspended = true,
            'Phòng 301 đang ngừng bán.',
          ),
        ]) {
      qaTest('$name: câu máy chủ, giữ nội dung, về Tìm phòng thì hết phòng '
          'đó', (tester) async {
        final server = _server();
        final app = await _reviewing(tester, server);
        change(server);
        await _press(app, _create);
        _expectText(message);
        expect(_inDialog(_button(_resend)), findsNothing);
        await _press(app, _close);
        expect(find.text(_guest), findsOneWidget);
        expect(server.createWrites, isEmpty);
        await _back(app);
        await _press(app, 'Bỏ');
        expect(_bar('Tìm phòng'), findsOneWidget);
        expect(_book(), findsNothing);
      });
    }

    qaTest('nguồn ngừng dùng: câu máy chủ, bỏ lựa chọn, chọn nguồn khác thì '
        'tạo được', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await app.tap(_dropdown);
      expect(find.text('Nguồn cũ'), findsNothing);
      await app.tap(find.text('Nguồn A').last);
      await _type(app, 'Tên khách', _guest);
      await _press(app, _review);
      server.inactiveSources.add(1);
      await _press(app, _create);
      _expectText('Không tìm thấy nguồn khách đang dùng.');
      await _press(app, _close);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('Hãy chọn nguồn khách');
      expect(server.createCalls, hasLength(1));
      await _pickSource(app, 'Nguồn B');
      await _press(app, _review);
      expect(_inDialog(find.text('Nguồn Nguồn B')), findsOneWidget);
      await _press(app, _create);
      _expectCreated();
      expect(server.booking(_code).sourceId, 2);
      expect(server.booking(_code).phone, isNull);
    });

    qaTest('không tải được nguồn: không xem lại được, thử lại được', (
      tester,
    ) async {
      final server = _server();
      final app = await _search(tester, server);
      server.down.add(_sourcesPath);
      await app.tap(_book());
      expect(_enabled(tester, _review), isFalse);
      server.down.clear();
      await _press(app, 'Thử lại');
      expect(_dropdown, findsOneWidget);
    });
  });

  group('Quyền, phiên, người dùng:', () {
    for (final stage in ['form', 'hộp', 'đang gửi']) {
      Future<(QaApp, Completer<void>)> at(
        WidgetTester tester,
        QaServer server,
      ) async {
        final app = await _openForm(tester, server);
        await _fill(app);
        if (stage != 'form') await _press(app, _review);
        final gate = _hold(server, _isCreate);
        if (stage == 'đang gửi') await _press(app, _create);
        return (app, gate);
      }

      for (final permission in [permCreate, permMoney]) {
        qaTest('rút $permission khi $stage: gỡ hộp, không còn thông tin khách; '
            'đơn về muộn thì nói đã tạo', (tester) async {
          final handle = tester.ensureSemantics();
          final server = _server();
          final (app, gate) = await at(tester, server);
          server.users.first.permissions.remove(permission);
          await _reopen(app);
          expect(_dialog, findsNothing);
          _expectText('chưa được tạo đơn');
          _expectNoGuest(app);
          if (permission == permMoney) _expectNoMoney(app);
          gate.complete();
          await app.settle();
          if (stage == 'đang gửi') {
            _expectOneOrder(server);
            _expectText('Đã tạo đơn $_code');
          } else {
            expect(server.createCalls, isEmpty);
          }
          _expectNoGuest(app);
          if (permission == permMoney) _expectNoMoney(app);
          // Có lại quyền cũng không hiện lại
          await _grant(app, permission);
          expect(find.textContaining('chưa được tạo đơn'), findsNothing);
          _expectNoGuest(app);
          expect(tester.takeException(), isNull);
          handle.dispose();
        });
      }

      qaTest('hết phiên khi $stage, người khác vào', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final (app, gate) = await at(tester, server);
        server.revokeAllSessions();
        await _reopen(app);
        expect(loginButton, findsOneWidget);
        expect(find.text(expiredText), findsOneWidget);
        expect(_dialog, findsNothing);
        _expectNoGuest(app);
        await app.logIn(server.users.last);
        gate.complete();
        await app.settle();
        expect(_dialog, findsNothing);
        expect(app.allText, isNot(contains('Đã tạo đơn')));
        _expectNoGuest(app);
        expect(server.createCalls, hasLength(stage == 'đang gửi' ? 1 : 0));
        expect(tester.takeException(), isNull);
        handle.dispose();
      });
    }

    qaTest('đăng xuất khi form đang mở, người khác vào', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      _expectNoGuest(app);
      await app.logIn(server.users.last);
      _expectNoGuest(app);
      await _searchDefault(app);
      await app.tap(_book());
      _expectNoGuest(app);
      handle.dispose();
    });

    qaTest('rút booking.create khi đang gửi rồi mất câu trả lời: phải nói đơn '
        'có thể đã được tạo', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      final gate = _hold(server, _isCreate);
      server.loseReplyWhen = _isCreate;
      await _press(app, _create);
      server.users.first.permissions.remove(permCreate);
      await _reopen(app);
      gate.complete();
      await app.settle();
      _expectOneOrder(server);
      expect(find.textContaining('có thể đã được tạo'), findsOneWidget);
    });

    for (final permission in [permCreate, permMoney]) {
      qaTest('rút $permission lúc hộp mở mà app chưa biết: bị từ chối hay '
          'được nhận đều không lộ thêm tiền', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server(permissions: _noOverride);
        final app = await _reviewing(tester, server);
        // Giá đổi cùng lúc nên câu 403 của máy chủ có giá mới
        server.beforeCreate = () {
          server.users.first.permissions.remove(permission);
          server.room(11).price = _newPrice;
        };
        await _press(app, _create);
        expect(server.createCalls.single.status, 403);
        for (final text in [app.allText, app.allSemantics]) {
          for (final secret in ['768', 'đồng', '731000']) {
            expect(text, isNot(contains(secret)));
          }
        }
        await _press(app, _close);
        _expectText('chưa được tạo đơn');
        _expectNoGuest(app);
        if (permission == permMoney) _expectNoMoney(app);
        expect(server.createWrites, isEmpty);
        handle.dispose();
      });
    }

    qaTest('mất money.view ngay lúc tạo được đơn: chi tiết không có tiền', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforeCreate = () =>
          server.users.first.permissions.remove(permMoney);
      await _press(app, _create);
      _expectCreated();
      _expectOneOrder(server);
      await _back(app);
      await _reopen(app);
      _expectNoMoney(app);
      handle.dispose();
    });

    qaTest('mất quyền chốt giá khi đang gửi giá chốt tay: về giá hệ thống, '
        'phải xem lại', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await _type(app, 'Tiền phòng', '650000');
      await _type(app, 'Lý do chốt giá', 'Khách quen mẫu');
      await _press(app, _review);
      server.beforeCreate = () =>
          server.users.first.permissions.remove(permOverride);
      await _press(app, _create);
      expect(server.createCalls.single.status, 403);
      await _press(app, _close);
      expect(_field('Tiền phòng'), findsNothing);
      expect(app.allText, isNot(contains('650.000')));
      await _press(app, _review);
      expect(_inDialog(find.text('Tiền phòng 731.000 đ')), findsOneWidget);
      await _press(app, _create);
      _expectCreated();
      expect(server.booking(_code).roomCharge, _price);
    });

    qaTest('mất rồi có lại quyền chốt giá: không hiện lại giá, lý do gõ tay', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await _type(app, 'Tiền phòng', '650000');
      await _type(app, 'Lý do chốt giá', 'Khách quen mẫu');
      server.users.first.permissions.remove(permOverride);
      await _reopen(app);
      expect(_field('Tiền phòng'), findsNothing);
      await _grant(app, permOverride);
      expect(_field('Tiền phòng'), findsOneWidget);
      expect(find.text('731.000'), findsOneWidget);
      expect(app.allText, isNot(contains('650.000')));
      expect(app.allText, isNot(contains('Khách quen mẫu')));
      expect(find.text(_guest), findsOneWidget);
    });
  });

  group('Khổ màn, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    for (final size in const [Size(360, 640), Size(640, 360)]) {
      qaTest('${size.width.round()}x${size.height.round()}, chữ 200%, bàn '
          'phím mở: điền, xem lại, gửi lại được, đủ chữ', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _search(tester, server);
        _screen(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await app.settle();
        await tester.scrollUntilVisible(
          _book(),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await app.settle();
        expectNoClippedText(tester);
        await _press(app, 'Đặt phòng 301');
        expect(_bar('Đặt phòng 301'), findsOneWidget);
        await _press(app, _review);
        _expectText('Hãy nhập tên khách');
        expectNoClippedText(tester);
        tester.view.viewInsets = FakeViewPadding(
          bottom: size.width > size.height ? 180 : 280,
        );
        await app.settle();
        for (final (label, text) in [
          ('Tiền phòng', '650000'),
          ('Lý do chốt giá', 'Khách quen mẫu'),
          ('Tên khách', _guest),
          ('Số điện thoại', _phone),
          ('Ghi chú', _note),
        ]) {
          await tester.ensureVisible(_field(label));
          await tester.showKeyboard(_field(label));
          await app.settle();
          await tester.enterText(_field(label), text);
          await app.settle();
          expect(_field(label).hitTestable(), findsOneWidget, reason: label);
          expectNoClippedText(tester);
        }
        await tester.ensureVisible(_button(_review));
        await app.settle();
        expect(_button(_review).hitTestable(), findsOneWidget);
        tester.view.resetViewInsets();
        await app.settle();
        await _pickSource(app);
        expectNoClippedText(tester);
        // Đặt một ô đúng mép trên: ô bị cuộn khuất một nửa thì đo sai
        await tester.ensureVisible(_field('Lý do chốt giá'));
        await app.settle();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await _press(app, _review);
        expect(_dialog, findsOneWidget);
        expectNoClippedText(tester);
        for (final text in [_guest, _phone, '650.000 đ', 'Khách quen mẫu']) {
          expect(app.allSemantics, contains(text));
        }
        server.loseReplyWhen = _isCreate;
        await _press(app, _create);
        final error = tester.getRect(find.textContaining(_uncertain));
        expect(error.top, greaterThanOrEqualTo(0));
        expect(error.bottom, lessThanOrEqualTo(size.height));
        await _press(app, _resend);
        _expectCreated();
        expect(app.allSemantics, contains('Đã tạo đơn $_code'));
        expectNoClippedText(tester);
        _expectOneOrder(server);
        handle.dispose();
      });
    }

    qaTest('ô nhập nào cũng có tên cho trình đọc màn hình', (tester) async {
      final handle = tester.ensureSemantics();
      await _openForm(tester, _server());
      final labels = _tappables(tester);
      for (final label in [
        ...['Tiền phòng', 'Tên khách', 'Số điện thoại', 'Ghi chú', _review],
      ]) {
        expect(labels, contains(contains(label)));
      }
      handle.dispose();
    });

    qaTest('ô Nguồn khách có tên cho trình đọc màn hình, trước và sau khi '
        'chọn', (tester) async {
      final handle = tester.ensureSemantics();
      final app = await _openForm(tester, _server());
      expect(_tappables(tester), contains(contains('Nguồn khách')));
      await _pickSource(app);
      expect(
        _tappables(tester),
        contains(allOf(contains('Nguồn khách'), contains('Nguồn A'))),
      );
      handle.dispose();
    });

    qaTest('chữ 100%: vùng chạm ở form đủ 48 dp, có tên', (tester) async {
      final handle = tester.ensureSemantics();
      await _openForm(tester, _server());
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}
