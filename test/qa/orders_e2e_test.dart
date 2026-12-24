// QA F006: Đặt phòng, chi tiết đơn, Đơn quá giờ. Chạy cả app thật với máy chủ
// giả chia trang, xếp thứ tự, lọc và phân quyền như OrderReader. Mã đơn, tên
// khách, số điện thoại, số tiền đều là giả.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/orders/ui/orders_controller.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _create = 'booking.create';
const _base = {permShort, permFull, permBooking, _create, permClean, permDirty};

/// Lễ tân đủ quyền xem.
const _full = {..._base, permMoney, permContact, permPay};
const _noContact = {..._base, permMoney, permPay};

/// Thiếu tiền nhưng còn payment.create và guest.contact_view.
const _noMoney = {..._base, permContact, permPay};
const _noPay = {..._base, permMoney, permContact};
const _bare = {..._base};

final _ordersBar = find.widgetWithText(AppBar, 'Đặt phòng');
final _overdueBar = find.widgetWithText(AppBar, 'Đơn quá giờ');
final _moreBar = find.widgetWithText(AppBar, 'Thêm');
final _detailBar = find.widgetWithText(AppBar, 'Đơn 201');
final _more = find.text('Xem thêm đơn');
final _bill = find.text('Xem ảnh bill 1');
final _billTitle = find.text('Ảnh bill 1, khoản 11');
final _box = find.byType(TextField);
const _changed = 'Danh sách vừa thay đổi nên đã được tải lại từ đầu';
const _phone = '0900 000 201';

/// Ảnh PNG 1x1.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhg'
  'GAWjR9awAAAABJRU5ErkJggg==',
);

DateTime _at(String stamp) => DateTime.parse('2026-12-$stamp:00+07:00');

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// Máy chủ đang ở 10:00 ngày 23/12/2026.
QaServer _server({
  Set<String> permissions = _full,
  List<QaUser> others = const [],
}) => QaServer(users: [_user(1, permissions), ...others])
  ..wallClock = (() => _at('23T10:00'))
  ..rooms = [
    QaRoom(1, '301', 'CLEAN'),
    QaRoom(2, '302', 'CLEAN'),
    QaRoom(3, '501', 'CLEAN', facilityId: 2),
  ]
  ..bills['bill-mau-1'] = QaBill(_png)
  ..bookings = [
    // Đã trả từ hôm qua: xuống cuối
    QaBooking(
      205,
      1,
      checkIn: _at('21T14:00'),
      checkOut: _at('22T12:00'),
      status: 'COMPLETED',
      guestName: 'Đỗ Mẫu Năm',
    ),
    // Quá giờ trả, còn tiền
    QaBooking(
      201,
      1,
      checkIn: _at('22T14:00'),
      checkOut: _at('23T09:00'),
      status: 'IN_STAY',
      guestName: 'Nguyễn Mẫu Một',
      balance: 654321,
      phone: _phone,
      note: 'Ghi chú mẫu',
      groupKey: 'nhom-1',
      roomCharge: 1200000,
      systemPrice: 1300000,
      priceOverrideReason: 'Lý do giá mẫu',
      actualIn: _at('22T14:10'),
      payments: const [
        QaPayment(11, 645679, billIds: ['bill-mau-1'], bankRef: 'GD-MAU'),
        QaPayment(12, 50000, transfer: false),
        QaPayment(
          13,
          -50000,
          kind: 'REVERSAL',
          reversesId: 12,
          reason: 'Thu nhầm mẫu',
        ),
      ],
      lines: const [
        QaLine(1, 'Nước mẫu', 2, 50000),
        QaLine(
          2,
          'Món mẫu',
          1,
          77000,
          deleted: true,
          deleteReason: 'Khách trả lại',
        ),
      ],
    ),
    // Quá giờ trả, đủ tiền
    QaBooking(
      202,
      2,
      checkIn: _at('22T14:00'),
      checkOut: _at('23T08:00'),
      status: 'IN_STAY',
      guestName: 'Trần Mẫu Hai',
      groupKey: 'nhom-1',
    ),
    // Quá giờ nhận, thu thừa
    QaBooking(
      203,
      3,
      checkIn: _at('23T09:30'),
      checkOut: _at('24T12:00'),
      guestName: 'Lê Mẫu Ba',
      balance: -100000,
      phone: '0900 000 203',
    ),
    QaBooking(
      204,
      1,
      checkIn: _at('25T14:00'),
      checkOut: _at('26T12:00'),
      guestName: 'Phạm Mẫu Bốn',
      balance: 1000000,
      unassigned: true,
    ),
    QaBooking(
      206,
      2,
      checkIn: _at('27T14:00'),
      checkOut: _at('28T12:00'),
      status: 'CANCELLED',
      guestName: 'Võ Mẫu Sáu',
      cancelReason: 'Khách đổi ý mẫu',
    ),
  ];

/// Thứ tự "upcoming" chép tay: 201, 202 nhận trước hôm nay, bằng nhau thì theo
/// mã; rồi 203, 204, 206; 205 đã trả hôm qua nên cuối.
const _upcoming = [201, 202, 203, 204, 206, 205];

QaBooking _extra(int code, [int minute = 0]) => QaBooking(
  code,
  2,
  checkIn: _at('24T14:00').add(Duration(hours: code, minutes: minute)),
  checkOut: _at('25T12:00').add(Duration(hours: code, minutes: minute)),
  guestName: 'Khách Số $code',
);

/// [count] đơn, mã từ 1001, theo đúng thứ tự mã.
QaServer _many(int count, {Set<String> permissions = _full}) =>
    _server(permissions: permissions)
      ..bookings = [for (var i = 1; i <= count; i++) _extra(1000 + i)];

Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

