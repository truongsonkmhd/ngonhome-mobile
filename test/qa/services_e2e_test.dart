// QA F015a: thêm, xoá dịch vụ của đơn. Chạy cả app thật với máy chủ giả chép
// ServiceLineService, StayController. Mã đơn, tên khách, số tiền đều là giả.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _full = {
  ...{permShort, permFull, permBooking, permCreate, permUpdate, permOverride},
  ...{permMoney, permContact, permCheckIn, permCheckOut, permReport},
  permService,
};

const _add = 'Thêm dịch vụ';
const _review = 'Xem lại';
const _write = 'Ghi dịch vụ';
const _back = 'Sửa lại';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _merge = 'Cộng vào dòng cũ';
const _newLine = 'Thêm dòng mới';
const _stop = 'Thôi';
const _remove = 'Xoá dòng';
const _keep = 'Không xoá';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _unclear = 'Lần gửi vừa rồi chưa rõ kết quả';
const _locked = 'Không thêm dịch vụ vào đơn này được nữa';
const _done = 'Đã thêm dịch vụ vào đơn';

const _guest = 'Khách Mẫu Kín';

/// Đang ở phòng 301, còn thiếu 300.000.
const _code = 601;

/// Mới, chưa nhận phòng.
const _new = 602;
const _completed = 603;
const _cancelled = 604;
const _noShow = 605;

/// Đang ở, quá giờ trả hai tiếng, còn thiếu 120.000.
const _late = 606;

/// Phòng chưa xếp.
const _waiting = 607;

const _water = 1;
const _noodle = 2;
const _laundry = 6;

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

Map<String, Object?> _item(
  int id,
  String name,
  String category,
  int price, {
  bool active = true,
}) => {
  ...QaServer.serviceItem(id, name, category, active: active),
  'unitPrice': price,
};

QaServer _server({Set<String> permissions = _full}) =>
    QaServer(users: [_user(1, permissions), _user(2, _full)])
      ..backend = QaBackend.current
      ..rooms = [
        QaRoom(11, '301', 'CLEAN', price: 700000),
        QaRoom(12, '302', 'CLEAN', price: 800000),
        QaRoom(13, '303', 'CLEAN', price: 500000),
        QaRoom(14, '304', 'CLEAN', price: 500000),
      ]
      ..serviceItems = [
        _item(_water, 'Nước suối', 'DRINK', 10000),
        _item(_noodle, 'Mì tôm', 'FOOD', 15000),
        _item(3, 'Bánh đã ngưng', 'FOOD', 9000, active: false),
        _item(4, 'Phụ thu giờ', 'EXTRA_HOUR', 50000),
        _item(5, 'Kê giường', 'EXTRA_GUEST', 90000),
        _item(_laundry, 'Giặt đồ', 'OTHER', 40000),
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
        QaBooking(
          _waiting,
          13,
          unassigned: true,
          checkIn: _at('14:00', 1),
          checkOut: _at('12:00', 2),
          guestName: 'Khách Mẫu Chờ',
          roomCharge: 500000,
          balance: 500000,
        ),
      ];

/// Dòng ghi hôm nay, do máy khác ghi.
QaLine _line(
  int id,
  int itemId,
  String name,
  int quantity,
  int price, {
  String by = 'user:letan.2',
  String? note,
  int addDays = 0,
}) => QaLine(
  id,
  name,
  quantity,
  price,
  itemId: itemId,
  serviceDate: todayInVietnam(addDays),
  createdBy: by,
  createdAt: DateTime.now().toUtc().subtract(const Duration(minutes: 9)),
  note: note,
);

/// Đặt sẵn [lines], Còn lại tính cả các dòng này.
void _seed(QaServer server, List<QaLine> lines, [int code = _code]) {
  final b = server.booking(code);
  b
    ..lines = lines
    ..balance += lines
        .where((l) => !l.deleted)
        .fold(0, (sum, l) => sum + l.quantity * l.unitPrice);
}

String _path([int code = _code]) => '/api/orders/$code/service-lines';

/// Lễ tân thứ hai ghi [quantity] món từ máy của họ.
void _addByOther(
  QaServer server,
  int itemId,
  int quantity, {
  String? how,
  int code = _code,
}) {
  final (status, json) = server.act(
    server.users.last,
    'POST',
    _path(code),
    body: {
      'lines': [
        {'serviceItemId': itemId, 'quantity': quantity, 'onExisting': ?how},
      ],
    },
  );
  expect(status, 201, reason: '$json');
}

void _deleteByOther(QaServer server, int lineId) {
  final (status, json) = server.act(
    server.users.last,
    'DELETE',
    '${_path()}/$lineId',
    query: {'reason': 'Máy khác xoá'},
  );
  expect(status, 200, reason: '$json');
}

/// (tên, số lượng, đơn giá) của các dòng còn tính tiền.
List<(String, int, int)> _live(QaServer server, [int code = _code]) => [
  for (final l in server.booking(code).lines)
    if (!l.deleted) (l.name, l.quantity, l.unitPrice),
];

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
final _reason = find.descendant(of: _dialog, matching: find.byType(TextField));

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

Future<QaApp> _openDetail(
  WidgetTester tester,
  QaServer server, [
  int code = _code,
]) async {
  _screen(tester, const Size(800, 4000));
  final app = await QaApp.signedIn(tester, server);
  await _go(app, 'Đặt phòng');
  await _tapOrder(app, code);
  expect(_bar('Đơn $code'), findsOneWidget);
  return app;
}

/// Màn thêm dịch vụ của đơn [code] đang mở.
Future<QaApp> _openForm(
  WidgetTester tester,
  QaServer server, [
  int code = _code,
]) async {
  final app = await _openDetail(tester, server, code);
  await _press(app, _add);
  expect(_bar('Dịch vụ đơn $code'), findsOneWidget);
  return app;
}

/// Nút cùng tên có ở cả màn lẫn hộp thì bấm nút của hộp.
Future<void> _press(QaApp app, String label) async {
  final target = _button(label).last;
  await app.tester.ensureVisible(target);
  await app.settle();
  await app.tap(target);
}

Future<void> _plus(QaApp app, String name, [int times = 1]) async {
  final target = find.byTooltip('Thêm $name');
  await app.tester.ensureVisible(target);
  await app.settle();
  for (var i = 0; i < times; i++) {
    await app.tester.tap(target);
    await app.tester.pump();
  }
  await app.settle();
}

/// Đã chọn [quantity] Nước suối, hộp xem lại đang mở.
Future<QaApp> _reviewing(
  WidgetTester tester,
  QaServer server, {
  int quantity = 2,
}) async {
  final app = await _openForm(tester, server);
  await _plus(app, 'Nước suối', quantity);
  await _press(app, _review);
  expect(_button(_write), findsOneWidget);
  return app;
}

/// Hộp xoá dòng có số thứ tự [index] đang mở, đã gõ [reason].
Future<void> _startDelete(
  QaApp app, {
  int index = 0,
  String reason = 'Ghi nhầm',
}) async {
  final target = _button(_remove).at(index);
  await app.tester.ensureVisible(target);
  await app.settle();
  await app.tap(target);
  expect(_dialog, findsOneWidget);
  await app.tester.enterText(_reason, reason);
  await app.tester.pump();
}

