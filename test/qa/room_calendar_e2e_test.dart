// QA F007: Lịch phòng một ngày. Chạy cả app thật với máy chủ giả lọc đơn theo
// occupancy, phân quyền và cắt ngày như BookingQueryService.calendar. Mã đơn,
// tên khách, số tiền đều là giả.
//
// App lấy giờ máy thật, nên dữ liệu của phần chạy cả app tính theo hôm nay. Ca
// nào cần giờ chính xác thì dựng riêng màn lịch với đồng hồ đặt được, vẫn dùng
// phiên và tầng gọi mạng thật.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/json_read.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/room_calendar/data/room_calendar.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/day_plan.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_calendar_page.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts, testApp;
import 'qa_app.dart';
import 'qa_server.dart';

const _path = '/api/room-calendar';
const _create = 'booking.create';
const _base = {permShort, permFull, permBooking, _create, permClean, permDirty};
const _full = {..._base, permMoney, permContact, permPay};
const _noMoney = {..._base, permContact, permPay};

/// Quản lý nhóm dọn: xem lịch, không tạo đơn.
const _cleaningLead = {
  ...{permShort, permClean, permDirty, permGuestName},
  ...{permBooking, permAllTasks},
};

final _bar = find.widgetWithText(AppBar, 'Lịch phòng');
final _moreBar = find.widgetWithText(AppBar, 'Thêm');
final _stale = find.textContaining('Chưa cập nhật được');
const _lateOut = 'Quá giờ trả, chưa trả phòng';
const _lateIn = 'Quá giờ nhận, chưa nhận phòng';
const _overlap = 'Chồng giờ với đơn khác';
const _oldOrder = 'Quá ngày trả: đơn GoHost chưa trả phòng';
const _spill = 'Hết giờ trước ngày này, giờ dọn lấn sang';

/// [time] `HH:mm` giờ Việt Nam của ngày cách hôm nay [days] ngày.
DateTime _on(int days, String time) =>
    DateTime.parse('${todayInVietnam(days)}T$time:00+07:00');

/// Giờ Việt Nam tháng 12/2026, `ddTHH:mm`.
DateTime _at(String stamp) => DateTime.parse('2026-12-$stamp:00+07:00');

/// `HH:mm dd/MM/yyyy` giờ Việt Nam, viết riêng để không dựa vào mã app.
String _stamp(DateTime t) {
  final v = t.toUtc().add(const Duration(hours: 7)).toIso8601String();
  return '${v.substring(11, 16)} ${v.substring(8, 10)}/${v.substring(5, 7)}/'
      '${v.substring(0, 4)}';
}

String _dayText(int days) => _stamp(_on(days, '12:00')).substring(6);

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

QaBooking _order(
  int code,
  int roomId,
  DateTime from,
  DateTime to, {
  String status = 'NEW',
  int balance = 0,
  int buffer = 30,
  bool unassigned = false,
  bool past = false,
}) => QaBooking(
  code,
  roomId,
  checkIn: from,
  checkOut: to,
  status: status,
  balance: balance,
  bufferMinutes: buffer,
  unassigned: unassigned,
  imported: past,
  pastCheckout: past,
  guestName: 'Khách Mẫu $code',
  phone: '0900 000 $code',
);

List<Map<String, Object?>> get _facilities => [
  QaServer.facility(1, 'Cơ sở Mẫu Một'),
  QaServer.facility(2, 'Cơ sở Mẫu Hai'),
  QaServer.facility(3, 'Cơ sở Mẫu Ba', active: false),
];

/// Các ca của ngày mai (+1), không phụ thuộc giờ chạy test.
QaServer _server({
  Set<String> permissions = _full,
  List<QaUser> others = const [],
}) => QaServer(users: [_user(1, permissions), ...others])
  ..facilities = _facilities
  ..rooms = [
    QaRoom(1, '301', 'DIRTY'),
    QaRoom(2, '302', 'CLEAN'),
    QaRoom(3, '303', 'CLEAN'),
    QaRoom(4, '304', 'CLEAN'),
    QaRoom(5, '305', 'CLEAN'),
    QaRoom(6, '306', 'CLEAN', salesSuspended: true),
    QaRoom(7, '307', 'CLEAN'),
    QaRoom(8, '308', 'CLEAN'),
    QaRoom(9, '309', 'CLEAN'),
    QaRoom(10, '501', 'CLEAN', facilityId: 2),
    QaRoom(11, '701', 'CLEAN', facilityId: 3),
  ]
  ..bookings = [
    // Quay vòng, cả hai đều vắt nửa đêm
    _order(401, 1, _on(0, '00:30'), _on(1, '12:00'), status: 'IN_STAY'),
    _order(402, 1, _on(1, '14:00'), _on(2, '12:00'), balance: 654321),
    // Ở qua nhiều ngày
    _order(403, 2, _on(-1, '14:00'), _on(3, '12:00'), status: 'IN_STAY'),
    // Trả 23:45, dọn 30 phút lấn sang 00:15
    _order(404, 3, _on(0, '23:15'), _on(0, '23:45')),
    // Trả đúng 0 giờ, không có giờ dọn: máy chủ không trả về
    _order(405, 4, _on(0, '14:00'), _on(1, '00:00'), buffer: 0),
    // Trọn ngày, từ 0 giờ tới 0 giờ
    _order(406, 4, _on(1, '00:00'), _on(2, '00:00')),
    // Giờ dọn riêng của đơn: 120 phút
    _order(407, 7, _on(0, '20:00'), _on(0, '22:30'), buffer: 120),
    _order(408, 8, _on(1, '10:00'), _on(1, '12:00'), status: 'NO_SHOW'),
    _order(409, 8, _on(1, '15:00'), _on(1, '16:00'), status: 'CANCELLED'),
    // Cách nhau 15 phút, chưa đủ giờ dọn
    _order(410, 9, _on(1, '08:00'), _on(1, '10:00')),
    _order(411, 9, _on(1, '10:15'), _on(1, '12:00'), balance: -100000),
    _order(412, 6, _on(1, '09:00'), _on(1, '11:00')),
    _order(413, 1, _on(1, '13:00'), _on(1, '18:00'), unassigned: true),
    _order(414, 11, _on(1, '13:00'), _on(1, '18:00')),
  ]
  ..locks = [
    QaLock(5, _on(0, '20:00'), _on(1, '06:00'), kind: 'MAINTENANCE'),
    QaLock(
      5,
      _on(1, '22:00'),
      _on(2, '09:00'),
      kind: 'GUEST_HOLD',
      note: 'Ghi chú khoá mẫu',
    ),
    QaLock(6, _on(1, '13:00'), _on(1, '14:00')),
    QaLock(10, _on(1, '08:00'), _on(1, '09:00'), deleted: true),
    QaLock(10, _on(0, '08:00'), _on(1, '00:00')),
  ];