Future<void> _go(QaApp app, String label) async {
  if (_tab(label).evaluate().isNotEmpty) {
    await app.tap(_tab(label));
  } else {
    await app.tap(_tab('Thêm'));
    await app.tap(find.widgetWithText(ListTile, label));
  }
  expect(find.widgetWithText(AppBar, label), findsOneWidget);
}

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Mở app rồi vào màn [label]. Màn đủ cao để mọi thẻ đều được dựng.
Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, {
  String label = 'Đặt phòng',
  double height = 3000,
}) async {
  _screen(tester, Size(800, height));
  final app = await QaApp.signedIn(tester, server);
  await _go(app, label);
  return app;
}

Finder _card(int code) =>
    find.ancestor(of: find.text('Đơn $code'), matching: find.byType(InkWell));

Future<void> _openDetail(QaApp app, [int code = 201]) async {
  await app.tap(_card(code));
  expect(find.widgetWithText(AppBar, 'Đơn $code'), findsOneWidget);
}

/// Mã các thẻ đang hiện, từ trên xuống.
List<int> _codes(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(
      of: find.byType(Card),
      matching: find.textContaining(RegExp(r'^Đơn \d+$')),
    ),
  ))
    int.parse(t.data!.substring(4)),
];

Future<void> _search(QaApp app, String text) async {
  await app.tester.enterText(_box, text);
  await app.tap(find.byTooltip('Tìm'));
}

void _reopen(QaApp app) => app
  ..background()
  ..foreground();

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

/// Giữ câu trả lời kế tiếp của [path], các lần sau vẫn về ngay.
Completer<void> _holdNext(QaServer server, String path) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || c.path != path) return null;
    held = true;
    return gate;
  };
  return gate;
}

/// Trên màn và với trình đọc màn hình đều không có [secrets].
void _expectHidden(QaApp app, List<Pattern> secrets) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final secret in secrets) {
      expect(text, isNot(contains(secret)));
    }
  }
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}'),
  RegExp(r'\d\s*(đ|đồng)(?!\p{L})', unicode: true),
  RegExp('còn tiền|thu đủ|tất toán|Còn lại|hoàn khách|Lý do giá|Chốt giá'),
  RegExp('Thanh toán|Dịch vụ|Nước mẫu|GD-MAU|bill'),
];
final List<Pattern> _guestSigns = [
  RegExp('Mẫu (Một|Hai|Ba|Bốn|Năm|Sáu)'),
  RegExp('0900'),
  RegExp(r'Đơn 20\d'),
  'Ghi chú mẫu',
  '654.321',
];

/// Ngoài đăng nhập, app chỉ được đọc.
void _expectReadOnly(QaServer server) {
  final business = server.calls.where(
    (c) => !c.path.startsWith('/api/auth/app/'),
  );
  expect(business.map((c) => c.method).toSet(), {'GET'});
  expect(business.map((c) => c.key), everyElement(isNull));
  expect(business.map((c) => c.raw), everyElement(isEmpty));
}

/// Cho bộ giải mã ảnh thật chạy.
Future<void> _decode(QaApp app) async {
  await app.tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await app.settle();
}