Future<void> _goBack(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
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

bool _isWrite(QaCall c) => c.path.contains('/service-lines');

/// Giữ câu trả lời của lệnh thêm, xoá dịch vụ kế tiếp.
Completer<void> _holdWrite(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || !_isWrite(c)) return null;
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
void _expectAdded([int code = _code]) {
  expect(_dialog, findsNothing);
  expect(_bar('Đơn $code'), findsOneWidget);
  _expectText('$_done $code');
}

/// Mọi lần gửi cùng khoá, cùng thân.
void _expectSameSends(QaServer server, int sends) {
  final sent = server.lineCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((c) => c.key).toSet(), hasLength(1));
  expect(sent.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect(sent.map((c) => '${c.raw}${c.query}').toSet(), hasLength(1));
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}|\d\d\.000'),
  RegExp('10000|15000|40000|300000|700000|20000'),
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

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    (int, Map<String, Object?>) add(
      List<Object?> lines, {
      int code = _code,
      String? key,
    }) {
      final (status, json) = server.act(
        user,
        'POST',
        _path(code),
        body: {'lines': lines},
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Map<String, Object?>) remove(
      int lineId, {
      String? reason = 'Nhầm',
      int code = _code,
      String? key,
    }) {
      final (status, json) = server.act(
        user,
        'DELETE',
        '${_path(code)}/$lineId',
        query: {'reason': ?reason},
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    Map<String, Object?> line(
      int id, [
      int quantity = 1,
      Map<String, Object?> more = const {},
    ]) => {'serviceItemId': id, 'quantity': quantity, ...more};
    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    test('thân, quyền, khoá, đơn, dịch vụ', () {
      for (final bad in <List<Object?>>[
        [],
        List.filled(51, line(_water)),
        [null],
        ['x'],
        [line(0)],
        [line(_water, 0)],
        [line(_water, 1001)],
        [
          line(_water, 1, {'unitPrice': -1}),
        ],
        [
          line(_water, 1, {'unitPrice': 1000000001}),
        ],
        [
          line(_water, 1, {'note': 'x' * 501}),
        ],
        [
          line(_water, 1, {'onExisting': 'ADD'}),
        ],
        [
          line(_water, 1, {'serviceDate': '25/12/2026'}),
        ],
      ]) {
        expect(add(bad).$1, 400, reason: '$bad');
      }
      expect(codeOf(add([line(_water)], key: 'ngan')), (
        400,
        'IDEMPOTENCY_KEY_INVALID',
      ));
      expect(codeOf(add([line(_water)], code: 999)), (404, 'NOT_FOUND'));
      expect(codeOf(add([line(99)])), (404, 'NOT_FOUND'));
      expect(codeOf(add([line(3)])), (422, 'INVALID'));
      for (final code in [_completed, _cancelled, _noShow]) {
        expect(codeOf(add([line(_water)], code: code)), (409, 'ORDER_CLOSED'));
      }
      user.permissions.remove(permService);
      expect(codeOf(add([line(_water)])), (403, 'FORBIDDEN'));
      expect(codeOf(remove(1)), (403, 'FORBIDDEN'));
      expect(server.lineWrites, isEmpty);
      expect(server.notifications, isEmpty);
    });

    test('một dòng hỏng thì cả lệnh không ghi; trùng có details; MERGE cần '
        'cùng giá, tổng tới 1000', () {
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000, note: 'Cũ')]);
      final clash = add([line(_noodle), line(_water, 2)]);
      expect(codeOf(clash), (409, 'SERVICE_LINE_EXISTS'));
      expect(clash.$2['details'], {
        'lineId': 1,
        'serviceItemId': _water,
        'quantity': 3,
        'unitPrice': 10000,
      });
      expect(clash.$2['message'], contains('3 × 10.000 đồng'));
      Map<String, Object?> merge(int n, [int price = 10000]) =>
          line(_water, n, {'unitPrice': price, 'onExisting': 'MERGE'});
      expect(codeOf(add([line(_noodle), merge(1, 11000)])), (422, 'INVALID'));
      expect(codeOf(add([line(_noodle), merge(998)])), (422, 'INVALID'));
      expect(_live(server), [('Nước suối', 3, 10000)]);
      expect(server.booking(_code).balance, 330000);
      expect(server.notifications, isEmpty);

      final (status, reply) = add([merge(2)]);
      expect(status, 201);
      final row = (reply['lines']! as List).single as Map;
      expect((row['quantity'], row['note'], row['reason']), (5, null, null));
      expect(row['createdBy'], 'user:letan.1');
      expect(row['serviceDate'], todayInVietnam());
      expect((reply['balance']! as Map)['balance'], 350000);
      final old = server.booking(_code).lines.first;
      expect(
        (old.deleted, old.deleteReason),
        (true, 'Gộp số lượng vào dòng mới'),
      );
      // Thông báo mang phần vừa thêm
      final notice = server.notifications.single;
      expect((notice.type, notice.amount), ('SERVICE_USED', 20000));
      expect(notice.detail['mergedQuantity'], '5');
      // Thêm không tăng phiên bản của đơn
      expect(server.booking(_code).version, 1);
    });

    test('trùng: dòng ngày khác, đã xoá, phí thêm giờ không tính; không gửi '
        'giá thì theo danh mục', () {
      _seed(server, [
        _line(1, _water, 'Nước suối', 1, 9000, addDays: -1),
        QaLine(
          2,
          'Nước suối',
          1,
          9000,
          itemId: _water,
          serviceDate: todayInVietnam(),
          extraFrom: _at('12:00'),
          extraTo: _at('13:00'),
        ),
        QaLine(
          3,
          'Nước suối',
          1,
          9000,
          itemId: _water,
          serviceDate: todayInVietnam(),
          deleted: true,
        ),
      ]);
      expect(add([line(_water)]).$1, 201);
      expect(_live(server).last, ('Nước suối', 1, 10000));
      // Trùng ngay trong một lệnh
      expect(codeOf(add([line(_noodle), line(_noodle)])), (
        409,
        'SERVICE_LINE_EXISTS',
      ));
    });

    test('khoá: gửi lại cùng thân thì trả bản cũ, khác thân thì 422; lệnh bị '
        'từ chối không giữ khoá', () {
      const key = 'khoa-mau-0001';
      expect(codeOf(add([line(3)], key: key)), (422, 'INVALID'));
      final first = add([line(_water)], key: key);
      expect(first.$1, 201);
      expect('${add([line(_water)], key: key)}', '$first');
      expect(codeOf(add([line(_water, 2)], key: key)), (
        422,
        'IDEMPOTENCY_KEY_REUSED',
      ));
      expect(_live(server), hasLength(1));
    });

    test('xoá: lý do bắt buộc và không trả ra; xoá lần hai, đơn đóng', () {
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      for (final reason in [null, '', '  ']) {
        expect(codeOf(remove(1, reason: reason)), (422, 'INVALID'));
      }
      expect(codeOf(remove(1, code: _new)), (404, 'NOT_FOUND'));
      final (status, reply) = remove(1, reason: ' Lý do kín ');
      expect(status, 200);
      final row = (reply['lines']! as List).single as Map;
      expect((row['deleted'], row['reason']), (true, null));
      expect('$reply', isNot(contains('Lý do kín')));
      expect(server.booking(_code).lines.single.deleteReason, 'Lý do kín');
      expect(server.booking(_code).balance, 300000);
      server.booking(_code).status = 'COMPLETED';
      expect(remove(1, reason: null).$1, 200);
      expect(server.lineWrites, hasLength(1));
      _seed(server, [_line(2, _water, 'Nước suối', 1, 10000)], _completed);
      expect(codeOf(remove(2, code: _completed)), (409, 'ORDER_CLOSED'));
    });

    test('thiếu money.view: ghi được nhưng không trả dòng, số dư', () {
      user.permissions.remove(permMoney);
      const empty = {'lines': <Object>[], 'balance': null};
      expect('${add([line(_water)])}', '${(201, empty)}');
      final id = server.booking(_code).lines.single.id;
      expect('${remove(id)}', '${(200, empty)}');
      expect(server.lineWrites, hasLength(2));
    });
  });

  group('T1. Nút theo quyền và trạng thái:', () {
    for (final (code, shown) in [
      (_code, true),
      (_new, true),
      (_waiting, true),
      (_late, true),
      (_completed, false),
      (_cancelled, false),
      (_noShow, false),
    ]) {
      qaTest('đơn $code: ${shown ? 'có' : 'không'} nút thêm, xoá', (
        tester,
      ) async {
        final server = _server();
        _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)], code);
        await _openDetail(tester, server, code);
        final count = shown ? findsOneWidget : findsNothing;
        expect(_button(_add), count);
        expect(_button(_remove), count);
        _expectText('Nước suối × 2');
      });
    }

    for (final missing in [permService, permMoney]) {
      qaTest('thiếu $missing: không nút', (tester) async {
        final server = _server(permissions: _full.difference({missing}));
        _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
        await _openDetail(tester, server);
        expect(_button(_add), findsNothing);
        expect(_button(_remove), findsNothing);
      });
    }

    for (final leak in [false, true]) {
      qaTest('thiếu money.view${leak ? ', máy chủ lỡ trả tiền' : ''}: không '
          'thấy số tiền nào của dịch vụ', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server(permissions: _full.difference({permMoney}))
          ..leakMoney = leak;
        _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
        final app = await _openDetail(tester, server);
        _expectNo(app, _moneySigns);
        expect(server.lineCalls, isEmpty);
        expect(server.to('/api/service-items'), isEmpty);
        handle.dispose();
      });
    }

    qaTest('phí thêm giờ: không nút xoá, nói vì sao', (tester) async {
      final server = _server();
      _seed(server, [
        QaLine(
          1,
          'Phụ thu giờ',
          2,
          50000,
          itemId: 4,
          reason: 'Khách ở thêm',
          serviceDate: todayInVietnam(),
          extraFrom: _at('12:00'),
          extraTo: _at('14:00'),
        ),
        _line(2, _water, 'Nước suối', 2, 10000),
      ]);
      await _openDetail(tester, server);
      expect(_button(_remove), findsOneWidget);
      _expectText('bỏ thì làm trên web');
    });

    // Máy chủ trả `reason` là lý do THÊM GIỜ; lý do xoá không trả ra
    qaTest('phí thêm giờ đã xoá trên web: không gọi lý do thêm giờ là lý '
        'do xoá', (tester) async {
      final server = _server();
      _seed(server, [
        QaLine(
          1,
          'Phụ thu giờ',
          2,
          50000,
          itemId: 4,
          reason: 'Khách ở thêm',
          deleted: true,
          deleteReason: 'Miễn phí cho khách',
          serviceDate: todayInVietnam(),
          extraFrom: _at('12:00'),
          extraTo: _at('14:00'),
        ),
      ]);
      await _openDetail(tester, server);
      _expectText('Đã xoá, không tính tiền');
      expect(
        find.textContaining('không tính tiền. Lý do: Khách ở thêm'),
        findsNothing,
      );
      _expectText('Lý do thêm giờ: Khách ở thêm');
    });
  });

  group('Mở từ mọi nơi vào chi tiết đơn:', () {
    Future<void> writeOne(QaApp app, int code) async {
      expect(_bar('Đơn $code'), findsOneWidget);
      await _press(app, _add);
      await _plus(app, 'Giặt đồ');
      await _press(app, _review);
      await _press(app, _write);
      _expectAdded(code);
      expect(_live(app.server, code), [('Giặt đồ', 1, 40000)]);
      expect(_button(_remove), findsOneWidget);
    }

    for (final (origin, code) in [
      ('Đặt phòng', _code),
      ('Đơn quá giờ', _late),
      ('Lịch phòng', _code),
      ('Khách lưu trú', _code),
    ]) {
      qaTest(origin, (tester) async {
        _screen(tester, const Size(800, 4000));
        final app = await QaApp.signedIn(tester, _server());
        await _go(app, origin);
        await _tapOrder(app, code);
        await writeOne(app, code);
      });
    }

    qaTest('Khách hàng, lịch sử đặt', (tester) async {
      _screen(tester, const Size(800, 4000));
      final app = await QaApp.signedIn(tester, _server());
      await _go(app, 'Khách hàng');
      await app.tap(find.text(_guest));
      await _tapOrder(app, _code);
      await writeOne(app, _code);
    });

    qaTest('Báo cáo, đơn còn nợ', (tester) async {
      _screen(tester, const Size(800, 9000));
      final app = await QaApp.signedIn(tester, _server());
      await _go(app, 'Báo cáo');
      await app.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
      await app.tap(find.widgetWithText(ChoiceChip, '7 ngày qua'));
      await _tapOrder(app, _late);
      await writeOne(app, _late);
    });

    qaTest('Thông báo dịch vụ', (tester) async {
      _screen(tester, const Size(800, 4000));
      final server = _server();
      _addByOther(server, _water, 1, code: _new);
      server.booking(_new)
        ..lines = []
        ..balance = 800000;
      final app = await QaApp.signedIn(tester, server);
      await _go(app, 'Thông báo');
      await app.tap(find.textContaining('ghi thêm dịch vụ').first);
      await _press(app, 'Mở đơn');
      await writeOne(app, _new);
    });

    qaTest('đơn vừa tạo từ Tìm phòng', (tester) async {
      _screen(tester, const Size(800, 4000));
      final app = await QaApp.signedIn(tester, _server());
      await _go(app, 'Tìm phòng');
      for (var i = 0; i < 2; i++) {
        await app.tap(find.text('Chọn ngày và giờ').first);
        await app.tap(find.text('OK'));
        await app.tap(find.text('OK'));
      }
      await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
      await _press(app, 'Đặt phòng 302');
      await tester.enterText(
        find.widgetWithText(TextField, 'Tên khách'),
        'Khách Mẫu Tạo',
      );
      await app.tap(find.byType(DropdownButton<int>));
      await app.tap(find.text('Nguồn mẫu').last);
      await _press(app, _review);
      await _press(app, 'Tạo đơn');
      final code = app.server.createWrites.single.code;
      await writeOne(app, code);
    });
  });

  group('T2, T3. Ghi:', () {
    qaTest('nhiều dịch vụ: một lệnh, một khoá, số gửi là số trong hộp', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      expect(find.text('Bánh đã ngưng'), findsNothing);
      expect(find.text('Phụ thu giờ'), findsNothing);
      await _plus(app, 'Nước suối', 3);
      await _plus(app, 'Mì tôm', 2);
      await _plus(app, 'Kê giường');
      await app.tap(find.byTooltip('Bớt Nước suối'));
      _expectText('3 dịch vụ, tổng 140.000 đ');
      await _press(app, _review);
      _expectDialog([
        'Nước suối: 2 × 10.000 đ = 20.000 đ',
        'Mì tôm: 2 × 15.000 đ = 30.000 đ',
        'Kê giường: 1 × 90.000 đ = 90.000 đ',
        'Tổng thêm 140.000 đ',
        'Còn lại sau khi lưu 440.000 đ',
        _guest,
        '301',
      ]);
      await _press(app, _write);
      _expectAdded();
      final call = server.addLineCalls.single;
      expect(call.path, _path());
      expect(call.body, {
        'lines': [
          {'serviceItemId': _water, 'quantity': 2, 'unitPrice': 10000},
          {'serviceItemId': _noodle, 'quantity': 2, 'unitPrice': 15000},
          {'serviceItemId': 5, 'quantity': 1, 'unitPrice': 90000},
        ],
      });
      _expectSameSends(server, 1);
      expect(server.booking(_code).balance, 440000);
      expect(find.textContaining('440.000 đ'), findsWidgets);
      _expectText('Nước suối × 2');
      expect(
        {for (final l in server.booking(_code).lines) l.serviceDate},
        {todayInVietnam()},
      );
    });

    qaTest('Sửa lại rồi ghi: chỉ một lệnh, đúng số sau cùng', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      await _press(app, _back);
      expect(server.lineCalls, isEmpty);
      await _plus(app, 'Nước suối');
      await _press(app, _review);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 3, 10000)]);
      _expectSameSends(server, 1);
    });

    qaTest('bấm đúp Xem lại, bấm đúp Ghi dịch vụ, Back khi đang gửi: một hộp, '
        'một lệnh', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      final review = tester.getCenter(_button(_review));
      await tester.tapAt(review);
      await tester.tapAt(review);
      await app.settle();
      expect(_dialog, findsOneWidget);
      final gate = _holdWrite(server);
      final write = tester.getCenter(_button(_write));
      await tester.tapAt(write);
      await tester.tapAt(write);
      await tester.pump();
      await tester.tapAt(write);
      await app.settle();
      await _goBack(app);
      expect(_dialog, findsOneWidget);
      gate.complete();
      await app.settle();
      _expectAdded();
      _expectSameSends(server, 1);
      expect(_live(server), hasLength(1));
    });

    qaTest('không đọc lại được đơn, quyền hay danh mục: nói, không mở hộp, '
        'bấm lại được', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      for (final path in [
        '/api/orders/$_code',
        '/api/auth/me',
        '/api/service-items',
      ]) {
        server.down.add(path);
        await _press(app, _review);
        expect(_dialog, findsNothing, reason: path);
        _expectText('Chưa tải lại được');
        server.down.clear();
      }
      expect(server.lineCalls, isEmpty);
      await _press(app, _review);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 2, 10000)]);
    });

    qaTest('Còn lại đổi vì có người thu tiền trước khi xem lại: hộp tính theo '
        'số mới', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      server.collect(_code, 100000);
      await _press(app, _review);
      _expectDialog(['Còn lại sau khi lưu 220.000 đ']);
      // Thu thêm khi hộp đang mở: số trong hộp đã cũ
      server.collect(_code, 100000);
      await _reopen(app);
      expect(_dialog, findsNothing);
      _expectText('Đơn vừa thay đổi');
      expect(server.lineCalls, isEmpty);
    });

    qaTest('bấm đúp nút Thêm dịch vụ: một màn', (tester) async {
      final app = await _openDetail(tester, _server());
      final at = tester.getCenter(_button(_add));
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      await _goBack(app);
      expect(_bar('Đơn $_code'), findsOneWidget);
    });

    qaTest('số lượng dừng ở 1000', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 999, 10000)]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      expect(_button(_merge), findsNothing);
      _expectDialog(['quá 1000']);
      await _press(app, _stop);
      await app.tap(find.byTooltip('Bớt Nước suối'));
      await _press(app, _review);
      await _press(app, _merge);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 1000, 10000)]);
    });
  });

  group('T8. Giá đổi, ngừng bán:', () {
    void price(QaServer server, int value) =>
        server.serviceItems[0] = _item(_water, 'Nước suối', 'DRINK', value);
    void stopSelling(QaServer server) => server.serviceItems[0] = _item(
      _water,
      'Nước suối',
      'DRINK',
      10000,
      active: false,
    );

    qaTest('giá đổi trước khi xem lại: dừng, hiện giá mới, bấm lại mới ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      price(server, 12000);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('từ 10.000 đ thành 12.000 đ');
      expect(server.lineCalls, isEmpty);
      await _press(app, _review);
      _expectDialog(['2 × 12.000 đ = 24.000 đ']);
      await _press(app, _write);
      expect(_live(server), [('Nước suối', 2, 12000)]);
    });

    qaTest('giá đổi khi hộp đang mở, app ẩn rồi hiện: gỡ hộp, không gửi', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      price(server, 12000);
      await _reopen(app);
      expect(_dialog, findsNothing);
      _expectText('từ 10.000 đ thành 12.000 đ');
      expect(server.lineCalls, isEmpty);
    });

    qaTest('giá đổi ngay lúc gửi: ghi đúng giá người bấm đã thấy', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforeServiceWrite = () => price(server, 12000);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 2, 10000)]);
      expect(server.booking(_code).balance, 320000);
    });

    qaTest('ngừng bán trước khi xem lại: bỏ chọn, món khác còn', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _plus(app, 'Mì tôm');
      stopSelling(server);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText('Nước suối đã ngừng bán');
      await _press(app, _review);
      await _press(app, _write);
      expect(_live(server), [('Mì tôm', 1, 15000)]);
    });

    qaTest('ngừng bán ngay lúc gửi, giữa nhiều dòng: không dòng nào được ghi, '
        'đóng ra thì danh mục đã mới', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _plus(app, 'Mì tôm');
      await _press(app, _review);
      server.beforeServiceWrite = () => stopSelling(server);
      await _press(app, _write);
      _expectDialog(['Máy chủ không nhận lệnh này']);
      expect(_button(_resend), findsNothing);
      await _press(app, _close);
      expect(_live(server), isEmpty);
      _expectText('Nước suối đã ngừng bán');
      await _press(app, _review);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Mì tôm', 1, 15000)]);
      expect(server.addLineCalls.map((c) => c.key).toSet(), hasLength(2));
    });
  });

  group('T8. Đã có dịch vụ cùng ngày:', () {
    qaTest('cộng: gửi MERGE, ghi chú cũ còn, một dòng', (tester) async {
      final server = _server();
      _seed(server, [
        _line(1, _water, 'Nước suối', 3, 10000, note: 'Để tủ lạnh'),
      ]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      _expectDialog(['3 × 10.000 đ', 'letan.2', 'Để tủ lạnh', 'ghi hộ']);
      await _press(app, _merge);
      _expectDialog(['từ 3 thành 5', 'Còn lại sau khi lưu 350.000 đ']);
      await _press(app, _write);
      _expectAdded();
      expect(server.addLineCalls.single.body['lines'], [
        {
          'serviceItemId': _water,
          'quantity': 2,
          'unitPrice': 10000,
          'note': 'Để tủ lạnh',
          'onExisting': 'MERGE',
        },
      ]);
      expect(_live(server), [('Nước suối', 5, 10000)]);
      expect(server.booking(_code).lines.last.note, 'Để tủ lạnh');
      expect(server.booking(_code).balance, 350000);
    });

    qaTest('dòng mới: dòng cũ giữ nguyên, không chép ghi chú', (tester) async {
      final server = _server();
      _seed(server, [
        _line(1, _water, 'Nước suối', 3, 10000, note: 'Để tủ lạnh'),
      ]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      await _press(app, _newLine);
      _expectDialog(['dòng cũ 3 giữ nguyên']);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 3, 10000), ('Nước suối', 2, 10000)]);
      expect(server.booking(_code).lines.last.note, isNull);
    });

    qaTest('Thôi, hoặc Back: không gửi, còn nguyên phần đang chọn', (
      tester,
    ) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      await _press(app, _stop);
      _expectText('1 dịch vụ, tổng 20.000 đ');
      await _press(app, _review);
      await _goBack(app);
      expect(_dialog, findsNothing);
      _expectText('1 dịch vụ, tổng 20.000 đ');
      expect(server.lineCalls, isEmpty);
    });

    qaTest('hai dòng cũ cùng ngày: hỏi và cộng vào dòng sau cùng, như máy '
        'chủ', (tester) async {
      final server = _server();
      _seed(server, [
        _line(1, _water, 'Nước suối', 3, 10000, note: 'Dòng đầu'),
        _line(2, _water, 'Nước suối', 7, 10000, note: 'Dòng sau'),
      ]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối');
      await _press(app, _review);
      _expectDialog(['7 × 10.000 đ', 'Dòng sau']);
      await _press(app, _merge);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 3, 10000), ('Nước suối', 8, 10000)]);
      expect(server.booking(_code).lines.last.note, 'Dòng sau');
    });

    qaTest('máy chủ đã sang ngày mới, đồng hồ máy còn hôm qua: máy chủ báo '
        'trùng thì vẫn hỏi và cộng được', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000, addDays: 1)]);
      final app = await _reviewing(tester, server);
      server.wallClock = () => DateTime.now().add(const Duration(days: 1));
      await _press(app, _write);
      _expectDialog(['Đơn đã có Nước suối', '3 × 10.000 đ']);
      await _press(app, _merge);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), [('Nước suối', 5, 10000)]);
    });

    qaTest('cũ khác giá: không cho cộng', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 8000)]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối');
      await _press(app, _review);
      expect(_button(_merge), findsNothing);
      _expectDialog(['khác đơn giá']);
    });

    qaTest('hôm qua có, hôm nay chưa: không hỏi', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000, addDays: -1)]);
      final app = await _reviewing(tester, server);
      await _press(app, _write);
      _expectAdded();
      expect(_live(server), hasLength(2));
    });

    qaTest('T5. người khác ghi ngay lúc gửi, một dòng trùng giữa nhiều dòng: '
        'không dòng nào được ghi, hỏi đúng dòng đó, gửi lại cả lệnh', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _plus(app, 'Mì tôm');
      await _plus(app, 'Giặt đồ');
      await _press(app, _review);
      server.beforeServiceWrite = () => _addByOther(server, _noodle, 4);
      await _press(app, _write);
      expect(_live(server), [('Mì tôm', 4, 15000)]);
      _expectDialog(['Đơn đã có Mì tôm', '4 × 15.000 đ', 'letan.2']);
      await _press(app, _merge);
      _expectDialog(['từ 4 thành 5', 'Còn lại sau khi lưu 435.000 đ']);
      await _press(app, _write);
      _expectAdded();
      expect(server.addLineCalls.map((c) => c.key).toSet(), hasLength(2));
      expect(_live(server).toSet(), {
        ('Nước suối', 2, 10000),
        ('Mì tôm', 5, 15000),
        ('Giặt đồ', 1, 40000),
      });
      expect(server.booking(_code).balance, 435000);
    });

    qaTest('người khác cộng thêm khi hộp cộng đang mở: không gửi số cũ', (
      tester,
    ) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      await _press(app, _merge);
      _addByOther(server, _water, 1, how: 'MERGE');
      await _press(app, _write);
      expect(server.addLineCalls, isEmpty);
      expect(_dialog, findsNothing);
      _expectText('Đơn vừa thay đổi');
      expect(_live(server), [('Nước suối', 4, 10000)]);
      await _press(app, _review);
      await _press(app, _merge);
      await _press(app, _write);
      expect(_live(server), [('Nước suối', 6, 10000)]);
    });

    // Số dư không đổi, chỉ các dòng đổi
    qaTest('dòng cũ bị thay bằng món khác cùng số tiền khi hộp đang mở, app ẩn '
        'rồi hiện: gỡ hộp', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      await _press(app, _merge);
      _deleteByOther(server, 1);
      _addByOther(server, _noodle, 2);
      expect(server.booking(_code).balance, 330000);
      await _reopen(app);
      expect(_dialog, findsNothing);
      _expectText('Đơn vừa thay đổi');
      expect(server.addLineCalls, isEmpty);
    });

    qaTest('dòng cũ bị xoá khi hộp cộng đang mở: không gửi', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await _press(app, _review);
      await _press(app, _merge);
      _deleteByOther(server, 1);
      await _press(app, _write);
      expect(server.addLineCalls, isEmpty);
      expect(_live(server), isEmpty);
      _expectText('Đơn vừa thay đổi');
    });
  });

  group('T4. Chưa rõ kết quả:', () {
    for (final wrote in [true, false]) {
      final how = wrote ? 'đã ghi, mất câu trả lời' : 'chưa tới máy chủ';
      void lose(QaServer server) => wrote
          ? server.loseReplyOnce.add(_path())
          : server.dropRequestOnce.add(_path());

      qaTest('$how: Gửi lại trong hộp', (tester) async {
        final server = _server();
        final app = await _reviewing(tester, server);
        lose(server);
        await _press(app, _write);
        _expectDialog([_uncertain]);
        await _press(app, _resend);
        _expectAdded();
        _expectSameSends(server, 2);
        expect(_live(server), [('Nước suối', 2, 10000)]);
        expect(server.booking(_code).balance, 320000);
      });

      qaTest('$how: đóng hộp, nội dung bị khoá, gửi lại cùng khoá', (
        tester,
      ) async {
        final server = _server();
        final app = await _reviewing(tester, server);
        lose(server);
        await _press(app, _write);
        await _press(app, _close);
        _expectText(_unclear);
        expect(find.byTooltip('Thêm Nước suối'), findsNothing);
        // Giá đổi sau đó không được làm đổi lệnh đang chờ
        server.serviceItems[0] = _item(_water, 'Nước suối', 'DRINK', 12000);
        await _reopen(app);
        await _press(app, _resend);
        _expectDialog(['Đây là lần gửi trước', '2 × 10.000 đ']);
        expect(_inDialog('Còn lại sau khi lưu'), findsNothing);
        await _press(app, _resend);
        _expectAdded();
        _expectSameSends(server, 2);
        expect(_live(server), [('Nước suối', 2, 10000)]);
      });
    }

    qaTest('đã ghi, rời màn, vào lại thêm nội dung khác có cùng món: hỏi, nói '
        'có thể là lần gửi trước', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      await _press(app, _close);
      await _goBack(app);
      _expectDialog(['có thể đã được ghi']);
      await _press(app, 'Ở lại');
      expect(_bar('Dịch vụ đơn $_code'), findsOneWidget);
      await _goBack(app);
      await app.tap(find.descendant(of: _dialog, matching: _button('Bỏ')));
      expect(_bar('Đơn $_code'), findsOneWidget);
      // Chi tiết đơn đã có dòng vừa ghi
      _expectText('Nước suối × 2');
      await _press(app, _add);
      await _plus(app, 'Nước suối', 2);
      await _plus(app, 'Mì tôm');
      await _press(app, _review);
      _expectDialog(['Ghi bởi bạn', 'chính là lần đó']);
      await _press(app, _stop);
      expect(server.addLineCalls, hasLength(1));
      expect(_live(server), hasLength(1));
    });

    qaTest('chưa ghi, rồi người khác ghi món đó: gửi lại bị trùng thì hỏi', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.dropRequestOnce.add(_path());
      await _press(app, _write);
      await _press(app, _close);
      _addByOther(server, _water, 7);
      await _press(app, _resend);
      await _press(app, _resend);
      _expectDialog(['Đơn đã có Nước suối', '7 × 10.000 đ']);
      await _press(app, _stop);
      expect(_live(server), [('Nước suối', 7, 10000)]);
      // Đã rõ là chưa ghi: sửa tiếp được
      expect(find.byTooltip('Thêm Nước suối'), findsOneWidget);
    });

    for (final refusal in [
      QaRefusal.busy,
      QaRefusal.inProgress,
      QaRefusal.internal,
    ]) {
      qaTest('${refusal.name}: gửi lại cùng khoá', (tester) async {
        final server = _server();
        final app = await _reviewing(tester, server);
        server.refuseWriteOnce = refusal;
        await _press(app, _write);
        await _press(app, _resend);
        _expectAdded();
        _expectSameSends(server, 2);
        expect(_live(server), hasLength(1));
      });
    }

    qaTest('access token hết hạn lúc gửi: làm mới rồi gửi lại cùng khoá', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.expireAccessTokens();
      await _press(app, _write);
      _expectAdded();
      _expectSameSends(server, 2);
      expect(_live(server), hasLength(1));
      app.expectNoReuse();
    });
  });

  group('T10. Đơn vừa đóng:', () {
    qaTest('trả phòng khi đang chọn: không mở hộp, khoá màn', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối');
      server.checkOut(_code);
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectText(_locked);
      expect(server.lineCalls, isEmpty);
    });

    qaTest('trả phòng ngay lúc gửi: không ghi, đóng thì khoá màn', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforeServiceWrite = () => server.checkOut(_code);
      await _press(app, _write);
      _expectDialog(['đã hoàn thành']);
      expect(_button(_resend), findsNothing);
      await _press(app, _close);
      _expectText(_locked);
      expect(_live(server), isEmpty);
      await _goBack(app);
      expect(_button(_add), findsNothing);
    });

    qaTest('đã ghi nhưng mất câu trả lời, rồi đơn trả phòng: nói có thể đã '
        'ghi', (tester) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.loseReplyOnce.add(_path());
      await _press(app, _write);
      server.checkOut(_code);
      await _press(app, _close);
      _expectText(_locked);
      _expectText('có thể đã được ghi');
      await _goBack(app);
      _expectText('Nước suối × 2');
    });

    qaTest('trả phòng khi hộp xoá đang mở: không xoá', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
      final app = await _openDetail(tester, server);
      await _startDelete(app);
      server.beforeServiceWrite = () => server.checkOut(_code);
      await _press(app, _remove);
      _expectDialog(['đã hoàn thành']);
      await _press(app, _close);
      expect(_live(server), hasLength(1));
      expect(_button(_remove), findsNothing);
    });
  });

  group('T13. Quyền và phiên đổi giữa chừng:', () {
    for (final permission in [permService, permMoney]) {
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
        expect(server.lineCalls, isEmpty);
        handle.dispose();
      });

      qaTest('mất $permission khi hộp hỏi trùng đang mở', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
        final app = await _openForm(tester, server);
        await _plus(app, 'Nước suối');
        await _press(app, _review);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        if (permission == permMoney) _expectNo(app, _moneySigns);
        expect(server.lineCalls, isEmpty);
        handle.dispose();
      });

      qaTest('mất $permission khi lệnh đang bay, lệnh về muộn: nói đã ghi, '
          'một lần ghi', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _reviewing(tester, server);
        final gate = _holdWrite(server);
        await _press(app, _write);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        _expectText('có thể đã được ghi');
        gate.complete();
        await app.settle();
        _expectText('Lần gửi trước đã được ghi');
        if (permission == permMoney) _expectNo(app, _moneySigns);
        expect(_live(server), hasLength(1));
        await _setPermission(app, permission, true);
        await _reopen(app);
        // Có lại quyền: không còn gì để gửi lần hai
        expect(_button(_resend), findsNothing);
        expect(server.addLineCalls, hasLength(1));
        expect(tester.takeException(), isNull);
        handle.dispose();
      });

      qaTest('mất $permission khi hộp xoá đang mở', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
        final app = await _openDetail(tester, server);
        await _startDelete(app);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        expect(_button(_remove), findsNothing);
        if (permission == permMoney) _expectNo(app, _moneySigns);
        expect(server.lineCalls, isEmpty);
        handle.dispose();
      });
    }

    qaTest('rút quyền ở máy chủ, app chưa biết: 403, không nói chưa ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _reviewing(tester, server);
      server.beforeServiceWrite = () =>
          server.users.first.permissions.remove(permService);
      await _press(app, _write);
      expect(_live(server), isEmpty);
      await app.settle();
      if (_dialog.evaluate().isNotEmpty) await _press(app, _close);
      _expectText(_locked);
    });

    qaTest('hết phiên khi hộp đang mở, người khác vào: không còn gì của người '
        'trước', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _reviewing(tester, server);
      server.revokeAllSessions();
      await _reopen(app);
      expect(loginButton, findsOneWidget);
      _expectNo(app, [_guest, 'Nước suối', '20.000']);
      await app.logIn(server.users.last);
      expect(_dialog, findsNothing);
      _expectNo(app, ['Nước suối', '20.000']);
      expect(server.lineCalls, isEmpty);
      handle.dispose();
    });

    qaTest('phiên bị khoá khi lệnh đang bay, người khác vào rồi lệnh mới về: '
        'không lỗi, không hiện cho người sau', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _reviewing(tester, server);
      final gate = _holdWrite(server);
      await _press(app, _write);
      server.revokeAllSessions();
      await _reopen(app);
      expect(loginButton, findsOneWidget);
      await app.logIn(server.users.last);
      gate.complete();
      await app.settle();
      expect(_dialog, findsNothing);
      _expectNo(app, ['Nước suối', 'đã được ghi', _done]);
      expect(_live(server), hasLength(1));
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    qaTest('đăng xuất khi đang chọn: ra được, không hỏi, không gửi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _plus(app, 'Nước suối', 2);
      await app.tap(find.byTooltip('Tài khoản').last);
      await app.tap(find.text('Đăng xuất'));
      expect(loginButton, findsOneWidget);
      expect(_dialog, findsNothing);
      expect(server.lineCalls, isEmpty);
    });
  });

  group('T9. Xoá:', () {
    const odd = 'Khách trả lại: 50% & #2 a+b=c?/đ "ngoặc" <b> 100%25 🙂';

    qaTest('lý do có dấu và ký tự lạ tới máy chủ nguyên vẹn; không hiện lại '
        'trong app', (tester) async {
      final server = _server();
      _seed(server, [
        _line(1, _water, 'Nước suối', 2, 10000),
        _line(2, _noodle, 'Mì tôm', 1, 15000),
      ]);
      final app = await _openDetail(tester, server);
      await _startDelete(app, index: 1, reason: '  $odd ');
      _expectDialog([
        'Xoá Mì tôm',
        '1 × 15.000 đ = 15.000 đ',
        'Còn lại sau khi lưu 320.000 đ',
        'Không gõ tên hay số điện thoại khách',
      ]);
      await _press(app, _remove);
      expect(_dialog, findsNothing);
      _expectText('Dòng Mì tôm đã được xoá');
      _expectText('Đã xoá, không tính tiền');
      final line = server.booking(_code).lines.last;
      expect((line.deleted, line.deleteReason), (true, odd));
      expect(server.deleteLineCalls.single.query, {'reason': odd});
      expect(server.deleteLineCalls.single.raw, isEmpty);
      expect(server.booking(_code).balance, 320000);
      expect(app.allText, isNot(contains(odd)));
      expect(_button(_remove), findsOneWidget);
    });

    qaTest('không lý do, chỉ dấu cách, quá 500: không gửi', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
      final app = await _openDetail(tester, server);
      await _startDelete(app, reason: '   ');
      await _press(app, _remove);
      _expectDialog(['Hãy ghi lý do xoá']);
      await tester.enterText(_reason, 'x' * 501);
      await _press(app, _remove);
      _expectDialog(['tối đa 500']);
      expect(server.lineCalls, isEmpty);
      await _press(app, _keep);
      expect(_live(server), hasLength(1));
    });

    qaTest('làm khách trả thừa: nói trước, xoá xong hiện phải hoàn', (
      tester,
    ) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      server.collect(_code, 320000);
      final app = await _openDetail(tester, server);
      await _startDelete(app);
      _expectDialog(['Khách trả thừa 20.000 đ']);
      await _press(app, _remove);
      expect(server.booking(_code).balance, -20000);
      expect(find.textContaining('Phải hoàn khách'), findsWidgets);
      expect(app.allText, isNot(contains('-20.000')));
    });

    for (final wrote in [true, false]) {
      qaTest('mất mạng ${wrote ? 'sau' : 'trước'} khi xoá: Gửi lại cùng khoá, '
          'trừ tiền một lần', (tester) async {
        final server = _server();
        _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
        final app = await _openDetail(tester, server);
        await _startDelete(app);
        (wrote ? server.loseReplyOnce : server.dropRequestOnce).add(
          '${_path()}/1',
        );
        await _press(app, _remove);
        _expectDialog([_uncertain]);
        await _press(app, _resend);
        _expectText('Dòng Nước suối đã được xoá');
        _expectSameSends(server, 2);
        expect(server.lineWrites, hasLength(1));
        expect(server.booking(_code).balance, 300000);
      });

      qaTest('mất mạng ${wrote ? 'sau' : 'trước'} khi xoá, đóng hộp: nói đúng '
          'theo đơn đọc lại', (tester) async {
        final server = _server();
        _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
        final app = await _openDetail(tester, server);
        await _startDelete(app);
        (wrote ? server.loseReplyOnce : server.dropRequestOnce).add(
          '${_path()}/1',
        );
        await _press(app, _remove);
        await _press(app, _close);
        _expectText(
          wrote
              ? 'Dòng Nước suối đã được xoá'
              : 'Chưa thấy dòng Nước suối được xoá',
        );
      });
    }

    qaTest('bấm đúp xoá: một lệnh; người khác xoá ngay lúc đó: trừ một lần', (
      tester,
    ) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
      final app = await _openDetail(tester, server);
      await _startDelete(app);
      server.beforeServiceWrite = () => _deleteByOther(server, 1);
      final at = tester.getCenter(_button(_remove).last);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      _expectSameSends(server, 1);
      expect(server.lineWrites.map((w) => w.by), ['letan.2']);
      expect(server.booking(_code).balance, 300000);
      expect(server.booking(_code).lines.single.deleteReason, 'Máy khác xoá');
      _expectText('Dòng Nước suối đã được xoá');
    });

    qaTest('người khác vừa xoá trước khi bấm nút: báo, không mở hộp', (
      tester,
    ) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
      final app = await _openDetail(tester, server);
      _deleteByOther(server, 1);
      await _press(app, _remove);
      expect(_dialog, findsNothing);
      _expectText('Đơn vừa thay đổi');
      expect(server.deleteLineCalls, isEmpty);
    });

    // Máy chủ trả 200 không ghi vì dòng cũ đã được gộp sang dòng mới
    qaTest('người khác vừa CỘNG vào dòng đó ngay lúc bấm: không được chỉ nói '
        'đã xoá, vì món đó vẫn đang tính tiền', (tester) async {
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 2, 10000)]);
      final app = await _openDetail(tester, server);
      await _startDelete(app);
      server.beforeServiceWrite = () =>
          _addByOther(server, _water, 3, how: 'MERGE');
      await _press(app, _remove);
      expect(_live(server), [('Nước suối', 5, 10000)]);
      expect(server.lineWrites.map((w) => w.by).toSet(), {'letan.2'});
      expect(find.text('Dòng Nước suối đã được xoá'), findsNothing);
      _expectText('dòng mới Nước suối × 5 đang tính tiền');
    });
  });

  group('T14. Màn khác có số mới sau khi ghi và xoá:', () {
    Future<void> writeThenDelete(
      WidgetTester tester,
      QaApp app,
      Future<void> Function() open, {
      required String before,
      required String after,
    }) async {
      expect(find.textContaining(before), findsWidgets);
      await open();
      await _press(app, _add);
      await _plus(app, 'Giặt đồ');
      await _press(app, _review);
      await _press(app, _write);
      _expectAdded(_late);
      await _goBack(app);
      expect(find.textContaining(after), findsWidgets);
      expect(find.textContaining(before), findsNothing);
      await open();
      await _startDelete(app);
      await _press(app, _remove);
      await _goBack(app);
      expect(find.textContaining(before), findsWidgets);
      expect(find.textContaining(after), findsNothing);
    }

    for (final origin in ['Đặt phòng', 'Đơn quá giờ']) {
      qaTest(origin, (tester) async {
        _screen(tester, const Size(800, 4000));
        final app = await QaApp.signedIn(tester, _server());
        await _go(app, origin);
        await writeThenDelete(
          tester,
          app,
          () => _tapOrder(app, _late),
          before: '120.000',
          after: '160.000',
        );
      });
    }

    qaTest('Báo cáo nợ', (tester) async {
      _screen(tester, const Size(800, 9000));
      final app = await QaApp.signedIn(tester, _server());
      await _go(app, 'Báo cáo');
      await app.tap(find.widgetWithText(ChoiceChip, 'Công nợ'));
      await app.tap(find.widgetWithText(ChoiceChip, '7 ngày qua'));
      await writeThenDelete(
        tester,
        app,
        () => _tapOrder(app, _late),
        before: '120.000',
        after: '160.000',
      );
    });

    qaTest('Tổng quan', (tester) async {
      _screen(tester, const Size(800, 4000));
      final app = await QaApp.signedIn(tester, _server());
      Future<void> overview(String total) async {
        await _go(app, 'Tổng quan');
        expect(find.textContaining(total), findsOneWidget);
        await _go(app, 'Đặt phòng');
        await _tapOrder(app, _late);
      }

      await overview('420.000');
      await _press(app, _add);
      await _plus(app, 'Giặt đồ');
      await _press(app, _review);
      await _press(app, _write);
      await _goBack(app);
      await overview('460.000');
      await _startDelete(app);
      await _press(app, _remove);
      await _goBack(app);
      await overview('420.000');
    });

    qaTest('mất câu trả lời rồi rời màn: Đặt phòng vẫn có số mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server, _late);
      await _plus(app, 'Giặt đồ');
      await _press(app, _review);
      server.loseReplyOnce.add(_path(_late));
      await _press(app, _write);
      await _press(app, _close);
      await _goBack(app);
      await app.tap(find.descendant(of: _dialog, matching: _button('Bỏ')));
      await _goBack(app);
      expect(_bar('Đặt phòng'), findsOneWidget);
      expect(find.textContaining('160.000'), findsWidgets);
    });
  });

  group('T15. Khổ màn, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    for (final size in const [Size(360, 640), Size(640, 360)]) {
      qaTest('${size.width.round()}x${size.height.round()}, chữ 200%, bàn '
          'phím mở: tìm, chọn, hỏi trùng, gửi lại, xoá được', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        _seed(server, [
          _line(1, _water, 'Nước suối', 3, 10000, note: 'Để tủ lạnh'),
        ]);
        server.serviceItems.add(
          _item(
            8,
            'Nước suối thùng lớn giao tận phòng cho đoàn đông khách',
            'DRINK',
            999999999,
          ),
        );
        final app = await _openForm(tester, server);
        _screen(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final keyboard = FakeViewPadding(
          bottom: size.width > size.height ? 180 : 280,
        );
        await app.settle();
        expectNoClippedText(tester);
        // Như máy thật: chạm ô, rồi bàn phím mới trồi lên
        final search = find.byType(TextField);
        await tester.scrollUntilVisible(
          search,
          60,
          scrollable: find.byType(Scrollable).first,
        );
        await app.tap(search);
        tester.view.viewInsets = keyboard;
        await app.settle();
        expect(search.hitTestable(), findsOneWidget);
        await tester.enterText(search, 'nuoc');
        await app.settle();
        expectNoClippedText(tester);
        await tester.scrollUntilVisible(
          find.byTooltip('Thêm Nước suối'),
          40,
          scrollable: find.byType(Scrollable).first,
        );
        await _plus(app, 'Nước suối', 2);
        _expectText('1 dịch vụ, tổng 20.000 đ');
        expectNoClippedText(tester);
        await tester.ensureVisible(_button(_review));
        await app.settle();
        expect(_button(_review).hitTestable(), findsOneWidget);
        // Bấm là bàn phím hạ, trước khi hộp hỏi trùng mở
        await tester.tap(_button(_review));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
        tester.view.resetViewInsets();
        await app.settle();
        expectNoClippedText(tester);
        await _press(app, _merge);
        expectNoClippedText(tester);
        server.loseReplyOnce.add(_path());
        await _press(app, _write);
        final error = tester.getRect(find.textContaining(_uncertain));
        expect(error.top, greaterThanOrEqualTo(0));
        expect(error.bottom, lessThanOrEqualTo(size.height));
        expectNoClippedText(tester);
        await _press(app, _close);
        expectNoClippedText(tester);
        await _press(app, _resend);
        await _press(app, _resend);
        _expectSameSends(server, 2);
        expect(app.allSemantics, contains('$_done $_code'));
        expectNoClippedText(tester);

        await tester.scrollUntilVisible(
          _button(_remove),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await app.settle();
        expectNoClippedText(tester);
        await app.tap(_button(_remove));
        await tester.ensureVisible(_reason);
        await app.settle();
        await app.tap(_reason);
        tester.view.viewInsets = keyboard;
        await app.settle();
        await tester.enterText(_reason, 'Ghi nhầm món này');
        await app.settle();
        // Màn ngang chỉ còn 60 dp giữa bàn phím và nút: ô phải thấy được một
        // dòng chữ đang gõ
        final typed = tester
            .getRect(
              find.descendant(of: _reason, matching: find.byType(EditableText)),
            )
            .intersect(
              tester.getRect(
                find
                    .descendant(
                      of: _dialog,
                      matching: find.byType(SingleChildScrollView),
                    )
                    .first,
              ),
            );
        expect(typed.height, greaterThanOrEqualTo(32));
        expectNoClippedText(tester);
        await _press(app, _remove);
        tester.view.resetViewInsets();
        await app.settle();
        expect(_live(server), isEmpty);
        handle.dispose();
      });
    }

    qaTest('mọi chỗ bấm có tên, vùng chạm đủ 48 dp', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      _seed(server, [_line(1, _water, 'Nước suối', 3, 10000)]);
      final app = await _openDetail(tester, server);
      Future<void> check(List<String> labels) async {
        final all = _tappables(tester);
        for (final label in labels) {
          expect(all, contains(contains(label)), reason: label);
        }
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await check([_add, 'Xoá dòng Nước suối × 3']);
      await app.tap(_button(_remove));
      await check(['Lý do', _keep, _remove]);
      await _press(app, _keep);
      await _press(app, _add);
      await _plus(app, 'Nước suối', 2);
      await check(['Tìm dịch vụ', 'Bớt Nước suối', 'Thêm Nước suối', _review]);
      expect(app.allSemantics, contains('Nước suối: 2'));
      await _press(app, _review);
      await check([_stop, _merge, _newLine]);
      await _press(app, _merge);
      await check([_back, _write]);
      handle.dispose();
    });
  });
}