/// Lịch ngày 23/12/2026 của các phòng cho sẵn.
QaServer _december(
  List<QaBooking> bookings, {
  List<QaLock> locks = const [],
  int rooms = 1,
}) => QaServer(users: [_user(1, _full)])
  ..rooms = [for (var i = 1; i <= rooms; i++) QaRoom(i, '30$i', 'CLEAN')]
  ..bookings = [...bookings]
  ..locks = [...locks];

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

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

/// Mở app rồi vào Lịch phòng. Màn đủ cao để mọi phòng đều được dựng.
Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, {
  double height = 6000,
  Finder? landing,
}) async {
  _screen(tester, Size(800, height));
  final app = await QaApp.signedIn(tester, server, landing: landing);
  await _go(app, 'Lịch phòng');
  return app;
}

Future<void> _tomorrow(QaApp app) => app.tap(find.byTooltip('Ngày sau'));

/// Riêng màn lịch với đồng hồ [now], phiên và tầng gọi mạng vẫn là thật.
Future<QaApp> _openAt(
  WidgetTester tester,
  QaServer server,
  DateTime Function() now,
) async {
  _screen(tester, const Size(800, 6000));
  final app = await QaApp.signedIn(tester, server);
  final d = app.dependencies;
  await tester.pumpWidget(
    testApp(
      RoomCalendarPage(
        session: d.session,
        repository: d.roomCalendar,
        schedules: d.checkoutSchedules,
        memory: d.roomCalendarMemory,
        now: now,
        onOpenOrder: (_, _) {},
      ),
    ),
  );
  await app.settle();
  return app;
}

/// Mọi chữ trong thẻ của phòng, từ trên xuống, trừ số giờ dưới thanh 24 giờ
/// và hai nút khoá, mở khoá (F013 kiểm riêng).
List<String> _texts(WidgetTester tester, Finder card) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: card, matching: find.byType(Text)),
  ))
    if (!const {
      ...{'0', '6', '12', '18', '24'},
      ...{'Khoá phòng', 'Mở khoá'},
    }.contains(t.data))
      t.data!,
];

List<String> _room(WidgetTester tester, int id) {
  expect(find.byKey(ValueKey(id)), findsOneWidget, reason: 'phòng $id');
  return _texts(tester, find.byKey(ValueKey(id)));
}

List<String> _loose(WidgetTester tester, String title) => _texts(
  tester,
  find.ancestor(of: find.text(title), matching: find.byType(Card)),
);

/// Mã phòng đang hiện, từ trên xuống.
List<String> _codes(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(
    find.textContaining(RegExp(r'^Phòng \d+$')),
  ))
    t.data!.substring(6),
];

/// Các dòng phải có của một đơn.
List<String> _row(
  QaServer server,
  int code,
  String title,
  String status, [
  List<String> money = const [],
]) {
  final b = server.booking(code);
  return [
    title,
    'Khách Mẫu $code, đơn $code',
    status,
    if (b.unassigned) 'Trước ở phòng ${server.room(b.roomId).code}',
    'Nhận ${_stamp(b.checkIn)}',
    'Trả ${_stamp(b.checkOut)}',
    ...money,
  ];
}

Finder _orderRow(int code) => find.ancestor(
  of: find.textContaining('đơn $code'),
  matching: find.byType(InkWell),
);

Finder _chip(String label) =>
    find.widgetWithText(ChoiceChip, label, skipOffstage: false);