void _expectNoCachedImage() {
  final cache = PaintingBinding.instance.imageCache;
  expect(cache.currentSize, 0);
  expect(cache.liveImageCount, 0);
  expect(cache.pendingImageCount, 0);
}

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
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    setUp(() => server = _server());

    (int, Map<String, Object?>) ask(
      String path, [
      Map<String, String> query = const {},
    ]) {
      final (status, json) = server.act(
        server.users.first,
        'GET',
        path,
        query: path == '/api/orders' ? {'sort': 'upcoming', ...query} : query,
      );
      return (status, json! as Map<String, Object?>);
    }

    List<Object?> codes(Object? items) => [
      for (final o in items! as List) (o as Map)['code'],
    ];
    List<Object?> list([Map<String, String> query = const {}]) =>
        codes(ask('/api/orders', query).$2['items']);
    void permit(Set<String> p) => server.users.first.permissions = {...p};

    test('thứ tự upcoming, chia trang theo vị trí, trang ngoài phạm vi', () {
      expect(list(), _upcoming);
      expect(list({'page': '1', 'size': '4'}), [206, 205]);
      expect(list({'page': '9', 'size': '4'}), isEmpty);
      final (_, page) = ask('/api/orders', {'page': '1', 'size': '4'});
      expect((page['page'], page['size'], page['total']), (1, 4, 6));
      for (final bad in [
        {'size': '101'},
        {'size': '0'},
        {'page': '-1'},
        {'status': 'LA'},
        {'q': 'x' * 101},
      ]) {
        expect(ask('/api/orders', bad).$1, 400, reason: '$bad');
      }
    });

    test('từ khoá: tên bỏ dấu, đúng mã, đầu số điện thoại khi có quyền', () {
      expect(list({'q': 'NGUYEN mau'}), [201]);
      expect(list({'q': '204'}), [204]);
      expect(list({'q': '20'}), isEmpty);
      expect(list({'q': '+84 900000203'}), [203]);
      permit(_noContact);
      expect(list({'q': '0900000203'}), isEmpty);
    });

    test('lọc ngày nửa mở, còn tiền gồm số âm và không xét quyền tiền', () {
      expect(
        list({
          'checkInFrom': '2026-12-22T17:00:00.000Z',
          'checkInTo': '2026-12-23T17:00:00.000Z',
        }),
        [203],
      );
      permit(_noMoney);
      expect(list({'balance': 'OUTSTANDING'}), [201, 203, 204]);
    });

    test('thiếu quyền: trường vẫn có, bằng null hay rỗng; totals thì vắng', () {
      permit(_bare);
      final (_, page) = ask('/api/orders');
      expect(page, isNot(contains('totals')));
      final first = (page['items']! as List).first as Map;
      expect(first, containsPair('money', null));
      final (_, d) = ask('/api/orders/201');
      for (final key in ['money', 'customerPhone', 'systemPrice']) {
        expect(d, containsPair(key, null));
      }
      expect(d['payments'], isEmpty);
      expect(d['serviceLines'], isEmpty);
      expect(d['priceOverridden'], isTrue);
      final (_, late) = ask('/api/orders/overdue');
      expect(codes(late['withBalance']), [201]);
      expect(codes(late['paidAwaitingCheckout']), [202]);
      expect(codes(late['notCheckedIn']), [203]);
    });

    test('ảnh bill: thiếu payment.create 403, chưa gắn mà người khác tải '
        '404', () {
      const path = '/api/bill-files/bill-mau-1';
      server.bills['bill-la'] = QaBill(_png, attached: false, uploadedBy: 9);
      expect(ask('/api/bill-files/bill-la').$1, 404);
      permit(_noPay);
      expect(ask(path).$1, 403);
      permit({permPay});
      expect(ask(path).$1, 404);
      expect(ask('/api/orders').$1, 403);
      expect(ask('/api/orders/201').$1, 403);
      expect(ask('/api/orders/overdue').$1, 403);
      permit(_full);
      expect(ask('/api/orders/999').$1, 404);
    });
  });

  group('Danh sách:', () {
    qaTest('đúng thứ tự, đúng số của máy chủ, đúng tham số, chỉ GET', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(_codes(tester), _upcoming);
      expect(server.orderLists.single.query, {
        'sort': 'upcoming',
        'page': '0',
        'size': '20',
      });
      for (final text in [
        'Còn lại: 654.321 đ',
        'Phải hoàn khách: 100.000 đ',
        'Phòng chưa xếp (trước ở 301) · Cơ sở Mẫu Một',
        'Phòng 301 · Cơ sở Mẫu Một · lần đặt 2 phòng',
        'Nhận 14:00 22/12/2026',
        'Trả 09:00 23/12/2026',
      ]) {
        expect(find.text(text), findsWidgets, reason: text);
      }
      expect(app.allText, contains('6 đơn, cập nhật lúc'));
      // Số điện thoại chỉ có ở chi tiết
      _expectHiddenText(app, '0900');
      _expectReadOnly(server);
    });

    qaTest('lọc trạng thái, cơ sở, chưa tất toán cộng dồn; bỏ hết được', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(find.widgetWithText(FilterChip, 'Chưa tất toán'));
      expect(_codes(tester), [201, 203, 204]);
      await app.tap(find.widgetWithText(ChoiceChip, 'Mới'));
      expect(_codes(tester), [203, 204]);
      await app.tap(find.text('Tất cả cơ sở'));
      await app.tap(find.widgetWithText(ListTile, 'Cơ sở Mẫu Hai'));
      expect(_codes(tester), [203]);
      expect(server.orderLists.last.query, {
        'facilityId': '2',
        'status': 'NEW',
        'balance': 'OUTSTANDING',
        'sort': 'upcoming',
        'page': '0',
        'size': '20',
      });
      await app.tap(find.widgetWithText(ChoiceChip, 'Đã huỷ'));
      expect(find.text('Không có đơn nào'), findsOneWidget);
      await app.tap(find.text('Bỏ hết bộ lọc'));
      expect(_codes(tester), _upcoming);
    });

    qaTest('lọc ngày nhận: từ 0 giờ tới 0 giờ hôm sau giờ Việt Nam', (
      tester,
    ) async {
      // Hộp chọn ngày mở ở tháng của đồng hồ máy
      final month = todayInVietnam().substring(0, 8);
      final server = _server()..bookings = [];
      QaBooking order(int code, String day, String time) {
        final from = DateTime.parse('$month${day}T$time:00+07:00');
        return QaBooking(
          code,
          1,
          checkIn: from,
          checkOut: from.add(const Duration(hours: 3)),
        );
      }

      server.bookings.addAll([
        order(301, '14', '23:59'),
        order(302, '15', '00:00'),
        order(303, '15', '23:59'),
        order(304, '16', '00:00'),
      ]);
      final app = await _open(tester, server);
      await app.tap(find.widgetWithText(InputChip, 'Ngày nhận'));
      await app.tap(find.text('15'));
      await app.tap(find.text('OK'));
      expect(_codes(tester).toSet(), {302, 303});
      await app.tap(find.byTooltip('Bỏ lọc ngày nhận'));
      expect(_codes(tester), hasLength(4));
    });

    qaTest('mất mạng, treo, 401 giữa chừng: giữ hay báo đúng, không lộ từ khoá '
        'trong câu lỗi', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.offline = true;
      _reopen(app);
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(_codes(tester), _upcoming);
      await _search(app, 'Nguyễn Mẫu');
      expect(find.text(networkText), findsOneWidget);
      expect(_codes(tester), isEmpty);
      expect(
        tester
            .widgetList<Text>(find.byType(Text))
            .where((t) => t.data?.contains('Nguyễn') ?? false),
        isEmpty,
      );
      server
        ..offline = false
        ..expireAccessTokens();
      await app.tap(find.text('Thử lại'));
      expect(_codes(tester), [201]);
      expect(server.orderLists.last.query['q'], 'Nguyễn Mẫu');
      app.expectNoReuse();
    });

    qaTest('câu của bộ lọc cũ về muộn không đè', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, '/api/orders');
      _reopen(app);
      await tester.pump(const Duration(milliseconds: 100));
      await app.tap(find.widgetWithText(ChoiceChip, 'Đã huỷ'));
      expect(_codes(tester), [206]);
      gate.complete();
      await app.settle();
      expect(_codes(tester), [206]);
    });
  });

  group('Quyền, kể cả khi máy chủ trả thừa:', () {
    for (final (name, permissions) in [
      ('thiếu money.view', _noMoney),
      ('thiếu cả ba quyền', _bare),
    ]) {
      qaTest('$name: không có tiền, thanh toán, bill ở cả ba màn', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server(permissions: permissions)
          ..leakMoney = true
          ..leakBill = true;
        final app = await _open(tester, server);
        expect(_codes(tester), _upcoming);
        _expectHidden(app, _moneySigns);
        await _openDetail(app);
        expect(find.text('Ghi chú mẫu'), findsOneWidget);
        _expectHidden(app, _moneySigns);
        await _back(app);
        await _go(app, 'Đơn quá giờ');
        _expectHidden(app, _moneySigns);
        expect(server.billCalls, isEmpty);
        expect(
          server.orderLists.map((c) => c.query.keys),
          everyElement(isNot(contains('balance'))),
        );
        handle.dispose();
      });
    }

    qaTest('thiếu guest.contact_view: không có số điện thoại, không mời tìm '
        'bằng số', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noContact)..leakContact = true;
      final app = await _open(tester, server);
      _expectHidden(app, ['điện thoại', '0900']);
      await _openDetail(app);
      _expectHidden(app, ['Điện thoại', '0900']);
      expect(app.allText, contains('654.321 đ'));
      handle.dispose();
    });

    qaTest('thiếu payment.create: thấy khoản thu, không có nút xem bill', (
      tester,
    ) async {
      final server = _server(permissions: _noPay)..leakBill = true;
      final app = await _open(tester, server);
      await _openDetail(app);
      expect(find.text('Thu · khoản 11'), findsOneWidget);
      expect(find.textContaining('Xem ảnh bill'), findsNothing);
      expect(server.billCalls, isEmpty);
    });

    qaTest('Đơn quá giờ thiếu quyền tiền: một nhóm theo giờ trả, đổi Còn lại '
        'cũng không đổi gì trên màn', (tester) async {
      final server = _server(permissions: _noMoney)..leakMoney = true;
      final app = await _open(tester, server, label: 'Đơn quá giờ');
      expect(_codes(tester), [202, 201, 203]);
      expect(find.text('Quá giờ trả, chưa trả phòng (2)'), findsOneWidget);
      String shown() =>
          app.allText.replaceAll(RegExp(r'Cập nhật lúc \d\d:\d\d'), '');
      final before = shown();
      server.booking(202).balance = 999;
      _reopen(app);
      await app.settle();
      expect(server.overdues, hasLength(2));
      expect(shown(), before);
    });

    qaTest('bị rút quyền rồi vào lại: bỏ cả lọc nợ đã nhớ', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(find.widgetWithText(FilterChip, 'Chưa tất toán'));
      server
        ..revokeAllSessions()
        ..leakMoney = true
        ..users.first.permissions = {..._noMoney};
      _reopen(app);
      await app.settle();
      await app.logIn(server.users.first);
      await _go(app, 'Đặt phòng');
      expect(server.orderLists.last.query, isNot(contains('balance')));
      expect(_codes(tester), _upcoming);
      _expectHidden(app, _moneySigns);
      handle.dispose();
    });

    qaTest('mất booking.view khi đang ở chi tiết: xoá cả chi tiết lẫn danh '
        'sách', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      server.users.first.permissions.remove(permBooking);
      _reopen(app);
      await app.settle();
      // Đọc lại quyền thấy mất thì rời hẳn về màn còn được xem
      expect(roomsBar, findsOneWidget);
      expect(_detailBar, findsNothing);
      expect(app.allText, isNot(contains('Nguyễn')));
      expect(app.allText, isNot(contains('0900')));
    });

    for (final (name, permissions) in [
      ('Quản lý nhóm dọn', {permShort, permClean, permBooking, permAllTasks}),
      ('Dọn phòng', {permShort, permClean, permDirty}),
    ]) {
      qaTest('$name: không có màn, liên kết thẳng cũng không gọi máy chủ', (
        tester,
      ) async {
        final server = _server(permissions: permissions);
        await QaApp.signedIn(tester, server, landing: roomsBar);
        for (final path in ['/dat-phong', '/don-qua-gio']) {
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            SystemChannels.navigation.name,
            SystemChannels.navigation.codec.encodeMethodCall(
              MethodCall('pushRouteInformation', {'location': path}),
            ),
            (_) {},
          );
          await tester.pump(const Duration(seconds: 1));
          expect(roomsBar, findsOneWidget);
        }
        expect(server.orderLists, isEmpty);
        expect(server.overdues, isEmpty);
      });
    }
  });

  group('Phân trang:', () {
    qaTest('không đổi gì: xem tới hết, đủ, đúng thứ tự', (tester) async {
      final server = _many(47);
      final app = await _open(tester, server, height: 15000);
      expect(find.text('Đang hiện 20 trên 47 đơn'), findsOneWidget);
      await app.tap(_more);
      await app.tap(_more);
      expect(_codes(tester), [for (var i = 1; i <= 47; i++) 1000 + i]);
      expect(_more, findsNothing);
      expect(find.text(_changed), findsNothing);
    });

    for (final (name, change) in <(String, void Function(QaServer))>[
      ('thêm một đơn ở đầu', (s) => s.bookings.add(_extra(999))),
      ('bớt một đơn đã hiện', (s) => s.bookings.removeAt(4)),
      (
        'một đơn đã hiện dời xuống cuối',
        (s) =>
            s.bookings[4].checkIn = _at('30T14:00')
                .add(const Duration(days: 90)),
      ),
      (
        'một đơn chưa hiện dời lên đầu',
        (s) => s.bookings[35].checkIn = _at('23T14:00'),
      ),
    ]) {
      qaTest('$name: tải lại từ đầu và báo', (tester) async {
        final server = _many(47);
        final app = await _open(tester, server, height: 15000);
        change(server);
        await app.tap(_more);
        expect(find.text(_changed), findsOneWidget);
        final (_, json) = server.act(
          server.users.first,
          'GET',
          '/api/orders',
          query: {'sort': 'upcoming', 'size': '100'},
        );
        final now = [
          for (final o in (json! as Map)['items'] as List)
            (o as Map)['code'] as int,
        ];
        expect(_codes(tester), now.take(_codes(tester).length));
        await app.tap(_more);
        expect(find.text(_changed), findsNothing);
        await app.tap(_more);
        expect(_codes(tester), now);
      });
    }

    // F006.md đã ghi là còn hở. Giữ ca này để biết khi hành vi đổi.
    qaTest('chỗ hở đã biết: một đơn ra, một đơn khác vào cùng lúc, ngoài đoạn '
        'chồng: chưa báo, tải lại thì đúng', (tester) async {
      final server = _many(60);
      final app = await _open(tester, server, height: 15000);
      await app.tap(_more);
      expect(_codes(tester), hasLength(40));
      server.bookings
        ..removeAt(4)
        ..add(_extra(999));
      await app.tap(_more);
      expect(find.text(_changed), findsNothing);
      expect(_codes(tester), hasLength(60));
      expect(_codes(tester), isNot(contains(999)));
      expect(_codes(tester), contains(1005));
      _reopen(app);
      await app.settle();
      expect(_codes(tester), contains(999));
      expect(_codes(tester), isNot(contains(1005)));
    });

    // Chạy bộ điều khiển thật, tầng gọi mạng thật với máy chủ giả.
    for (final ops in [1, 3]) {
      qaTest('ngẫu nhiên, mỗi lần tải đổi tối đa $ops chỗ: không trùng, '
          '${ops == 1 ? 'không sót mà không báo' : 'phần vừa nối luôn đúng'}', (
        tester,
      ) async {
        final server = _many(0);
        _screen(tester, const Size(800, 3000));
        final app = await QaApp.signedIn(tester, server);
        final random = Random(20261224);
        var next = 1000;
        var appended = 0, reloaded = 0, silent = 0;
        List<int> truth() => [
          for (final o
              in (server
                          .act(
                            server.users.first,
                            'GET',
                            '/api/orders',
                            query: {'sort': 'upcoming', 'size': '100'},
                          )
                          .$2!
                      as Map)['items']
                  as List)
            (o as Map)['code'] as int,
        ];
        void mutate() {
          final list = server.bookings;
          switch (random.nextInt(3)) {
            case 0:
              list.add(_extra(++next)..checkIn = _randomTime(random));
            case 1 when list.isNotEmpty:
              list.removeAt(random.nextInt(list.length));
            default:
              if (list.isEmpty) return;
              list[random.nextInt(list.length)].checkIn = _randomTime(random);
          }
        }

        for (var round = 0; round < 150; round++) {
          server.bookings = [
            for (var i = 0; i < 25 + random.nextInt(70); i++)
              _extra(++next)..checkIn = _randomTime(random),
          ];
          final c = OrdersController(
            repository: app.dependencies.orders,
            fetchFacilities: app.dependencies.checkoutSchedules.facilities,
            user: app.dependencies.session.user!,
            memory: OrderFilterMemory(),
          )..loadNow();
          Future<void> settle() async {
            for (var i = 0; i < 6; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
          }

          await settle();
          expect(c.items!.map((o) => o.code), truth().take(20));
          for (var step = 0; step < 4 && c.hasMore; step++) {
            final had = c.items!.length;
            for (var i = random.nextInt(ops + 1); i > 0; i--) {
              mutate();
            }
            unawaited(c.loadMore());
            await settle();
            final codes = [for (final o in c.items!) o.code];
            final now = truth();
            expect(codes.toSet(), hasLength(codes.length), reason: 'trùng');
            if (c.changedWhilePaging) {
              reloaded++;
              expect(codes, now.take(codes.length));
              continue;
            }
            appended++;
            // Phần vừa nối đúng là đoạn kế tiếp của máy chủ
            expect(codes.skip(had), now.skip(had).take(codes.length - had));
            final missing = now
                .take(codes.length)
                .toSet()
                .difference(codes.toSet());
            if (missing.isNotEmpty) silent++;
          }
          c.dispose();
        }
        expect(appended, greaterThan(50));
        expect(reloaded, greaterThan(50));
        // ignore: avoid_print
        print(
          'đổi tối đa $ops: nối $appended, báo $reloaded, sót lặng $silent',
        );
        if (ops == 1) expect(silent, 0);
      });
    }

    qaTest('bấm đúp Xem thêm gọi một lần; lỗi thì giữ dòng cũ, bấm lại được', (
      tester,
    ) async {
      final server = _many(30);
      final app = await _open(tester, server, height: 15000);
      server.loseReplyOnce.add('/api/orders');
      final at = tester.getCenter(_more);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(server.orderLists, hasLength(2));
      expect(find.text(networkText), findsOneWidget);
      expect(_codes(tester), hasLength(20));
      await app.tap(_more);
      expect(_codes(tester), hasLength(30));
      expect(find.text(networkText), findsNothing);
    });

    qaTest('chuyển nền rồi trở lại: còn đủ số dòng đang xem, dữ liệu mới', (
      tester,
    ) async {
      final server = _many(50);
      final app = await _open(tester, server, height: 15000);
      await app.tap(_more);
      expect(_codes(tester), hasLength(40));
      app.background();
      server.bookings.removeAt(0);
      await tester.pump(const Duration(minutes: 5));
      expect(server.orderLists, hasLength(2));
      app.foreground();
      await app.settle();
      expect(_codes(tester), [for (var i = 2; i <= 41; i++) 1000 + i]);
      expect(server.orderLists.last.query['size'], '40');
    });
  });

  group('Từ khoá:', () {
    qaTest('chỉ gửi khi bấm tìm; bàn phím không được nhớ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await tester.enterText(_box, '  0900 000 203 ');
      await app.settle();
      expect(server.orderLists, hasLength(1));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(server.orderLists.last.query['q'], '0900 000 203');
      expect(_codes(tester), [203]);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.enableSuggestions, isTrue);
      expect(field.autocorrect, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      await tester.enterText(_box, '');
      await app.settle();
      expect(server.orderLists.last.query, isNot(contains('q')));
      expect(_codes(tester), _upcoming);
    });

    final leaves = <String, Future<void> Function(QaApp, QaServer)>{
      'rời màn': (app, _) => app.tap(_tab('Lịch out')),
      'đăng xuất': (app, server) async {
        await app.tapLogout();
        await app.settle();
        await app.logIn(server.users.first);
      },
      'đổi người': (app, server) async {
        await app.tapLogout();
        await app.settle();
        await app.logIn(server.users.last);
      },
      'hết phiên': (app, server) async {
        server.revokeAllSessions();
        _reopen(app);
        await app.settle();
        expect(find.text(expiredText), findsOneWidget);
        await app.logIn(server.users.first);
      },
    };
    for (final MapEntry(key: name, value: leave) in leaves.entries) {
      qaTest('$name rồi vào lại: không còn từ khoá ở đâu cả', (tester) async {
        final server = _server(others: [_user(2, _full)]);
        final app = await _open(tester, server);
        await app.tap(find.widgetWithText(ChoiceChip, 'Mới'));
        await _search(app, 'le mau ba');
        expect(_codes(tester), [203]);
        await leave(app, server);
        expect(app.allText, isNot(contains('le mau')));
        await _go(app, 'Đặt phòng');
        expect(server.orderLists.last.query, isNot(contains('q')));
        expect(tester.widget<TextField>(_box).controller!.text, isEmpty);
        // Bộ lọc khác chỉ còn khi chưa tự đăng xuất
        final kept = name == 'rời màn' || name == 'hết phiên';
        expect(server.orderLists.last.query['status'], kept ? 'NEW' : isNull);
        expect(app.store.written.join(), isNot(contains('mau ba')));
      });
    }
  });

  group('Chi tiết:', () {
    qaTest('đủ mục, đúng số của máy chủ, chỉ GET, không có nút ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      for (final text in [
        ...['1.200.000 đ', '100.000 đ', '1.300.000 đ', '645.679 đ'],
        ...['654.321 đ', _phone, 'Lý do giá mẫu', 'Ghi chú mẫu'],
        ...['302 (đơn 202)', '14:10 22/12/2026', '14:00 25/12/2026 (đơn 204)'],
        ...['Mã giao dịch: GD-MAU', 'Đã đảo, không còn tính'],
        ...['Đảo khoản 12', 'Lý do: Thu nhầm mẫu', 'Nước mẫu × 2'],
        'Đã xoá, không tính tiền',
      ].where((t) => !t.contains('đơn 204'))) {
        expect(find.text(text), findsWidgets, reason: text);
      }
      // Đơn 204 chưa xếp phòng nên không phải khách sau
      expect(find.text('Khách sau'), findsNothing);
      expect(server.billCalls, isEmpty);
      final buttons = [
        for (final b in tester.widgetList<ButtonStyleButton>(
          find.bySubtype<ButtonStyleButton>(),
        ))
          if (b.child case final Text t) t.data,
      ];
      expect(buttons.whereType<String>(), isEmpty);
      expect(
        app.allText,
        isNot(
          contains(
            RegExp('Nhận phòng|Trả phòng|Huỷ đơn|Sửa|Thu tiền|Gia hạn|Thêm '),
          ),
        ),
      );
      _expectReadOnly(server);
    });

    qaTest('đơn huỷ, đơn không còn: đúng câu', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app, 206);
      expect(find.text('Khách đổi ý mẫu'), findsOneWidget);
      await _back(app);
      server.bookings.removeWhere((b) => b.code == 204);
      await _openDetail(app, 204);
      expect(find.text('Không tìm thấy đơn 204.'), findsOneWidget);
    });

    qaTest('mất mạng, chuyển nền: giữ bản cũ kèm dải báo, có mạng thì mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      server.offline = true;
      _reopen(app);
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(find.text(_phone), findsOneWidget);
      server
        ..offline = false
        ..booking(201).status = 'COMPLETED';
      _reopen(app);
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsNothing);
      expect(find.text('Hoàn thành'), findsWidgets);
      await tester.pump(const Duration(minutes: 5));
      // Lần mất mạng dừng ở bước đọc lại quyền, chưa hỏi tới đơn
      expect(server.orderDetails, hasLength(2));
    });
  });

  group('Ảnh bill:', () {
    qaTest('chỉ tải khi bấm, chạm đúp mở một lần, đóng là gỡ khỏi bộ nhớ', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      final at = tester.getCenter(_bill);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      await _decode(app);
      expect(server.billCalls.single.path, '/api/bill-files/bill-mau-1');
      expect(find.byType(Image), findsOneWidget);
      await _back(app);
      expect(_billTitle, findsNothing);
      expect(_detailBar, findsOneWidget);
      _expectNoCachedImage();
      _expectReadOnly(server);
    });

    qaTest('403, 404, mất mạng, tệp hỏng: báo và thử lại được', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      server.offline = true;
      await app.tap(_bill);
      expect(find.text(networkText), findsOneWidget);
      server
        ..offline = false
        ..users.first.permissions.remove(permPay);
      await app.tap(find.text('Thử lại'));
      expect(find.textContaining('Bạn không có quyền'), findsOneWidget);
      server
        ..users.first.permissions.add(permPay)
        ..bills.clear();
      await app.tap(find.text('Thử lại'));
      expect(find.text('Không tìm thấy ảnh bill.'), findsOneWidget);
      server.bills['bill-mau-1'] = QaBill(Uint8List.fromList([1, 2, 3]));
      await app.tap(find.text('Thử lại'));
      await _decode(app);
      expect(find.text('Không mở được ảnh này'), findsOneWidget);
      server.bills['bill-mau-1'] = QaBill(_png);
      await app.tap(find.text('Thử lại'));
      await _decode(app);
      expect(find.text('Không mở được ảnh này'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });

    for (final loaded in [true, false]) {
      qaTest(
        'hết phiên khi ảnh ${loaded ? 'đang mở' : 'đang tải'}: mất ngay cả '
        'ảnh, chi tiết, danh sách',
        (tester) async {
          final handle = tester.ensureSemantics();
          final server = _server();
          final app = await _open(tester, server);
          await _openDetail(app);
          final gate = loaded
              ? null
              : _holdNext(server, '/api/bill-files/bill-mau-1');
          await app.tap(_bill);
          if (loaded) await _decode(app);
          expect(_billTitle, findsOneWidget);
          server.revokeAllSessions();
          _reopen(app);
          await app.settle();
          expect(find.text(expiredText), findsOneWidget);
          gate?.complete();
          await _decode(app);
          expect(_billTitle, findsNothing);
          expect(find.byType(InteractiveViewer), findsNothing);
          _expectNoCachedImage();
          _expectHidden(app, _guestSigns);
          handle.dispose();
        },
      );
    }
  });

  group('Back và chạm đúp:', () {
    qaTest('ảnh, chi tiết, danh sách, Thêm; giữ dòng, bộ lọc, từ khoá, vị trí '
        'cuộn', (tester) async {
      final server = _many(47);
      server.bookings[30] = QaBooking(
        1031,
        2,
        checkIn: server.bookings[30].checkIn,
        checkOut: server.bookings[30].checkOut,
        payments: const [
          QaPayment(11, 1000000, billIds: ['bill-mau-1']),
        ],
      );
      final app = await _open(tester, server, height: 700);
      final exits = _recordExits(tester);
      await app.tap(find.widgetWithText(ChoiceChip, 'Mới'));
      await tester.enterText(_box, 'khach');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      await tester.scrollUntilVisible(
        _more,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await app.tap(_more);
      await tester.scrollUntilVisible(
        find.text('Đơn 1031'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Đơn 1031'));
      await app.settle();
      final place = tester.getTopLeft(find.text('Đơn 1031'));
      final calls = server.orderLists.length;
      await _openDetail(app, 1031);
      await tester.scrollUntilVisible(
        _bill,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(_bill);
      await app.settle();
      await app.tap(_bill);
      expect(_billTitle, findsOneWidget);
      await _back(app);
      expect(_billTitle, findsNothing);
      expect(find.widgetWithText(AppBar, 'Đơn 1031'), findsOneWidget);
      await _back(app);
      expect(_ordersBar, findsOneWidget);
      expect(tester.getTopLeft(find.text('Đơn 1031')), place);
      expect(server.orderLists, hasLength(calls));
      _reopen(app);
      await app.settle();
      expect(server.orderLists.last.query, containsPair('q', 'khach'));
      expect(server.orderLists.last.query, containsPair('status', 'NEW'));
      expect(server.orderLists.last.query, containsPair('size', '40'));
      await _back(app);
      expect(_moreBar, findsOneWidget);
      expect(exits, isEmpty);
    });

    qaTest('tìm bằng nút kính lúp, cuộn xuống, xem đơn rồi Back: đúng chỗ cũ, '
        'bàn phím không bật lên', (tester) async {
      final server = _many(20);
      final app = await _open(tester, server, height: 700);
      await _search(app, 'khach');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await app.settle();
      double offset() => tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels;
      final before = offset();
      expect(before, greaterThan(500));
      await app.tap(
        find.textContaining(RegExp(r'^Đơn \d+$')).hitTestable().at(1),
      );
      expect(server.orderDetails, hasLength(1));
      await _back(app);
      expect(_ordersBar, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(offset(), before);
    });

    qaTest('chạm đúp thẻ chỉ mở một chi tiết', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final at = tester.getCenter(find.text('Đơn 201'));
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(server.orderDetails, hasLength(1));
      await app.tap(find.byType(BackButton));
      expect(_ordersBar, findsOneWidget);
    });

    qaTest('chạm đúp nút quay lại ở chi tiết chỉ lùi một màn', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      final at = tester.getCenter(find.byType(BackButton));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(at);
      await app.settle();
      expect(_ordersBar, findsOneWidget);
    });

    qaTest('chạm đúp nút đóng ảnh bill chỉ đóng ảnh', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openDetail(app);
      await app.tap(_bill);
      final at = tester.getCenter(find.byType(CloseButton));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(at);
      await app.settle();
      expect(_detailBar, findsOneWidget);
    });
  });

  group('Đăng xuất, hết phiên:', () {
    qaTest('đang đăng xuất từ chi tiết: Back và nút quay lại đều khoá, xong '
        'thì gỡ hết', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      final exits = _recordExits(tester);
      await _openDetail(app);
      final gate = _holdNext(server, '/api/auth/app/logout');
      final back = tester.getCenter(find.byType(BackButton));
      await app.tapLogout();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Đang đăng xuất…'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(back);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(_detailBar, findsOneWidget);
      expect(find.text('Đang đăng xuất…'), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(exits, isEmpty);
      _expectHidden(app, _guestSigns);
      expect(server.to('/api/auth/app/logout'), hasLength(1));
      handle.dispose();
    });

    for (final label in ['Đặt phòng', 'Đơn quá giờ']) {
      qaTest('$label: hết phiên khi đang ở chi tiết thì gỡ cả hai màn; người '
          'sau không thấy gì', (tester) async {
        final handle = tester.ensureSemantics();
        final second = _user(2, _bare);
        final server = _server(others: [second]);
        final app = await _open(tester, server, label: label);
        await _openDetail(app);
        final gate = _holdNext(server, '/api/orders/201');
        _reopen(app);
        await tester.pump(const Duration(milliseconds: 100));
        server.revokeAllSessions();
        _reopen(app);
        await app.settle();
        expect(find.text(expiredText), findsOneWidget);
        _expectHidden(app, _guestSigns);
        server
          ..leakMoney = true
          ..leakContact = true;
        await app.logIn(second);
        gate.complete();
        await app.settle();
        expect(find.widgetWithText(AppBar, 'Đơn 201'), findsNothing);
        await _go(app, 'Đặt phòng');
        await _openDetail(app);
        _expectHidden(app, [..._moneySigns, '0900']);
        app.expectNoReuse();
        handle.dispose();
      });
    }

    qaTest('hết phiên khi hộp chọn ngày đang mở: hộp cũng mất', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(find.widgetWithText(InputChip, 'Ngày nhận'));
      expect(find.byType(DatePickerDialog), findsOneWidget);
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expect(find.byType(DatePickerDialog), findsNothing);
    });
  });

  group('Đơn quá giờ:', () {
    qaTest('ba nhóm, đếm, thứ tự; lọc cơ sở; mở chi tiết rồi Back', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, label: 'Đơn quá giờ');
      for (final title in [
        'Quá giờ trả, còn tiền (1)',
        'Quá giờ trả, đã thu đủ (1)',
        'Quá giờ nhận, chưa nhận phòng (1)',
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      expect(_codes(tester), [201, 202, 203]);
      expect(server.overdues.single.query, isEmpty);
      await _openDetail(app, 203);
      await _back(app);
      expect(_overdueBar, findsOneWidget);
      await app.tap(find.text('Tất cả cơ sở'));
      await app.tap(find.widgetWithText(ListTile, 'Cơ sở Mẫu Hai'));
      expect(server.overdues.last.query, {'facilityId': '2'});
      expect(_codes(tester), [203]);
      _expectReadOnly(server);
    });

    qaTest('tự tải 30 giây, dưới nền thì ngừng; đơn đã xử lý thì tự mất', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, label: 'Đơn quá giờ');
      server.booking(202).status = 'COMPLETED';
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(server.overdues, hasLength(2));
      expect(_codes(tester), [201, 203]);
      app.background();
      await tester.pump(const Duration(minutes: 5));
      expect(server.overdues, hasLength(2));
      server.bookings.clear();
      app.foreground();
      await app.settle();
      expect(find.text('Không có đơn quá giờ'), findsOneWidget);
    });

    qaTest('hơn 300 đơn: báo có thể còn nữa', (tester) async {
      final server = _server()
        ..bookings = [
          for (var i = 0; i < 301; i++)
            QaBooking(
              3000 + i,
              1,
              checkIn: _at('20T14:00'),
              checkOut: _at('21T12:00').add(Duration(minutes: i)),
              status: 'IN_STAY',
            ),
        ];
      await _open(tester, server, label: 'Đơn quá giờ');
      expect(find.textContaining('Danh sách bị giới hạn'), findsOneWidget);
      expect(find.text('Quá giờ trả, đã thu đủ (300)'), findsOneWidget);
    });
  });

  group('360 dp, chữ 200%:', () {
    setUpAll(loadRealFonts);

    qaTest('danh sách, chi tiết, ảnh bill, quá giờ không cắt chữ', (
      tester,
    ) async {
      _screen(tester, const Size(360, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _server();
      final app = await QaApp.signedIn(tester, server);
      Future<void> readToEnd(Finder last) async {
        for (var i = 0; i < 30; i++) {
          expectNoClippedText(tester);
          await tester.dragFrom(const Offset(180, 450), const Offset(0, -250));
          await app.settle();
        }
        expect(last.hitTestable(), findsOneWidget);
      }

      await _go(app, 'Đặt phòng');
      await readToEnd(find.text('Đơn 205'));
      for (var i = 0; i < 30; i++) {
        await tester.dragFrom(const Offset(180, 300), const Offset(0, 250));
      }
      await app.settle();
      await tester.scrollUntilVisible(
        find.text('Đơn 201'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Đơn 201'));
      await app.settle();
      await _openDetail(app);
      await tester.scrollUntilVisible(
        _bill,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(_bill);
      await app.settle();
      expectNoClippedText(tester);
      await app.tap(_bill);
      await _decode(app);
      expect(tester.takeException(), isNull);
      await _back(app);
      await readToEnd(find.text('Đã xoá, không tính tiền'));
      await _back(app);
      await _go(app, 'Đơn quá giờ');
      await readToEnd(find.text('Đơn 203'));
    });
  });
}

DateTime _randomTime(Random random) =>
    _at('24T00:00').add(Duration(minutes: random.nextInt(60 * 24 * 60)));

void _expectHiddenText(QaApp app, String secret) =>
    expect(app.allText, isNot(contains(secret)));
