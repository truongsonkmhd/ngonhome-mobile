// QA F008: Khách hàng, lịch sử đặt, Khách lưu trú. Chạy cả app thật với máy chủ
// giả tìm, xếp thứ tự, chia trang và phân quyền như CustomerService,
// CustomerStayService, OrderReader. Tên khách, số điện thoại đều là giả.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/paged_controller.dart';
import 'package:ngonhome_mobile/features/guests/data/guest_filter.dart';
import 'package:ngonhome_mobile/features/guests/ui/guest_controllers.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _create = 'booking.create';
const _base = {permShort, permFull, permBooking, _create, permClean, permDirty};

/// Lễ tân đủ quyền xem.
const _full = {..._base, permMoney, permContact, permPay};
const _noContact = {..._base, permMoney, permPay};
const _noMoney = {..._base, permContact, permPay};

final _customersBar = find.widgetWithText(AppBar, 'Khách hàng');
final _guestsBar = find.widgetWithText(AppBar, 'Khách lưu trú');
final _historyBar = find.widgetWithText(AppBar, 'Lịch sử đặt');
final _detailBar = find.widgetWithText(AppBar, 'Đơn 101');
final _moreBar = find.widgetWithText(AppBar, 'Thêm');
final _moreCustomers = find.text('Xem thêm khách');
final _moreGuests = find.text('Xem thêm khách lưu trú');
final _box = find.byType(TextField);
const _changed = 'Danh sách vừa thay đổi nên đã được tải lại từ đầu';
const _phone = '0900 000 101';

/// Hôm nay ở Việt Nam, cộng [days] ngày, lúc [time] giờ Việt Nam.
DateTime _at(int days, String time) =>
    DateTime.parse('${todayInVietnam(days)}T$time:00+07:00');

String _show(int days) => todayInVietnam(days).split('-').reversed.join('/');

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

QaBooking _booking(
  int code,
  int customer,
  DateTime checkIn,
  DateTime checkOut, {
  int room = 1,
  String status = 'NEW',
  String? name,
  String? phone,
  String? note,
  int balance = 0,
}) => QaBooking(
  code,
  room,
  checkIn: checkIn,
  checkOut: checkOut,
  status: status,
  guestName: name ?? 'Đơn Mẫu ${const ['Một', 'Hai', 'Ba'][customer - 1]}',
  customerId: customer,
  phone: phone,
  note: note,
  balance: balance,
);

QaServer _server({
  Set<String> permissions = _full,
  List<QaUser> others = const [],
}) => QaServer(users: [_user(1, permissions), ...others])
  ..rooms = [
    QaRoom(1, '301', 'CLEAN'),
    QaRoom(2, '302', 'CLEAN'),
    QaRoom(3, '501', 'CLEAN', facilityId: 2),
  ]
  ..customers = [
    QaCustomer(
      1,
      'Nguyễn Mẫu Một',
      phone: _phone,
      contactChannel: 'Kênh mẫu 0900 000 191',
      note: 'Hồ sơ mẫu 0900 000 192',
    ),
    QaCustomer(2, 'Trần Mẫu Hai', phone: '0900 000 102'),
    QaCustomer(3, 'Ấn Mẫu Ba'),
    QaCustomer(4, 'Mẫu Đã Xoá', phone: '0900 000 104', deleted: true),
  ]
  ..bookings = [
    _booking(
      101,
      1,
      _at(-1, '14:00'),
      _at(1, '12:00'),
      status: 'IN_STAY',
      phone: _phone,
      note: 'Ghi chú đơn mẫu',
      balance: 654321,
    ),
    _booking(102, 2, _at(0, '15:00'), _at(1, '11:00'), room: 3),
    _booking(
      103,
      1,
      _at(-2, '14:00'),
      _at(0, '10:00'),
      room: 2,
      status: 'COMPLETED',
    ),
    _booking(
      104,
      3,
      _at(0, '14:00'),
      _at(1, '12:00'),
      room: 2,
      status: 'CANCELLED',
    ),
    _booking(
      105,
      3,
      _at(0, '13:00'),
      _at(1, '12:00'),
      room: 2,
      status: 'NO_SHOW',
    ),
    _booking(106, 1, _at(-4, '14:00'), _at(-3, '12:00'), status: 'COMPLETED'),
    _booking(107, 2, _at(1, '14:00'), _at(2, '12:00')),
    // Quá giờ trả từ hôm qua: không ở "Đang ở trong ngày"
    _booking(
      108,
      3,
      _at(-3, '14:00'),
      _at(-1, '12:00'),
      room: 3,
      status: 'IN_STAY',
    ),
  ];

/// [count] khách, mã 1 tới [count].
QaServer _manyCustomers(int count) => _server()
  ..customers = [
    for (var i = 1; i <= count; i++)
      QaCustomer(i, 'Khách Số $i', phone: '0900 000 ${'$i'.padLeft(3, '0')}'),
  ];

/// [count] đơn đang ở, mã từ 1001, cùng thứ tự với giờ nhận.
QaServer _manyGuests(int count) => _server()
  ..bookings = [
    for (var i = 1; i <= count; i++)
      _booking(
        1000 + i,
        1,
        _at(0, '00:00').add(Duration(minutes: i * 5)),
        _at(1, '12:00'),
        name: 'Khách Số $i',
        status: 'IN_STAY',
      ),
  ];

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
  String label = 'Khách hàng',
  double height = 3000,
}) async {
  _screen(tester, Size(800, height));
  final app = await QaApp.signedIn(tester, server);
  await _go(app, label);
  return app;
}

Future<void> _link(WidgetTester tester, String path) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': path}),
    ),
    (_) {},
  );
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _openHistory(QaApp app, [String name = 'Nguyễn Mẫu Một']) async {
  await app.tap(find.text(name));
  expect(_historyBar, findsOneWidget);
}

/// Danh bạ, lịch sử, rồi chi tiết đơn 101 đè lên nhau.
Future<QaApp> _openThree(WidgetTester tester, QaServer server) async {
  final app = await _open(tester, server);
  await _openHistory(app);
  await app.tap(find.text('Đơn 101'));
  expect(_detailBar, findsOneWidget);
  return app;
}