Future<void> _pickFacility(QaApp app, String from, String to) async {
  await app.tap(find.text(from));
  await app.tap(find.widgetWithText(ListTile, to));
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
  final others = server.holdReply;
  server.holdReply = (c) {
    if (held || c.path != path) return others?.call(c);
    held = true;
    return gate;
  };
  return gate;
}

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
  RegExp('Còn lại|hoàn khách'),
];
final List<Pattern> _guestSigns = [
  RegExp(r'Khách Mẫu \d'),
  RegExp(r'đơn \d'),
  'Ghi chú khoá',
  '654.321',
  RegExp(r'Phòng \d'),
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

/// Phản hồi của máy chủ giả, đọc qua đúng bộ đọc JSON của app.
RoomCalendar _read(QaServer server, String from) {
  final (status, json) = server.act(
    server.users.first,
    'GET',
    _path,
    query: {'from': from, 'days': '1'},
  );
  expect(status, 200);
  return RoomCalendar.fromJson(
    JsonObject.of(jsonDecode(jsonEncode(json))),
    OrderAccess.of(server.users.first.permissions),
  );
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    setUp(() => server = _server());

    (int, Map<String, Object?>) ask([Map<String, String> query = const {}]) {
      final (status, json) = server.act(
        server.users.first,
        'GET',
        _path,
        query: {'from': todayInVietnam(1), 'days': '1', ...query},
      );
      return (status, json! as Map<String, Object?>);
    }

    List<Object?> all(Map<String, Object?> body, String list, String field) => [
      for (final o in body[list]! as List) (o as Map)[field],
    ];
    Map<Object?, Object?> order(Map<String, Object?> body, int code) =>
        (body['orders']! as List).cast<Map<Object?, Object?>>().singleWhere(
          (o) => o['code'] == code,
        );

    test('lọc theo occupancy có giờ dọn từng đơn; bỏ đơn huỷ, giữ Khách không '
        'đến; khoá chưa gỡ của phòng đang liệt kê', () {
      final (status, body) = ask();
      expect(status, 200);
      expect(body['from'], '${todayInVietnam(1)}T00:00:00+07:00');
      expect(body['to'], '${todayInVietnam(2)}T00:00:00+07:00');
      expect(all(body, 'rooms', 'roomId'), [for (var i = 1; i <= 10; i++) i]);
      expect(all(body, 'orders', 'code'), [
        ...[401, 413, 402, 403, 404, 406, 412, 407, 408, 410, 411, 414],
      ]);
      expect(all(body, 'locks', 'roomId'), [5, 5, 6]);
      for (final code in [410, 411]) {
        expect(order(body, code)['overlapping'], isTrue);
      }
      for (final code in [401, 402, 408, 413]) {
        expect(order(body, code)['overlapping'], isFalse);
      }
    });

    test('lọc cơ sở; phòng chứa giường không liệt kê', () {
      server.rooms.add(
        QaRoom(12, '501A', 'CLEAN', facilityId: 2, parentId: 10),
      );
      final (_, two) = ask({'facilityId': '2'});
      expect(all(two, 'rooms', 'roomCode'), ['501A']);
      expect(two['orders'], isEmpty);
      final (_, three) = ask({'facilityId': '3'});
      expect(three['rooms'], isEmpty);
      expect(all(three, 'orders', 'code'), [414]);
    });

    test('thiếu money.view: balance null, money vắng; thiếu booking.view 403; '
        'tham số sai 400', () {
      expect(order(ask().$2, 402), contains('money'));
      server.users.first.permissions = {..._noMoney};
      final poor = order(ask().$2, 402);
      expect(poor, containsPair('balance', null));
      expect(poor, isNot(contains('money')));
      expect(poor.keys, isNot(contains('customerPhone')));
      for (final bad in [
        {'from': ''},
        {'from': '2026-02-30'},
        {'from': '23/12/2026'},
        {'days': '0'},
        {'days': '46'},
        {'facilityId': 'x'},
      ]) {
        expect(ask(bad).$1, 400, reason: '$bad');
      }
      server.users.first.permissions = {permShort, permMoney};
      expect(ask().$1, 403);
    });

    test(
      'đơn GoHost cũ: cặp có bên quá ngày trả chỉ chồng khi giờ ở chồng',
      () {
        server.bookings = [
          _order(1, 1, _at('22T14:00'), _at('23T10:00'), past: true)
            ..status = 'IN_STAY',
          _order(2, 1, _at('23T10:15'), _at('23T12:00'), past: true),
        ];
        final query = {'from': '2026-12-23'};
        expect(order(ask(query).$2, 1)['overlapping'], isFalse);
        expect(order(ask(query).$2, 1)['pastCheckout'], isTrue);
        // Đơn Mới không mang nhãn dù cột đã bật
        expect(order(ask(query).$2, 2)['pastCheckout'], isFalse);
        server.booking(2).checkIn = _at('23T09:45');
        expect(order(ask(query).$2, 1)['overlapping'], isTrue);
      },
    );
  });

  group('Nội dung:', () {
    qaTest('đủ mọi ca của một ngày, đúng từng dòng', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      expect(server.calendars.last.query, {
        'from': todayInVietnam(1),
        'days': '1',
      });
      expect(find.text(_dayText(1)), findsOneWidget);
      List<String> head(String code, [String state = 'Sạch']) => [
        'Phòng $code',
        state,
        'Loại mẫu',
      ];
      const stay = 'Đang lưu trú';
      expect(_room(tester, 1), [
        ...head('301', 'Chưa dọn'),
        ..._row(server, 401, 'Từ hôm trước đến 12:00', stay),
        '12:00 đến 14:00: trống',
        ..._row(server, 402, 'Từ 14:00 đến hôm sau', 'Mới', [
          'Còn lại: 654.321 đ',
        ]),
      ]);
      expect(_room(tester, 2), [
        ...head('302'),
        ..._row(server, 403, 'Cả ngày', stay),
      ]);
      expect(_room(tester, 3), [
        ...head('303'),
        ..._row(server, 404, _spill, 'Mới'),
        'Trống cả ngày',
      ]);
      expect(_room(tester, 4), [
        ...head('304'),
        ..._row(server, 406, '00:00 đến 24:00', 'Mới'),
      ]);
      expect(_room(tester, 5), [
        ...head('305'),
        '00:00 đến 06:00: khoá, Sửa phòng',
        'Khoá từ ${_stamp(_on(0, '20:00'))} đến ${_stamp(_on(1, '06:00'))}',
        '06:00 đến 22:00: trống',
        '22:00 đến 24:00: khoá, Khách đặt',
        'Ghi chú khoá mẫu',
        'Khoá từ ${_stamp(_on(1, '22:00'))} đến ${_stamp(_on(2, '09:00'))}',
      ]);
      expect(_room(tester, 6), [
        ...head('306'),
        'Đang ngừng bán',
        ..._row(server, 412, '09:00 đến 11:00', 'Mới'),
        '13:00 đến 14:00: khoá, Khác',
        'Khoá từ ${_stamp(_on(1, '13:00'))} đến ${_stamp(_on(1, '14:00'))}',
      ]);
      expect(_room(tester, 7), [
        ...head('307'),
        ..._row(server, 407, _spill, 'Mới'),
        'Trống cả ngày',
      ]);
      expect(_room(tester, 8), [
        ...head('308'),
        'Trống cả ngày',
        ..._row(
          server,
          408,
          'Khách không đến, không giữ phòng',
          'Khách không đến',
        ),
      ]);
      expect(_room(tester, 9), [
        ...head('309'),
        _overlap,
        '00:00 đến 08:00: trống',
        ..._row(server, 410, '08:00 đến 10:00', 'Mới'),
        '10:00 đến 10:15: trống',
        ..._row(server, 411, '10:15 đến 12:00', 'Mới', [
          'Phải hoàn khách: 100.000 đ',
        ]),
        '12:00 đến 24:00: trống',
      ]);
      expect(_room(tester, 10), [...head('501'), 'Trống cả ngày']);
      expect(_loose(tester, 'Phòng chưa xếp (1)'), [
        'Phòng chưa xếp (1)',
        ..._row(server, 413, '13:00 đến 18:00', 'Mới'),
      ]);
      expect(_loose(tester, 'Đơn ở phòng không có trên lịch (1)'), [
        'Đơn ở phòng không có trên lịch (1)',
        ..._row(server, 414, '13:00 đến 18:00', 'Mới'),
      ]);
      expect(find.text('Cơ sở Mẫu Ba'), findsOneWidget);
      expect(app.allText, isNot(contains('409')));
      expect(app.allText, isNot(contains('405')));
      expect(app.allText, contains('chưa trừ giờ dọn'));
      _expectReadOnly(server);
    });

    qaTest('bộ lọc đếm đúng, lọc tại chỗ không gọi máy chủ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      final calls = server.calls.length;
      for (final (label, rooms) in [
        ('Tất cả (10)', [for (var i = 1; i <= 9; i++) '30$i', '501']),
        ('Cần xử lý (1)', ['309']),
        ('Có khách (5)', ['301', '302', '304', '306', '309']),
        ('Trống cả ngày (4)', ['303', '307', '308', '501']),
      ]) {
        await app.tap(_chip(label));
        expect(_codes(tester), rooms, reason: label);
      }
      expect(find.textContaining('Phòng chưa xếp ('), findsNothing);
      expect(server.calls, hasLength(calls));
    });

    qaTest('trả đúng 0 giờ, còn 30 phút dọn: ngày sau không tính là có khách, '
        'ngày trước ghi 24:00', (tester) async {
      final server = _december([
        _order(1, 1, _at('22T14:00'), _at('23T00:00'))..status = 'COMPLETED',
      ]);
      final app = await _openAt(tester, server, () => _at('23T10:00'));
      expect(_room(tester, 1).skip(3), [
        ..._row(server, 1, _spill, 'Hoàn thành'),
        'Trống cả ngày',
      ]);
      expect(_chip('Có khách (0)'), findsOneWidget);
      expect(_chip('Trống cả ngày (1)'), findsOneWidget);
      await app.tap(find.byTooltip('Ngày trước'));
      expect(_room(tester, 1).skip(3), [
        '00:00 đến 14:00: trống',
        ..._row(server, 1, '14:00 đến 24:00', 'Hoàn thành'),
      ]);
    });

    qaTest('mã trạng thái, loại khoá, tình trạng dọn lạ: hiện nguyên mã, vẫn '
        'giữ phòng', (tester) async {
      final server = _december(
        [_order(1, 1, _at('23T08:00'), _at('23T09:00'))..status = 'ON_HOLD'],
        locks: [QaLock(1, _at('23T12:00'), _at('23T13:00'), kind: 'AUDIT')],
      );
      server.rooms.first.status = 'INSPECTING';
      await _openAt(tester, server, () => _at('23T07:00'));
      final texts = _room(tester, 1);
      expect(texts, containsAll(['INSPECTING', 'ON_HOLD']));
      expect(texts, contains('12:00 đến 13:00: khoá, AUDIT'));
      expect(texts, contains('09:00 đến 12:00: trống'));
    });
  });

  group('Theo giờ hiện tại:', () {
    qaTest('quá giờ chưa trả: chữ chạy theo giờ, trả rồi thì trống', (
      tester,
    ) async {
      var now = _at('23T10:00');
      final server = _december([
        _order(1, 1, _at('22T14:00'), _at('23T09:00'))..status = 'IN_STAY',
      ]);
      final app = await _openAt(tester, server, () => now);
      expect(_room(tester, 1).skip(3), [
        _lateOut,
        ..._row(server, 1, 'Từ hôm trước đến 09:00', 'Đang lưu trú'),
        '09:00 đến 10:00: đơn 1 chưa trả phòng',
        '10:00 đến 24:00: chỉ trống khi khách trả phòng',
      ]);
      // Mất mạng thì chữ vẫn theo giờ
      server.offline = true;
      now = _at('23T10:20');
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(_stale, findsOneWidget);
      expect(
        _room(tester, 1),
        contains('09:00 đến 10:20: đơn 1 chưa trả phòng'),
      );
      server
        ..offline = false
        ..booking(1).status = 'COMPLETED';
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(_stale, findsNothing);
      expect(_room(tester, 1), contains('09:00 đến 24:00: trống'));
      expect(_room(tester, 1), isNot(contains(_lateOut)));
    });

    qaTest('mốc: nhận trễ đúng 30 phút thì chưa báo, đúng giờ trả thì chưa '
        'quá', (tester) async {
      var now = _at('23T10:00');
      final server = _december([
        _order(1, 1, _at('23T09:30'), _at('23T12:00')),
        _order(2, 2, _at('22T14:00'), _at('23T10:00'))..status = 'IN_STAY',
      ], rooms: 2);
      final app = await _openAt(tester, server, () => now);
      expect(app.allText, isNot(contains('Quá giờ')));
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(_room(tester, 1), contains(_lateIn));
      expect(_room(tester, 2), contains(_lateOut));
      // Hết giờ mà chưa từng nhận: web không còn báo quá giờ nhận
      now = _at('23T12:00');
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(_room(tester, 1), isNot(contains(_lateIn)));
    });

    qaTest('hết giờ 23:45 hôm trước, chưa trả, giờ dọn còn lấn sang: vẫn báo, '
        'không tính là trống', (tester) async {
      final server = _december([
        _order(1, 1, _at('22T14:00'), _at('22T23:45'))..status = 'IN_STAY',
      ]);
      await _openAt(tester, server, () => _at('23T01:00'));
      final texts = _room(tester, 1);
      expect(texts, contains(_lateOut));
      expect(texts, contains('00:00 đến 01:00: đơn 1 chưa trả phòng'));
      expect(texts, isNot(contains('Trống cả ngày')));
      expect(_chip('Trống cả ngày (0)'), findsOneWidget);
      expect(_chip('Có khách (1)'), findsOneWidget);
    });

    // F007.md: "phần sau ghi chỉ trống khi khách trả phòng".
    qaTest('khách trước chưa trả mà đã tới giờ khách sau: khoảng còn lại vẫn '
        'chỉ trống khi khách trả phòng', (tester) async {
      final server = _december([
        _order(1, 1, _at('22T14:00'), _at('23T12:00'))..status = 'IN_STAY',
        _order(2, 1, _at('23T12:30'), _at('23T14:00')),
      ]);
      await _openAt(tester, server, () => _at('23T12:45'));
      final texts = _room(tester, 1);
      expect(texts, contains('12:00 đến 12:45: đơn 1 chưa trả phòng'));
      expect(texts, isNot(contains('14:00 đến 24:00: trống')));
      expect(texts, contains('14:00 đến 24:00: chỉ trống khi khách trả phòng'));
    });

    qaTest('đơn GoHost cũ còn ghi đang ở: đúng câu của web, không kéo dài', (
      tester,
    ) async {
      final server = _december([
        _order(1, 1, _at('22T14:00'), _at('23T09:00'), past: true)
          ..status = 'IN_STAY',
      ]);
      await _openAt(tester, server, () => _at('23T15:00'));
      final texts = _room(tester, 1);
      expect(texts, contains(_oldOrder));
      expect(texts, contains('09:00 đến 24:00: chỉ trống khi khách trả phòng'));
      expect(texts.join('\n'), isNot(contains('đơn 1 chưa trả')));
    });

    qaTest('qua nửa đêm: sang ngày mới, kết quả muộn của ngày cũ bị bỏ; ngày '
        'tự chọn thì đứng yên', (tester) async {
      var now = _at('23T23:59');
      final server = _december([
        _order(1, 1, _at('23T14:00'), _at('23T16:00'))..status = 'COMPLETED',
        _order(2, 1, _at('24T14:00'), _at('24T16:00')),
      ]);
      final app = await _openAt(tester, server, () => now);
      expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);
      final gate = _holdNext(server, _path);
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      // Yêu cầu của ngày cũ còn treo, chưa quá hạn chờ 20 giây
      now = _at('24T00:00');
      _reopen(app);
      await app.settle();
      expect(server.calendars.last.query['from'], '2026-12-24');
      expect(find.text('Hôm nay, 24/12/2026'), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(_room(tester, 1).join(), contains('đơn 2'));
      expect(_room(tester, 1).join(), isNot(contains('đơn 1')));

      // Không chạm vào máy: tới kỳ tự tải là sang ngày
      now = _at('25T00:00');
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(server.calendars.last.query['from'], '2026-12-25');
      expect(find.text('Hôm nay, 25/12/2026'), findsOneWidget);
      expect(_room(tester, 1), contains('Trống cả ngày'));

      await app.tap(find.byTooltip('Ngày trước'));
      expect(find.text('24/12/2026'), findsOneWidget);
      now = _at('26T00:01');
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(server.calendars.last.query['from'], '2026-12-24');
    });

    qaTest('00:30 giờ Việt Nam là ngày mới dù UTC còn hôm trước', (
      tester,
    ) async {
      final server = _december([]);
      await _openAt(tester, server, () => DateTime.utc(2026, 12, 22, 17, 30));
      expect(server.calendars.single.query['from'], '2026-12-23');
      expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);
    });
  });

  group('Ngẫu nhiên:', () {
    test('từng phút của ngày: khoảng phủ kín, trống không đè đơn, khoá, khách '
        'chưa trả; mỗi đơn hiện đúng một chỗ', () {
      final random = Random(20261224);
      final from = _at('23T00:00');
      final to = _at('24T00:00');
      const statuses = [
        ...['NEW', 'NEW', 'IN_STAY', 'IN_STAY', 'COMPLETED'],
        ...['CANCELLED', 'NO_SHOW'],
      ];
      var free = 0, overrun = 0, previous = 0, issues = 0;
      for (var round = 0; round < 250; round++) {
        // Hay rơi đúng mốc 0 giờ
        DateTime time(int maxHours) => random.nextInt(6) == 0
            ? (random.nextBool() ? from : to)
            : from.add(
                Duration(
                  minutes: random.nextInt((maxHours + 20) * 60) - 20 * 60,
                ),
              );
        final server = _december(const [], rooms: 4);
        server.rooms.add(QaRoom(9, '309', 'CLEAN', salesSuspended: true));
        for (var i = 0; i < 9; i++) {
          final start = time(26);
          final status = statuses[random.nextInt(statuses.length)];
          final toMidnight = start.isBefore(from) && random.nextInt(4) == 0;
          server.bookings.add(
            _order(
              100 + i,
              [1, 2, 3, 4, 9][random.nextInt(5)],
              start,
              toMidnight
                  ? from
                  : start.add(Duration(minutes: 1 + random.nextInt(1800))),
              status: status,
              buffer: random.nextInt(241),
              unassigned: status == 'NEW' && random.nextInt(4) == 0,
              past: status == 'IN_STAY' && random.nextInt(4) == 0,
            ),
          );
        }
        for (var i = 0; i < 3; i++) {
          final start = time(26);
          server.locks.add(
            QaLock(
              1 + random.nextInt(4),
              start,
              start.add(Duration(minutes: 1 + random.nextInt(900))),
              deleted: random.nextInt(5) == 0,
            ),
          );
        }
        final now = time(40);
        final plan = buildDayPlan(_read(server, '2026-12-23'), now);
        final shown = <int>[
          for (final f in plan)
            for (final o in [...f.unassigned, ...f.elsewhere]) o.code,
        ];
        for (final day in plan.expand((f) => f.rooms)) {
          final reason = 'vòng $round, phòng ${day.room.id}, lúc $now';
          final here = server.bookings.where(
            (b) =>
                b.roomId == day.room.id &&
                !b.unassigned &&
                b.status != 'CANCELLED' &&
                b.checkIn.isBefore(to) &&
                from.isBefore(b.occupiedUntil),
          );
          final holding = here.where((b) => b.status != 'NO_SHOW').toList();
          final late = holding.where(
            (b) =>
                b.status == 'IN_STAY' &&
                !b.pastCheckout &&
                b.checkOut.isBefore(now),
          );
          bool covers(DateTime start, DateTime end, DateTime t) =>
              !t.isBefore(start) && t.isBefore(end);

          for (var m = 0; m < 24 * 60; m++) {
            final t = from.add(Duration(minutes: m));
            final slots = day.slots.where((s) => covers(s.start, s.end, t));
            final want = {
              for (final b in holding)
                if (covers(b.checkIn, b.checkOut, t)) 'đơn ${b.code}',
              for (final b in late)
                if (covers(b.checkOut, now, t)) 'chưa trả ${b.code}',
              for (final (i, l) in server.locks.indexed)
                if (!l.deleted &&
                    l.roomId == day.room.id &&
                    covers(l.startsAt, l.endsAt, t))
                  'khoá ${i + 1}',
            };
            if (want.isEmpty && !day.room.salesSuspended) want.add('trống');
            final got = [
              for (final s in slots)
                switch (s) {
                  OrderSlot(:final order) => 'đơn ${order.code}',
                  OverrunSlot(:final order) => 'chưa trả ${order.code}',
                  LockSlot(:final lock) => 'khoá ${lock.id}',
                  FreeSlot() => 'trống',
                },
            ];
            expect(got, hasLength(want.length), reason: '$reason, phút $m');
            expect(got.toSet(), want, reason: '$reason, phút $m');
          }
          for (final (i, s) in day.slots.indexed) {
            expect(s.start.isBefore(s.end), isTrue, reason: reason);
            expect(s.start.isBefore(from) || s.end.isAfter(to), isFalse);
            if (i > 0) {
              expect(s.start.isBefore(day.slots[i - 1].start), isFalse);
            }
          }
          bool stillIn(DateTime start) => holding.any(
            (b) =>
                b.status == 'IN_STAY' &&
                // Giờ trả đã qua thật, kể cả khi cờ của máy chủ còn sót
                (b.pastCheckout
                    ? !b.checkOut.isAfter(now) && !b.checkOut.isAfter(start)
                    : b.checkOut.isBefore(now) &&
                          now.isAfter(from) &&
                          !now.isAfter(start)) &&
                // Khách sau đã vào thì khách này chắc đã đi
                !holding.any(
                  (n) =>
                      n.code != b.code &&
                      {'IN_STAY', 'COMPLETED'}.contains(n.status) &&
                      !n.checkIn.isBefore(b.checkOut) &&
                      !n.checkIn.isAfter(start),
                ),
          );
          for (final s in day.slots.whereType<FreeSlot>()) {
            expect(s.guestStillIn, stillIn(s.start), reason: reason);
          }
          expect(
            day.freeAllDay,
            day.slots.length == 1 && _isFree(day.slots[0]) && !stillIn(from),
          );

          // room-map.ts issueOf, thêm khách chưa trả và đơn GoHost cũ có giờ dọn
          // lấn sang
          final today = holding.where(
            (b) => b.checkIn.isBefore(to) && b.checkOut.isAfter(from),
          );
          final seen = {
            ...today,
            for (final b in late)
              if (now.isAfter(from)) b,
            for (final b in holding)
              if (b.pastCheckout &&
                  b.status == 'IN_STAY' &&
                  !b.checkOut.isAfter(from))
                b,
          };
          final flags = {
            for (final o in _read(server, '2026-12-23').orders)
              if (o.overlapping) o.code,
          };
          final want = seen.any((b) => flags.contains(b.code))
              ? _overlap
              : seen.any((b) => b.pastCheckout && b.status == 'IN_STAY')
              ? _oldOrder
              : seen.any(
                  (b) =>
                      b.status == 'NEW' &&
                      now.difference(b.checkIn) > const Duration(minutes: 30) &&
                      b.checkOut.isAfter(now),
                )
              ? _lateIn
              : seen.any(late.contains)
              ? _lateOut
              : null;
          expect(day.issue, want, reason: reason);

          expect(
            {
              for (final s in day.slots)
                if (s is OrderSlot) s.order.code,
            },
            {for (final b in today) b.code},
          );
          expect(
            {for (final o in day.previous) o.code},
            {
              for (final b in holding)
                if (!b.checkOut.isAfter(from)) b.code,
            },
          );
          shown.addAll([
            for (final s in day.slots)
              if (s is OrderSlot) s.order.code,
            for (final o in [...day.previous, ...day.noShows]) o.code,
          ]);
          free += day.slots.whereType<FreeSlot>().length;
          overrun += day.slots.whereType<OverrunSlot>().length;
          previous += day.previous.length;
          if (day.issue != null) issues++;
        }
        // Khách không đến hết giờ trước 0 giờ thì bỏ, như web
        expect(shown..sort(), [
          for (final b in server.bookings)
            if (b.status != 'CANCELLED' &&
                b.checkIn.isBefore(to) &&
                from.isBefore(b.occupiedUntil) &&
                (b.status != 'NO_SHOW' || b.checkOut.isAfter(from)))
              b.code,
        ]);
      }
      // Dữ liệu ngẫu nhiên thật sự chạm tới từng ca
      for (final count in [free, overrun, previous, issues]) {
        expect(count, greaterThan(25));
      }
    });
  });

  group('Đổi ngày, cơ sở:', () {
    qaTest('lùi, tiến, chọn trong hộp; bỏ dữ liệu ngày cũ trong lúc chờ', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(server.calendars.single.query['from'], todayInVietnam());
      expect(find.text('Hôm nay, ${_dayText(0)}'), findsOneWidget);
      final gate = _holdNext(server, _path);
      await _tomorrow(app);
      expect(_codes(tester), isEmpty);
      expect(app.allText, isNot(contains('Khách Mẫu')));
      gate.complete();
      await app.settle();
      expect(_codes(tester), hasLength(10));
      await app.tap(find.text(_dayText(1)));
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await app.tap(find.text('OK'));
      expect(server.calendars, hasLength(2));
      for (final days in [0, -1]) {
        await app.tap(find.byTooltip('Ngày trước'));
        expect(server.calendars.last.query['from'], todayInVietnam(days));
      }
    });

    qaTest('kết quả về ngược thứ tự: chỉ ngày và cơ sở chọn sau cùng được '
        'hiện', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final first = _holdNext(server, _path);
      await _tomorrow(app);
      final second = _holdNext(server, _path);
      await _tomorrow(app);
      final third = _holdNext(server, _path);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      expect(server.calendars.last.query, {
        'from': todayInVietnam(2),
        'days': '1',
        'facilityId': '2',
      });
      third.complete();
      await app.settle();
      expect(_codes(tester), ['501']);
      second.complete();
      await app.settle();
      first.complete();
      await app.settle();
      expect(_codes(tester), ['501']);
      expect(app.allText, isNot(contains('Khách Mẫu')));
      expect(find.text(_dayText(2)), findsOneWidget);
    });

    qaTest('lỗi về muộn của ngày cũ không xoá ngày đang xem', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.failWith[_path] = (403, 'FORBIDDEN', 'Bạn không có quyền.');
      final gate = _holdNext(server, _path);
      _reopen(app);
      await app.settle();
      server.failWith.clear();
      await _tomorrow(app);
      gate.complete();
      await app.settle();
      expect(_codes(tester), hasLength(10));
      expect(find.text('Bạn không có quyền.'), findsNothing);
    });

    qaTest('tự tải 30 giây, dưới nền thì ngừng, trở lại tải ngay; máy '
        'chủ treo thì giữ bản cũ kèm dải báo', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(server.calendars, hasLength(2));
      app.background();
      await tester.pump(const Duration(minutes: 5));
      expect(server.calendars, hasLength(2));
      final gate = _holdNext(server, _path);
      app.foreground();
      await tester.pump(const Duration(seconds: 19));
      expect(server.calendars, hasLength(3));
      await tester.pump(const Duration(seconds: 2));
      expect(_stale, findsOneWidget);
      expect(_codes(tester), hasLength(10));
      gate.complete();
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(server.calendars, hasLength(4));
      expect(_stale, findsNothing);
      _expectReadOnly(server);
    });
  });

  group('Quyền:', () {
    qaTest('thiếu money.view, máy chủ lỡ trả tiền: không lộ ở đâu cả', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney)..leakMoney = true;
      final app = await _open(tester, server);
      await _tomorrow(app);
      expect(app.allText, contains('Khách Mẫu 402'));
      _expectHidden(app, [..._moneySigns, '654321', '0900']);
      handle.dispose();
    });

    qaTest('quản lý nhóm dọn: xem lịch, đơn không phải nút, không gọi chi '
        'tiết, không thấy tiền', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _cleaningLead)..leakMoney = true;
      final app = await _open(tester, server, landing: roomsBar);
      await _tomorrow(app);
      expect(app.allText, contains('Khách Mẫu 402'));
      expect(_orderRow(402), findsNothing);
      await app.tap(find.text('Khách Mẫu 402, đơn 402'));
      expect(_bar, findsOneWidget);
      expect(server.orderDetails, isEmpty);
      final node = tester.getSemantics(find.text('Khách Mẫu 402, đơn 402'));
      expect(node.flagsCollection.isButton, isFalse);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      _expectHidden(app, _moneySigns);
      _expectReadOnly(server);
      handle.dispose();
    });

    qaTest('thiếu booking.view: không có màn, không gọi máy chủ', (
      tester,
    ) async {
      final server = _server(permissions: {permShort, permFull});
      final app = await QaApp.signedIn(tester, server);
      expect(find.text('Lịch phòng'), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      expect(server.calendars, isEmpty);
      app.expectNoReuse();
    });

    qaTest('quyền bị rút khi đang xem: 403 gỡ hết lịch, không giữ bản cũ', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      server.users.first.permissions.remove(permBooking);
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      _expectHidden(app, _guestSigns);
      expect(find.textContaining('Bạn không có quyền'), findsOneWidget);
      handle.dispose();
    });
  });

  group('Mở đơn, Back:', () {
    qaTest('Back về đúng ngày, cơ sở, bộ lọc, chỗ cuộn; rồi Thêm', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, height: 700);
      final exits = _recordExits(tester);
      await _tomorrow(app);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Một');
      await app.tap(_chip('Có khách (5)'));
      final row = find.text('Khách Mẫu 412, đơn 412');
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await app.settle();
      final place = tester.getTopLeft(row);
      final at = tester.getCenter(row);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(find.widgetWithText(AppBar, 'Đơn 412'), findsOneWidget);
      expect(server.orderDetails.single.path, '/api/orders/412');
      await _back(app);
      expect(_bar, findsOneWidget);
      expect(tester.getTopLeft(row), place);
      _reopen(app);
      await app.settle();
      expect(server.calendars.last.query, {
        'from': todayInVietnam(1),
        'days': '1',
        'facilityId': '1',
      });
      expect(tester.getTopLeft(row), place);
      await _back(app);
      expect(_moreBar, findsOneWidget);
      expect(exits, isEmpty);
      await _go(app, 'Lịch phòng');
      expect(find.text(_dayText(1)), findsOneWidget);
      expect(tester.widget<ChoiceChip>(_chip('Có khách (5)')).selected, isTrue);
      _expectReadOnly(server);
    });

    qaTest('đơn chưa xếp, Khách không đến, giờ dọn lấn sang, phòng ngoài lịch '
        'đều mở đúng đơn', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      for (final code in [413, 408, 404, 414, 401]) {
        await app.tap(_orderRow(code));
        expect(find.widgetWithText(AppBar, 'Đơn $code'), findsOneWidget);
        expect(server.orderDetails.last.path, '/api/orders/$code');
        await _back(app);
        expect(_bar, findsOneWidget);
      }
    });
  });

  group('Đăng xuất, hết phiên:', () {
    for (final name in ['đăng xuất', 'đổi người', 'hết phiên']) {
      qaTest('$name: gỡ ngay, kết quả muộn không hiện lại; '
          '${name == 'hết phiên' ? 'còn nhớ' : 'quên'} bộ lọc', (tester) async {
        final handle = tester.ensureSemantics();
        final second = _user(2, _noMoney);
        final server = _server(others: [second]);
        final app = await _open(tester, server);
        await _tomorrow(app);
        await app.tap(_chip('Có khách (5)'));
        final gate = _holdNext(server, _path);
        _reopen(app);
        await tester.pump(const Duration(milliseconds: 100));
        if (name == 'hết phiên') {
          server.revokeAllSessions();
          _reopen(app);
        } else {
          await app.tapLogout();
        }
        await app.settle();
        expect(loginButton, findsOneWidget);
        _expectHidden(app, _guestSigns);
        gate.complete();
        await app.settle();
        _expectHidden(app, _guestSigns);
        await app.logIn(name == 'đổi người' ? second : server.users.first);
        await _go(app, 'Lịch phòng');
        final kept = name == 'hết phiên';
        expect(
          server.calendars.last.query['from'],
          todayInVietnam(kept ? 1 : 0),
        );
        final all = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
        expect(all.first.selected, !kept);
        if (name == 'đổi người') _expectHidden(app, _moneySigns);
        app.expectNoReuse();
        handle.dispose();
      });
    }

    qaTest('hết phiên khi đang ở chi tiết mở từ lịch: gỡ cả hai màn', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      await app.tap(_orderRow(402));
      expect(find.widgetWithText(AppBar, 'Đơn 402'), findsOneWidget);
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      _expectHidden(app, _guestSigns);
      handle.dispose();
    });

    qaTest('access token hết hạn giữa chừng: tự làm mới, không mất lịch', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      server.expireAccessTokens();
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(_codes(tester), hasLength(10));
      expect(server.calendars.last.status, 200);
      app.expectNoReuse();
    });
  });

  group('Lỗi:', () {
    qaTest('mất mạng lần đầu: báo, thử lại được; phản hồi hỏng: không đoán', (
      tester,
    ) async {
      final server = _server()..down.add(_path);
      final app = await _open(tester, server);
      expect(find.textContaining('Máy chủ đang bận.'), findsOneWidget);
      server.down.clear();
      await app.tap(find.text('Thử lại'));
      expect(_codes(tester), hasLength(10));
      server.replyInstead[_path] = {'rooms': <Object>[]};
      await _tomorrow(app);
      expect(_codes(tester), isEmpty);
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.textContaining('Trống'), findsOneWidget); // chỉ còn chip lọc
    });
  });

  group('Trình đọc màn hình:', () {
    qaTest('mỗi đơn là một nút đọc đủ ý; khoá đọc liền ghi chú; thanh 24 giờ '
        'không đọc số trơ', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await _tomorrow(app);
      final order = tester.getSemantics(find.text('Khách Mẫu 402, đơn 402'));
      expect(order.flagsCollection.isButton, isTrue);
      expect(order.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(
        order.label,
        allOf(
          contains('Từ 14:00 đến hôm sau'),
          contains('Mới'),
          contains('654.321 đ'),
        ),
      );
      final lock = tester.getSemantics(find.text('Ghi chú khoá mẫu'));
      expect(lock.label, contains('khoá, Khách đặt'));
      final lines = app.allSemantics.split('\n');
      for (final hour in ['0', '6', '12', '18', '24']) {
        expect(lines, isNot(contains(hour)));
      }
      expect(
        tester
            .getSemantics(find.text('Cơ sở Mẫu Hai'))
            .flagsCollection
            .isHeader,
        isTrue,
      );
      handle.dispose();
    });
  });

  group('360 dp, chữ 200%:', () {
    setUpAll(loadRealFonts);

    qaTest('đọc hết lịch, không cắt chữ, không kéo ngang, ô bấm đủ lớn', (
      tester,
    ) async {
      _screen(tester, const Size(360, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _server();
      final app = await QaApp.signedIn(tester, server);
      await tester.tap(_tab('Thêm'));
      await app.settle();
      final entry = find.widgetWithText(ListTile, 'Lịch phòng');
      await tester.ensureVisible(entry);
      await app.settle();
      await app.tap(entry);
      await _tomorrow(app);
      final last = find.text('Đơn ở phòng không có trên lịch (1)');
      var seen = false;
      for (var i = 0; i < 80 && !seen; i++) {
        expectNoClippedText(tester);
        for (final row in find.byType(InkWell).evaluate()) {
          expect(row.size!.height, greaterThanOrEqualTo(48));
        }
        await tester.dragFrom(const Offset(180, 450), const Offset(0, -250));
        await app.settle();
        seen = last.hitTestable().evaluate().isNotEmpty;
      }
      expect(seen, isTrue);
      expectNoClippedText(tester);
      for (final s in tester.widgetList<Scrollable>(find.byType(Scrollable))) {
        expect(s.axisDirection, AxisDirection.down);
      }
    });
  });
}

bool _isFree(DaySlot slot) => slot is FreeSlot;