/// Mã các thẻ đơn đang hiện, từ trên xuống.
List<int> _codes(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(
      of: find.byType(Card),
      matching: find.textContaining(RegExp(r'^Đơn \d+$')),
    ),
  ))
    int.parse(t.data!.substring(4)),
];

/// Tên các thẻ khách đang hiện, từ trên xuống.
List<String> _names(WidgetTester tester) => [
  for (final card in find.byType(Card).evaluate())
    tester
        .widget<Text>(
          find
              .descendant(
                of: find.byElementPredicate((e) => e == card),
                matching: find.byType(Text),
              )
              .first,
        )
        .data!,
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
  RegExp('Tổng|Còn lại|Thanh toán'),
];
final List<Pattern> _guestSigns = [
  RegExp('Mẫu (Một|Hai|Ba)'),
  '0900',
  RegExp(r'Đơn 10\d'),
  RegExp('Hồ sơ mẫu|Kênh mẫu|Ghi chú đơn mẫu'),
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

/// Ghi mọi dòng debugPrint. Gọi hàm trả về trước khi test kết thúc.
(List<String>, void Function()) _recordLogs() {
  final lines = <String>[];
  final before = debugPrint;
  debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
  return (lines, () => debugPrint = before);
}

/// Mọi tin gửi xuống hệ điều hành, trừ kênh bàn phím là nơi phải có chữ gõ và
/// kênh trình đọc màn hình.
List<String> _recordPlatform(WidgetTester tester) {
  final sent = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  final before = messenger.allMessagesHandler;
  messenger.allMessagesHandler = (channel, handler, message) {
    const skip = {'flutter/textinput', 'flutter/accessibility'};
    if (message != null && !skip.contains(channel)) {
      final bytes = message.buffer.asUint8List(
        message.offsetInBytes,
        message.lengthInBytes,
      );
      sent.add('$channel ${String.fromCharCodes(bytes)}');
    }
    return handler?.call(message);
  };
  addTearDown(() => messenger.allMessagesHandler = before);
  return sent;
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
        query: query,
      );
      return (status, json! as Map<String, Object?>);
    }

    List<Object?> column(Object? items, String key) => [
      for (final o in items! as List) (o as Map)[key],
    ];
    List<Object?> ids([Map<String, String> query = const {}]) =>
        column(ask('/api/customers', query).$2['items'], 'id');
    void permit(Set<String> p) => server.users.first.permissions = {...p};

    test('danh bạ: mới nhất trước, tìm thì theo tên, bỏ hồ sơ đã xoá', () {
      expect(ids(), [3, 2, 1]);
      expect(ids({'q': 'mau'}), [3, 1, 2]);
      expect(ids({'q': 'NGUYEN'}), [1]);
      expect(ids({'q': '+84 900.000.102'}), [2]);
      expect(ids({'page': '1', 'size': '2'}), [1]);
      for (final bad in [
        {'size': '101'},
        {'size': '0'},
        {'page': '-1'},
        {'q': 'x' * 101},
      ]) {
        expect(ask('/api/customers', bad).$1, 400, reason: '$bad');
      }
    });

    test('danh bạ, lịch sử: thiếu guest.contact_view chỉ mất đúng số, không '
        'dò được theo số', () {
      permit(_noContact);
      final (status, page) = ask('/api/customers');
      expect(status, 200);
      final one = (page['items']! as List).last as Map;
      expect(one['phone'], isNull);
      expect(one['contactChannel'], isNotNull);
      expect(one['note'], isNotNull);
      expect(ids({'q': '0900'}), isEmpty);
      expect(ask('/api/customers/1/stays').$2['note'], isNotNull);
      permit({permContact, permMoney});
      expect(ask('/api/customers').$1, 403);
      expect(ask('/api/customers/1/stays').$1, 403);
    });

    test('lịch sử: đếm, thứ tự, tiền theo quyền, 404', () {
      final (_, one) = ask('/api/customers/1/stays');
      expect(column(one['items'], 'code'), [101, 103, 106]);
      expect(one['summary'], containsPair('completedCount', 2));
      expect(one['summary'], containsPair('totalSpent', 3000000 - 654321));
      final (_, three) = ask('/api/customers/3/stays');
      expect(three['summary'], containsPair('cancelledCount', 2));
      expect(
        three['summary'],
        containsPair('lastCheckInAt', qaInstant(_at(-3, '14:00'))),
      );
      expect(ask('/api/customers/4/stays').$1, 404);
      permit(_noMoney);
      final (_, hidden) = ask('/api/customers/1/stays');
      expect(hidden['summary'], isNot(contains('totalSpent')));
      expect(
        (hidden['items']! as List).first,
        isNot(anyOf(contains('orderTotal'), contains('paid'))),
      );
    });

    test('đơn: nhiều trạng thái một lúc, xếp theo giờ nhận rồi tới mã', () {
      server.bookings.add(_booking(100, 2, _at(0, '15:00'), _at(1, '11:00')));
      final (status, page) = ask('/api/orders', {
        'status': 'NEW,IN_STAY,COMPLETED',
        'sort': 'checkInAt',
      });
      expect(status, 200);
      expect(column(page['items'], 'code'), [
        ...[106, 108, 103, 101, 100, 102, 107],
      ]);
      expect(
        ask('/api/orders', {'status': 'NEW,LA', 'sort': 'checkInAt'}).$1,
        400,
      );
    });
  });

  group('Danh bạ khách:', () {
    qaTest('đúng thứ tự, đúng cột của web, đúng tham số, chỉ GET', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(_names(tester), ['Ấn Mẫu Ba', 'Trần Mẫu Hai', 'Nguyễn Mẫu Một']);
      expect(server.customerLists.single.query, {'page': '0', 'size': '20'});
      for (final text in [
        _phone,
        'Không có số điện thoại',
        'Kênh liên hệ: Kênh mẫu 0900 000 191',
        'Ghi chú: Hồ sơ mẫu 0900 000 192',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(app.allText, contains('3 khách, cập nhật lúc'));
      await tester.pump(const Duration(minutes: 10));
      expect(server.customerLists, hasLength(1), reason: 'không tự tải');
      _expectReadOnly(server);
    });

    qaTest('tìm: xếp theo tên; theo số; rỗng; bỏ lọc; xoá trắng', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _search(app, '  mau ');
      expect(server.customerLists.last.query['q'], 'mau');
      expect(_names(tester), ['Ấn Mẫu Ba', 'Nguyễn Mẫu Một', 'Trần Mẫu Hai']);
      await _search(app, '0900 000 102');
      expect(_names(tester), ['Trần Mẫu Hai']);
      await _search(app, 'không có ai');
      expect(find.text('Không thấy khách nào'), findsOneWidget);
      await app.tap(find.text('Bỏ hết bộ lọc'));
      expect(tester.widget<TextField>(_box).controller!.text, isEmpty);
      expect(server.customerLists.last.query, isNot(contains('q')));
      await _search(app, 'mau ba');
      await tester.enterText(_box, '');
      await app.settle();
      expect(_names(tester), hasLength(3));
    });

    qaTest('lịch sử: số tổng, thứ tự, đơn huỷ; khách chưa có đơn; khách vừa '
        'bị xoá', (tester) async {
      final server = _server();
      server.customers.add(QaCustomer(5, 'Khách Mới'));
      final app = await _open(tester, server);
      await _openHistory(app);
      expect(server.customerStays.single.path, '/api/customers/1/stays');
      expect(server.customerStays.single.query, isEmpty);
      for (final text in [
        'Nguyễn Mẫu Một',
        'Đã ở: 2 lần',
        'Đã huỷ hoặc không đến: 0 lần',
        'Lần gần nhất: ${_show(-1)}',
        'Tổng đã chi: 2.345.679 đ',
        'Ghi chú về khách: Hồ sơ mẫu 0900 000 192',
        '3 lần đặt, mới nhất trước',
        'Phòng 301 · Cơ sở Mẫu Một',
        'Nhận 14:00 ${_show(-1)}',
        'Trả 12:00 ${_show(1)}',
      ]) {
        expect(find.text(text), findsWidgets, reason: text);
      }
      expect(_codes(tester), [101, 103, 106]);
      await _back(app);
      await _openHistory(app, 'Ấn Mẫu Ba');
      expect(find.text('Đã huỷ hoặc không đến: 2 lần'), findsOneWidget);
      expect(find.text('Lần gần nhất: ${_show(-3)}'), findsOneWidget);
      expect(_codes(tester), [104, 105, 108]);
      await _back(app);
      await _openHistory(app, 'Khách Mới');
      expect(find.text('Khách chưa có đơn nào'), findsOneWidget);
      expect(find.text('Lần gần nhất: chưa có'), findsOneWidget);
      await _back(app);
      server.customers.first.deleted = true;
      await _openHistory(app);
      expect(find.text('Không tìm thấy khách.'), findsOneWidget);
      _expectReadOnly(server);
    });

    qaTest('hơn 100 lần đặt: hiện 100 và nói rõ còn nữa', (tester) async {
      final server = _server()
        ..bookings = [
          for (var i = 0; i < 101; i++)
            _booking(
              2000 + i,
              1,
              _at(-i, '14:00'),
              _at(1 - i, '12:00'),
              status: 'COMPLETED',
            ),
        ];
      final app = await _open(tester, server, height: 30000);
      await _openHistory(app);
      expect(
        find.text('100 lần đặt gần nhất trên 101, mới nhất trước'),
        findsOneWidget,
      );
      expect(_codes(tester), [for (var i = 0; i < 100; i++) 2000 + i]);
    });

    qaTest('mất mạng: giữ bản cũ kèm dải báo ở cả danh bạ lẫn lịch sử', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openHistory(app);
      server.offline = true;
      _reopen(app);
      await app.settle();
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(_codes(tester), [101, 103, 106]);
      await _back(app);
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(find.text(_phone), findsOneWidget);
      await _openHistory(app, 'Trần Mẫu Hai');
      expect(find.text(networkText), findsOneWidget);
      server
        ..offline = false
        ..expireAccessTokens();
      await app.tap(find.text('Thử lại'));
      expect(_codes(tester), [107, 102]);
      app.expectNoReuse();
    });
  });

  group('Quyền:', () {
    for (final (name, permissions, guests) in [
      ('thiếu guest.contact_view', _noContact, true),
      ('thiếu cả tiền lẫn liên hệ', _base, true),
      (
        'thiếu booking.view',
        {permShort, permFull, permClean, permContact, permMoney},
        false,
      ),
      (
        'quản lý nhóm dọn, kể cả có guest.contact_view',
        {permShort, permClean, permBooking, permAllTasks, permContact},
        false,
      ),
      ('dọn phòng', {permShort, permClean, permDirty}, false),
    ]) {
      qaTest('$name: không mục, liên kết thẳng cũng không gọi danh bạ', (
        tester,
      ) async {
        _screen(tester, const Size(800, 3000));
        final server = _server(permissions: permissions)..leakContact = true;
        await QaApp.signedIn(tester, server, landing: find.byType(AppBar));
        for (final path in [
          '/khach-hang',
          '/khach-hang?tu=tong-quan',
          '/khach-luu-tru',
        ]) {
          await _link(tester, path);
          expect(_customersBar, findsNothing, reason: path);
          expect(
            _guestsBar,
            guests && path == '/khach-luu-tru' ? findsOneWidget : findsNothing,
          );
        }
        if (_tab('Thêm').evaluate().isNotEmpty) {
          await tester.tap(_tab('Thêm'));
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('Khách hàng'), findsNothing);
          expect(
            find.text('Khách lưu trú'),
            guests ? findsOneWidget : findsNothing,
          );
        }
        expect(server.customerLists, isEmpty);
        expect(server.customerStays, isEmpty);
        expect(server.orderLists, guests ? isNotEmpty : isEmpty);
      });
    }

    qaTest('Khách lưu trú: máy chủ trả tiền cũng không hiện; thiếu liên hệ thì '
        'không có số, không mời tìm bằng số', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noContact)..leakContact = true;
      final app = await _open(tester, server, label: 'Khách lưu trú');
      expect(_codes(tester), [103, 101, 102]);
      expect(find.text('Đơn Mẫu Một'), findsNWidgets(2));
      _expectHidden(app, [..._moneySigns, 'điện thoại', '0900']);
      handle.dispose();
    });

    qaTest('thiếu money.view mà máy chủ lỡ trả: danh bạ, lịch sử, chi tiết đều '
        'không có tiền', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney)..leakMoney = true;
      final app = await _open(tester, server);
      _expectHidden(app, _moneySigns);
      await _openHistory(app);
      expect(_codes(tester), [101, 103, 106]);
      _expectHidden(app, _moneySigns);
      await app.tap(find.text('Đơn 101'));
      expect(find.text('Ghi chú đơn mẫu'), findsOneWidget);
      _expectHidden(app, _moneySigns);
      handle.dispose();
    });

    qaTest('mất booking.view khi ba màn đang đè nhau: trở lại app thì gỡ cả '
        'ba', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openThree(tester, server);
      server.users.first.permissions.remove(permBooking);
      _reopen(app);
      await app.settle();
      for (final bar in [_detailBar, _historyBar, _customersBar]) {
        expect(bar, findsNothing);
      }
      // "Mẫu Một" còn là tên cơ sở trên màn được đưa về
      _expectHidden(app, ['Nguyễn Mẫu', ..._guestSigns.skip(1)]);
      handle.dispose();
    });

    qaTest('mất booking.view rồi mới mở lịch sử: gỡ cả danh bạ, không '
        'gọi lịch sử, không hiện gì của khách', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.users.first.permissions.remove(permBooking);
      await app.tap(find.text('Nguyễn Mẫu Một'));
      await app.settle();
      expect(_historyBar, findsNothing);
      expect(_customersBar, findsNothing);
      expect(server.customerStays, isEmpty);
      _expectHidden(app, ['Nguyễn Mẫu', ..._guestSigns.skip(1)]);
    });

    for (final (label, more) in [
      ('Khách hàng', _moreCustomers),
      ('Khách lưu trú', _moreGuests),
    ]) {
      qaTest('$label: 403 khi bấm Xem thêm thì xoá hết dòng đang hiện', (
        tester,
      ) async {
        final server = label == 'Khách hàng'
            ? _manyCustomers(30)
            : _manyGuests(30);
        final app = await _open(tester, server, label: label, height: 9000);
        expect(find.textContaining('Khách Số'), findsNWidgets(20));
        server.users.first.permissions.remove(permBooking);
        await app.tap(more);
        expect(find.textContaining('Khách Số'), findsNothing);
        // Danh bạ hỏi lại quyền nên biết ngay và gỡ cả màn; Khách lưu trú dựa
        // vào 403 của máy chủ
        if (label == 'Khách hàng') {
          expect(_customersBar, findsNothing);
        } else {
          expect(find.textContaining('Bạn không có quyền'), findsOneWidget);
        }
        expect(app.allText, isNot(contains('0900')));
      });
    }

    // Đổi vai trò của người dùng thì máy chủ huỷ phiên; còn sửa quyền của chính
    // vai trò đó thì phiên vẫn sống và quyền mới có hiệu lực ngay.
    qaTest('bị rút guest.contact_view mà phiên còn sống: trở lại app thì không '
        'còn đọc danh bạ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.users.first.permissions.remove(permContact);
      final calls = server.customerLists.length;
      _reopen(app);
      await app.settle();
      expect(
        app.allText,
        isNot(contains('0900')),
        reason: 'kênh liên hệ, ghi chú vẫn hiện',
      );
      expect(server.customerLists, hasLength(calls));
    });
  });

  group('Phân trang:', () {
    qaTest('không đổi gì: danh bạ và khách lưu trú xem tới hết', (
      tester,
    ) async {
      final server = _manyCustomers(47)..bookings = _manyGuests(47).bookings;
      final app = await _open(tester, server, height: 15000);
      expect(find.text('Đang hiện 20 trên 47 khách'), findsOneWidget);
      await app.tap(_moreCustomers);
      await app.tap(_moreCustomers);
      expect(_names(tester), [for (var i = 47; i > 0; i--) 'Khách Số $i']);
      expect(_moreCustomers, findsNothing);
      await _go(app, 'Khách lưu trú');
      await app.tap(_moreGuests);
      await app.tap(_moreGuests);
      expect(_codes(tester), [for (var i = 1; i <= 47; i++) 1000 + i]);
      expect(find.text(_changed), findsNothing);
    });

    for (final (name, change) in <(String, void Function(QaServer))>[
      ('có khách mới', (s) => s.customers.add(QaCustomer(99, 'Khách Số 99'))),
      ('một khách đã hiện bị xoá', (s) => s.customers[40].deleted = true),
    ]) {
      qaTest('$name giữa hai lần tải: tải lại và báo, rồi đủ', (tester) async {
        final server = _manyCustomers(47);
        final app = await _open(tester, server, height: 15000);
        change(server);
        await app.tap(_moreCustomers);
        expect(find.text(_changed), findsOneWidget);
        await app.tap(_moreCustomers);
        expect(find.text(_changed), findsNothing);
        await app.tap(_moreCustomers);
        final live = server.customers.where((c) => !c.deleted).toList()
          ..sort((a, b) => b.id.compareTo(a.id));
        expect(_names(tester), live.map((c) => c.name));
      });
    }

    qaTest('đơn cùng giờ nhận nằm vắt qua hai trang: không trùng, không sót', (
      tester,
    ) async {
      final server = _manyGuests(45);
      for (final b in server.bookings) {
        b.checkIn = _at(0, '14:00');
      }
      server.bookings.shuffle(Random(8));
      final app = await _open(
        tester,
        server,
        label: 'Khách lưu trú',
        height: 15000,
      );
      await app.tap(_moreGuests);
      await app.tap(_moreGuests);
      expect(_codes(tester), [for (var i = 1; i <= 45; i++) 1000 + i]);
    });

    // Bộ điều khiển thật, tầng gọi mạng thật, máy chủ giả đổi liên tục.
    for (final kind in ['danh bạ', 'danh bạ có từ khoá', 'khách lưu trú']) {
      for (final ops in [1, 3]) {
        qaTest('ngẫu nhiên, $kind, đổi tối đa $ops chỗ mỗi lần tải', (
          tester,
        ) async {
          final server = _server();
          _screen(tester, const Size(800, 3000));
          final app = await QaApp.signedIn(tester, server);
          final random = Random(20261224 + ops);
          final stay = kind == 'khách lưu trú';
          final q = kind == 'danh bạ có từ khoá' ? 'khach' : '';
          var next = 1000;
          DateTime time() =>
              _at(0, '00:00').add(Duration(minutes: random.nextInt(60 * 23)));
          QaBooking order() =>
              _booking(++next, 1, time(), _at(1, '12:00'), status: 'IN_STAY');
          QaCustomer person() =>
              QaCustomer(++next, 'Khách ${random.nextInt(9999)}');
          void mutate() {
            if (stay) {
              final list = server.bookings;
              switch (random.nextInt(3)) {
                case 1 when list.isNotEmpty:
                  list.removeAt(random.nextInt(list.length));
                case 2 when list.isNotEmpty:
                  list[random.nextInt(list.length)].checkIn = time();
                default:
                  list.add(order());
              }
              return;
            }
            final list = server.customers;
            switch (random.nextInt(3)) {
              case 1 when list.isNotEmpty:
                list.removeAt(random.nextInt(list.length));
              case 2 when list.isNotEmpty:
                list[random.nextInt(list.length)].name =
                    'Khách ${random.nextInt(9999)}';
              default:
                list.add(person());
            }
          }

          List<int> truth() {
            final (_, json) = server.act(
              server.users.first,
              'GET',
              stay ? '/api/orders' : '/api/customers',
              query: {
                if (stay) 'sort': 'checkInAt',
                if (q.isNotEmpty) 'q': q,
                'size': '100',
              },
            );
            return [
              for (final o in (json! as Map)['items'] as List)
                (o as Map)[stay ? 'code' : 'id'] as int,
            ];
          }

          var appended = 0, reloaded = 0, silent = 0;
          for (var round = 0; round < 100; round++) {
            final count = 25 + random.nextInt(70);
            server
              ..bookings = [if (stay) ...List.generate(count, (_) => order())]
              ..customers = [
                if (!stay) ...List.generate(count, (_) => person()),
              ];
            final user = app.dependencies.session.user!;
            final PagedController<Object?, Object?> c;
            final List<int> Function() shown;
            if (stay) {
              final g = GuestsController(
                repository: app.dependencies.guests,
                fetchFacilities: app.dependencies.checkoutSchedules.facilities,
                user: user,
                memory: GuestFilterMemory(),
              )..loadNow();
              c = g;
              shown = () => [for (final o in g.items!) o.code];
            } else {
              final g = CustomersController(
                repository: app.dependencies.guests,
                user: user,
                reloadPermissions: app.dependencies.session.reloadPermissions,
              );
              q.isEmpty ? g.loadNow() : g.search(q);
              c = g;
              shown = () => [for (final o in g.items!) o.id];
            }
            Future<void> settle() async {
              for (var i = 0; i < 6; i++) {
                await tester.pump(const Duration(milliseconds: 50));
              }
            }

            await settle();
            expect(shown(), truth().take(20));
            for (var step = 0; step < 4 && c.hasMore; step++) {
              final had = shown().length;
              for (var i = random.nextInt(ops + 1); i > 0; i--) {
                mutate();
              }
              unawaited(c.loadMore());
              await settle();
              final now = truth();
              final got = shown();
              expect(got.toSet(), hasLength(got.length), reason: 'trùng');
              expect(c.total, now.length);
              if (c.changedWhilePaging) {
                reloaded++;
                expect(got, now.take(got.length));
                continue;
              }
              appended++;
              expect(got.skip(had), now.skip(had).take(got.length - had));
              if (now.take(got.length).any((id) => !got.contains(id))) silent++;
            }
            c.dispose();
          }
          expect(appended, greaterThan(20));
          expect(reloaded, greaterThan(20));
          if (ops == 1) expect(silent, 0);
        });
      }
    }

    qaTest('bấm đúp Xem thêm gọi một lần; đứt mạng giữ dòng cũ', (
      tester,
    ) async {
      final server = _manyCustomers(30);
      final app = await _open(tester, server, height: 15000);
      server.loseReplyOnce.add('/api/customers');
      final at = tester.getCenter(_moreCustomers);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(server.customerLists, hasLength(2));
      expect(find.text(networkText), findsOneWidget);
      expect(_names(tester), hasLength(20));
      await app.tap(_moreCustomers);
      expect(_names(tester), hasLength(30));
    });
  });

  group('Từ khoá:', () {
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
      qaTest('$name rồi vào lại: không còn từ khoá ở cả hai màn', (
        tester,
      ) async {
        final server = _server(others: [_user(2, _full)]);
        final app = await _open(tester, server, label: 'Khách lưu trú');
        await app.tap(find.widgetWithText(ChoiceChip, 'Đang ở'));
        await _search(app, 'don mau mot');
        expect(_codes(tester), [101]);
        expect(app.dependencies.guestFilterMemory.read(1)!.keyword, isEmpty);
        await _go(app, 'Khách hàng');
        await _search(app, 'nguyen mau');
        expect(_names(tester), hasLength(1));
        await leave(app, server);
        expect(app.allText, isNot(contains(RegExp('don mau|nguyen mau'))));
        for (final label in ['Khách lưu trú', 'Khách hàng']) {
          await _go(app, label);
          final last = label == 'Khách hàng'
              ? server.customerLists.last
              : server.orderLists.last;
          expect(last.query, isNot(contains('q')), reason: label);
          expect(tester.widget<TextField>(_box).controller!.text, isEmpty);
        }
        // Bộ lọc khác chỉ còn khi chưa tự đăng xuất
        final kept = name == 'rời màn' || name == 'hết phiên';
        expect(
          server.orderLists.last.query['status'],
          kept ? 'IN_STAY' : 'NEW,IN_STAY,COMPLETED',
        );
      });
    }

    qaTest('không lọt vào câu lỗi, log, hay tin gửi xuống hệ điều hành', (
      tester,
    ) async {
      final (logs, restore) = _recordLogs();
      final sent = _recordPlatform(tester);
      final server = _server();
      final app = await _open(tester, server);
      const word = 'Tu Khoa Mau';
      final faults = <void Function()>[
        () => server.offline = true,
        () => server.down.addAll(['/api/customers', '/api/orders']),
        () => server.replyInstead.addAll({
          '/api/customers': {'items': 'sai', 'total': 1},
          '/api/orders': {'items': 'sai', 'total': 1},
        }),
      ];
      for (final label in ['Khách hàng', 'Khách lưu trú']) {
        await _go(app, label);
        for (final fault in faults) {
          fault();
          await _search(app, word);
          expect(find.text('Thử lại'), findsOneWidget);
          expect(
            tester
                .widgetList<Text>(find.byType(Text))
                .where((t) => t.data?.contains(word) ?? false),
            isEmpty,
          );
          server
            ..offline = false
            ..down.clear()
            ..replyInstead.clear();
        }
        await _search(app, '0900 000 101');
      }
      await _go(app, 'Khách hàng');
      await _openHistory(app);
      await app.tap(find.text('Đơn 101'));
      restore();
      final leak = RegExp('Tu.Khoa|0900|%20Mau|M.u M.t');
      expect(sent, isNotEmpty);
      expect(logs.where(leak.hasMatch), isEmpty);
      expect(sent.where(leak.hasMatch), isEmpty);
      expect(app.store.written.where(leak.hasMatch), isEmpty);
    });

    qaTest('chỉ gửi khi bấm tìm; máy không nhớ chữ; tối đa 100 ký tự', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await tester.enterText(_box, 'x' * 120);
      await app.settle();
      expect(server.customerLists, hasLength(1));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(server.customerLists.last.query['q'], 'x' * 100);
      expect(server.customerLists.last.status, 200);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.autocorrect, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.autofillHints, isNull);
      expect(field.enableSuggestions, isTrue);
    });
  });

  group('Đăng xuất, hết phiên:', () {
    qaTest('hết phiên khi danh bạ, lịch sử, chi tiết đang đè nhau: mất ngay cả '
        'ba, kết quả muộn không hiện cho người sau', (tester) async {
      final handle = tester.ensureSemantics();
      final second = _user(2, _noContact);
      final server = _server(others: [second]);
      final app = await _openThree(tester, server);
      final gate = _holdNext(server, '/api/customers/1/stays');
      _reopen(app);
      await tester.pump(const Duration(milliseconds: 100));
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      _expectHidden(app, _guestSigns);
      await app.logIn(second);
      gate.complete();
      await app.settle();
      _expectHidden(app, ['0900', 'Hồ sơ mẫu']);
      expect(_historyBar, findsNothing);
      expect(_detailBar, findsNothing);
      final calls = server.customerLists.length;
      await _go(app, 'Khách lưu trú');
      expect(server.customerLists, hasLength(calls));
      app.expectNoReuse();
      handle.dispose();
    });

    for (final screens in [1, 2, 3]) {
      qaTest('đăng xuất từ màn thứ $screens: Back khoá lúc chờ, xong thì gỡ '
          'hết ngay khung hình đó', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = screens == 3
            ? await _openThree(tester, server)
            : await _open(tester, server);
        if (screens == 2) await _openHistory(app);
        final gate = _holdNext(server, '/api/auth/app/logout');
        await app.tapLogout();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Đang đăng xuất…'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          [_customersBar, _historyBar, _detailBar][screens - 1],
          findsOneWidget,
        );
        gate.complete();
        var frames = 0;
        while (app.dependencies.session.user != null && frames++ < 40) {
          await tester.pump(const Duration(milliseconds: 5));
        }
        await tester.pump();
        expect(app.dependencies.session.user, isNull);
        for (final text in ['Mẫu Một', '0900', 'Hồ sơ mẫu']) {
          expect(app.allText, isNot(contains(text)));
        }
        await app.settle();
        expect(loginButton, findsOneWidget);
        _expectHidden(app, _guestSigns);
        handle.dispose();
      });
    }

    qaTest('hết phiên khi hộp chọn ngày đang mở: hộp cũng mất', (tester) async {
      final server = _server();
      final app = await _open(tester, server, label: 'Khách lưu trú');
      await app.tap(find.text('Hôm nay, ${_show(0)}'));
      expect(find.byType(DatePickerDialog), findsOneWidget);
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expect(find.byType(DatePickerDialog), findsNothing);
    });
  });

  group('Kết quả về muộn:', () {
    qaTest('từ khoá cũ về sau từ khoá mới', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, '/api/customers');
      await tester.enterText(_box, 'nguyen');
      await tester.tap(find.byTooltip('Tìm'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(InkWell).hitTestable(), findsWidgets);
      expect(app.allText, isNot(contains('0900')), reason: 'dữ liệu câu cũ');
      await _search(app, 'tran');
      gate.complete();
      await app.settle();
      expect(_names(tester), ['Trần Mẫu Hai']);
    });

    qaTest('lịch sử khách trước về sau khi đã mở khách khác', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, '/api/customers/1/stays');
      await _openHistory(app);
      expect(_codes(tester), isEmpty);
      await _back(app);
      await _openHistory(app, 'Trần Mẫu Hai');
      gate.complete();
      await app.settle();
      expect(find.text('Trần Mẫu Hai'), findsOneWidget);
      expect(_codes(tester), [107, 102]);
    });

    qaTest('Xem thêm đang chờ thì đổi ngày: phần về muộn bị bỏ', (
      tester,
    ) async {
      final server = _manyGuests(30);
      server.bookings.add(_booking(5001, 2, _at(2, '14:00'), _at(4, '12:00')));
      final app = await _open(
        tester,
        server,
        label: 'Khách lưu trú',
        height: 9000,
      );
      final gate = _holdNext(server, '/api/orders');
      await tester.tap(_moreGuests);
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 3; i++) {
        await app.tap(find.byTooltip('Ngày sau'));
      }
      expect(_codes(tester), [5001]);
      gate.complete();
      await app.settle();
      expect(_codes(tester), [5001]);
      expect(find.text('1 khách lưu trú', findRichText: true), findsNothing);
      expect(app.allText, contains('1 khách lưu trú, cập nhật lúc'));
    });
  });

  group('Khách lưu trú:', () {
    qaTest('mặc định, nhóm, loại ngày, cơ sở, ngày: đúng dòng, đúng tham số', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, label: 'Khách lưu trú');
      String utc(DateTime t) => t.toUtc().toIso8601String();
      expect(_codes(tester), [103, 101, 102]);
      expect(server.orderLists.single.query, {
        'status': 'NEW,IN_STAY,COMPLETED',
        'checkInTo': utc(_at(1, '00:00')),
        'checkOutFrom': utc(_at(0, '00:00')),
        'sort': 'checkInAt',
        'page': '0',
        'size': '20',
      });
      Future<void> chip(String label) =>
          app.tap(find.widgetWithText(ChoiceChip, label));
      await chip('Chưa nhận phòng');
      expect(_codes(tester), [102]);
      await chip('Đang ở');
      expect(_codes(tester), [101]);
      await chip('Đã trả phòng');
      expect(_codes(tester), [103]);
      await chip('Ngày trả phòng');
      expect(_codes(tester), [103]);
      await chip('Tất cả');
      await app.tap(find.byTooltip('Ngày sau'));
      expect(_codes(tester), [101, 102]);
      await chip('Ngày nhận phòng');
      expect(_codes(tester), [107]);
      await app.tap(find.byTooltip('Ngày trước'));
      expect(_codes(tester), [102]);
      await app.tap(find.text('Tất cả cơ sở'));
      await app.tap(find.widgetWithText(ListTile, 'Cơ sở Mẫu Một'));
      expect(find.text('Không có khách lưu trú'), findsOneWidget);
      expect(server.orderLists.last.query, {
        'facilityId': '1',
        'status': 'NEW,IN_STAY,COMPLETED',
        'checkInFrom': utc(_at(0, '00:00')),
        'checkInTo': utc(_at(1, '00:00')),
        'sort': 'checkInAt',
        'page': '0',
        'size': '20',
      });
      await app.tap(find.text('Bỏ hết bộ lọc'));
      expect(_codes(tester), [103, 101, 102]);
      _expectReadOnly(server);
    });

    qaTest('mốc 0 giờ Việt Nam: đủ người ở, đến, đi; không lẫn ngày bên', (
      tester,
    ) async {
      final server = _server()
        ..bookings = [
          // Trả đúng 0 giờ hôm nay: còn tính; trả 23:59 hôm qua: không
          _booking(1, 1, _at(-1, '10:00'), _at(0, '00:00')),
          _booking(2, 1, _at(-1, '10:01'), _at(-1, '23:59')),
          _booking(3, 1, _at(0, '00:00'), _at(0, '03:00')),
          _booking(4, 1, _at(0, '23:59'), _at(1, '03:00')),
          _booking(5, 1, _at(1, '00:00'), _at(1, '03:00')),
          _booking(6, 1, _at(-5, '10:00'), _at(5, '10:00')),
        ];
      final app = await _open(tester, server, label: 'Khách lưu trú');
      expect(_codes(tester), [6, 1, 3, 4]);
      await app.tap(find.widgetWithText(ChoiceChip, 'Ngày nhận phòng'));
      expect(_codes(tester), [3, 4]);
      await app.tap(find.widgetWithText(ChoiceChip, 'Ngày trả phòng'));
      expect(_codes(tester), [1, 3]);
    });

    // Đồng hồ thật của app không chỉnh được từ ngoài, nên dùng bộ điều khiển.
    for (final local in [true, false]) {
      qaTest(
        'qua nửa đêm, đồng hồ máy trả giờ ${local ? 'địa phương' : 'UTC'}: '
        'tìm lại sang ngày mới, ngày tự chọn thì giữ',
        (tester) async {
          final server = _server();
          _screen(tester, const Size(800, 3000));
          final app = await QaApp.signedIn(tester, server);
          var now = DateTime.utc(2026, 12, 23, 16, 59, 59);
          final c = GuestsController(
            repository: app.dependencies.guests,
            fetchFacilities: app.dependencies.checkoutSchedules.facilities,
            user: app.dependencies.session.user!,
            memory: app.dependencies.guestFilterMemory,
            now: () => local ? now.toLocal() : now,
          )..loadNow();
          await app.settle();
          String from() => server.orderLists.last.query['checkOutFrom']!;
          expect(c.date, DateTime.utc(2026, 12, 23));
          expect(from(), '2026-12-22T17:00:00.000Z');
          now = DateTime.utc(2026, 12, 23, 17);
          expect(c.today, DateTime.utc(2026, 12, 24));
          expect(
            c.date,
            DateTime.utc(2026, 12, 23),
            reason: 'dữ liệu đang hiện',
          );
          c.loadNow();
          expect(
            c.items,
            isNull,
            reason: 'không để dòng hôm qua dưới ngày mới',
          );
          await app.settle();
          expect(c.date, DateTime.utc(2026, 12, 24));
          expect(from(), '2026-12-23T17:00:00.000Z');
          c.setDate(DateTime.utc(2026, 12, 20), keyword: '');
          now = now.add(const Duration(days: 1));
          c.loadNow();
          await app.settle();
          expect(from(), '2026-12-19T17:00:00.000Z');
          // Cuối năm sang năm mới
          c.setDate(DateTime.utc(2026, 12, 31), keyword: '');
          await app.settle();
          expect(
            server.orderLists.last.query['checkInTo'],
            '2026-12-31T17:00:00.000Z',
          );
          final calls = server.orderLists.length;
          c.setDate(DateTime.utc(2019, 12, 31), keyword: '');
          await app.settle();
          expect(server.orderLists, hasLength(calls));
          c.dispose();
        },
      );
    }

    qaTest('tìm mã đơn, tên, số; đổi bộ lọc thì áp dụng chữ trong ô', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, label: 'Khách lưu trú');
      await _search(app, '102');
      expect(_codes(tester), [102]);
      await _search(app, '0900000101');
      expect(_codes(tester), [101]);
      await tester.enterText(_box, 'mau hai');
      await app.tap(find.widgetWithText(ChoiceChip, 'Chưa nhận phòng'));
      expect(server.orderLists.last.query['q'], 'mau hai');
      expect(_codes(tester), [102]);
      expect(
        app.dependencies.guestFilterMemory.read(1),
        const GuestFilter(group: GuestGroup.arriving),
      );
    });
  });

  group('Đường đi:', () {
    qaTest('danh bạ dài: tìm, xem thêm, lịch sử, đơn, Back từng bước về đúng '
        'chỗ cũ; trở lại app thì tải lại đủ dòng', (tester) async {
      final server = _manyCustomers(60)
        ..bookings = [
          _booking(101, 25, _at(0, '14:00'), _at(1, '12:00'), name: 'Đơn Mẫu'),
        ];
      final app = await _open(tester, server, height: 700);
      await _search(app, 'khach');
      await tester.scrollUntilVisible(
        _moreCustomers,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(_moreCustomers);
      await app.settle();
      await app.tap(_moreCustomers);
      final card = find.text('0900 000 025');
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(card);
      await app.settle();
      final place = tester.getTopLeft(card);
      final calls = server.customerLists.length;
      await app.tap(card);
      expect(_historyBar, findsOneWidget);
      await _back(app);
      expect(tester.getTopLeft(card), place);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(server.customerLists, hasLength(calls));
      _reopen(app);
      await app.settle();
      expect(server.customerLists.last.query, {
        'q': 'khach',
        'page': '0',
        'size': '40',
      });
      await _back(app);
      expect(_moreBar, findsOneWidget);
    });

    qaTest('Back từng bước qua ba màn rồi về Thêm; đơn từ Khách lưu trú về '
        'Khách lưu trú', (tester) async {
      final server = _server();
      final app = await _openThree(tester, server);
      for (final bar in [_historyBar, _customersBar, _moreBar]) {
        await _back(app);
        expect(bar, findsOneWidget);
      }
      await _go(app, 'Khách lưu trú');
      await app.tap(find.text('Đơn 101'));
      expect(_detailBar, findsOneWidget);
      await app.tap(find.byType(BackButton));
      expect(_guestsBar, findsOneWidget);
      _expectReadOnly(server);
    });

    qaTest('chạm đúp: thẻ khách mở một lịch sử, thẻ đơn mở một chi tiết, nút '
        'quay lại chỉ lùi một màn', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      Future<void> twice(Finder finder, [int gap = 0]) async {
        final at = tester.getCenter(finder);
        await tester.tapAt(at);
        if (gap > 0) await tester.pump(Duration(milliseconds: gap));
        await tester.tapAt(at);
        await app.settle();
      }

      await twice(find.text('Nguyễn Mẫu Một'));
      expect(server.customerStays, hasLength(1));
      await twice(find.text('Đơn 101'));
      expect(server.orderDetails, hasLength(1));
      await twice(find.byType(BackButton), 100);
      expect(_historyBar, findsOneWidget);
      await twice(find.byType(BackButton), 100);
      expect(_customersBar, findsOneWidget);
      await twice(find.byType(BackButton), 100);
      expect(_moreBar, findsOneWidget);
    });
  });

  qaTest('không có nút ghi, gọi, nhắn, sao chép, xuất ở ba màn; giữ lâu cũng '
      'không', (tester) async {
    final sent = _recordPlatform(tester);
    final server = _server();
    final app = await _open(tester, server);
    void check() {
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(SelectionArea), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      final tips = [
        for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip)))
          ?t.message,
      ].join('\n');
      expect(
        '${app.allText}\n$tips',
        isNot(
          contains(
            RegExp(
              'Gọi|Nhắn|Sao chép|Chia sẻ|Xuất|Thêm khách|Sửa|Xoá|Gộp|Lưu |'
              'Huỷ đơn|Gia hạn|Thu tiền',
            ),
          ),
        ),
      );
    }

    check();
    await tester.longPress(find.text(_phone));
    await app.settle();
    check();
    await _openHistory(app);
    check();
    await tester.longPress(find.textContaining('Hồ sơ mẫu'));
    await app.settle();
    check();
    await _back(app);
    await _go(app, 'Khách lưu trú');
    check();
    expect(sent.where((s) => s.contains('Clipboard.setData')), isEmpty);
    _expectReadOnly(server);
  });

  group('Trình đọc màn hình:', () {
    qaTest('thẻ khách, thẻ đơn đọc liền một lượt, là nút, chạm được', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      SemanticsData data(String text) =>
          tester.getSemantics(find.text(text)).getSemanticsData();
      final card = data('Nguyễn Mẫu Một');
      for (final part in [
        'Nguyễn Mẫu Một',
        _phone,
        'Kênh liên hệ',
        'Ghi chú',
      ]) {
        expect(card.label, contains(part));
      }
      expect(card.flagsCollection.isButton, isTrue);
      expect(card.hasAction(SemanticsAction.tap), isTrue);
      final live = data(
        tester
            .widgetList<Text>(find.textContaining('3 khách, cập nhật'))
            .single
            .data!,
      );
      expect(live.flagsCollection.isLiveRegion, isTrue);
      await _openHistory(app);
      final stay = data('Đơn 101');
      expect(stay.label, contains('Phòng 301'));
      expect(stay.label, contains('Tổng đơn'));
      expect(stay.flagsCollection.isButton, isTrue);
      handle.dispose();
    });
  });

  group('360 dp, chữ 200%:', () {
    setUpAll(loadRealFonts);

    qaTest('danh bạ, lịch sử, khách lưu trú với chữ rất dài không cắt', (
      tester,
    ) async {
      _screen(tester, const Size(360, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final long = 'Khách Tên Rất Dài ' * 8;
      final server = _server();
      server.customers = [
        QaCustomer(1, 'Khách Cuối', phone: '0900 000 102'),
        QaCustomer(
          2,
          long.trim(),
          phone: '+84 (900) 000-101 0900 000',
          contactChannel: 'kenhlienhekhongcodaucach' * 2,
          note: 'Ghi chú dài mẫu ' * 60,
        ),
      ];
      final app = await QaApp.signedIn(tester, server);
      Future<void> readToEnd(Finder last) async {
        for (var i = 0; i < 40; i++) {
          expectNoClippedText(tester);
          await tester.dragFrom(const Offset(180, 450), const Offset(0, -300));
          await app.settle();
        }
        expect(last.hitTestable(), findsOneWidget);
      }

      await _link(tester, '/khach-hang');
      expect(_customersBar, findsOneWidget);
      await readToEnd(find.text('Khách Cuối'));
      final name = find.text(long.trim());
      await tester.scrollUntilVisible(
        name,
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(name);
      await app.settle();
      await app.tap(name);
      expect(_historyBar, findsOneWidget);
      await readToEnd(find.text('Đơn 102'));
      await _back(app);
      await _link(tester, '/khach-luu-tru');
      expect(_guestsBar, findsOneWidget);
      await readToEnd(find.text('Đơn 102'));
    });
  });
}
