// QA F014c: sửa đơn, đổi phòng, gia hạn. Chạy cả app thật với máy chủ giả chép
// OrderController.update, OrderWriter.update. Mã đơn, tên khách, số điện thoại,
// số tiền đều là giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/ui_test_support.dart' show loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _full = {
  ...{permShort, permFull, permBooking, permCreate, permUpdate, permOverride},
  ...{permMoney, permContact, permCancel, permCheckIn, permCheckOut},
};
final _noOverride = _full.difference({permOverride});

const _edit = 'Sửa đơn';
const _review = 'Xem lại';
const _save = 'Lưu thay đổi';
const _back = 'Sửa lại';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _conflict = 'Đơn vừa được sửa ở nơi khác. Ô bạn chưa đụng';
const _maybeSaved = 'Đơn vừa có bản mới sau lần gửi chưa rõ kết quả';
const _unclear = 'Lần gửi vừa rồi chưa rõ kết quả';
const _locked = 'Không sửa được đơn này nữa';
const _overpaid = 'Khách trả thừa';

const _guest = 'Khách Mẫu Kín';
const _phone = '000 111 2233';
const _note = 'Ghi chú mẫu kín';
const _handReason = 'Giá hứa mẫu';

/// 601 ở phòng 301 tới 12:00 mai, chốt tay 650.000, đã thu 200.000. 603 vào
/// đúng phòng đó lúc 18:00 mai.
const _code = 601;
const _next = 603;

/// Đang ở phòng 306.
const _staying = 602;

/// Phòng chưa xếp, trước ở 303, chốt tay 480.000, chưa thu.
const _waiting = 606;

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

String _iso(DateTime t) => t.toUtc().toIso8601String();

String _day([int addDays = 0]) =>
    todayInVietnam(addDays).split('-').reversed.join('/');

QaServer _server({Set<String> permissions = _full}) =>
    QaServer(users: [_user(1, permissions), _user(2, _full)])
      ..backend = QaBackend.current
      ..sources = [(1, 'Nguồn A'), (2, 'Nguồn B'), (3, 'Nguồn cũ')]
      ..inactiveSources.add(3)
      ..rooms = [
        QaRoom(11, '301', 'CLEAN', price: 731000),
        QaRoom(12, '302', 'CLEAN', price: 842000),
        QaRoom(13, '303', 'CLEAN', price: 500000),
        QaRoom(15, '306', 'CLEAN', price: 900000),
        QaRoom(21, '501', 'DIRTY', facilityId: 2),
      ]
      ..customers = [QaCustomer(71, _guest, phone: _phone)]
      ..bookings = [
        QaBooking(
          _code,
          11,
          checkIn: _at('14:00'),
          checkOut: _at('12:00', 1),
          guestName: _guest,
          phone: _phone,
          note: _note,
          roomCharge: 650000,
          systemPrice: 731000,
          priceOverrideReason: _handReason,
          balance: 450000,
          customerId: 71,
        ),
        QaBooking(
          _next,
          11,
          checkIn: _at('18:00', 1),
          checkOut: _at('12:00', 2),
          guestName: 'Khách Mẫu Sau',
          roomCharge: 731000,
          balance: 731000,
        ),
        QaBooking(
          _staying,
          15,
          status: 'IN_STAY',
          checkIn: _at('14:00', -1),
          actualIn: _at('14:05', -1),
          checkOut: _at('12:00', 1),
          guestName: 'Khách Mẫu Ở',
          roomCharge: 900000,
        ),
        QaBooking(
          _waiting,
          13,
          unassigned: true,
          checkIn: _at('14:00'),
          checkOut: _at('12:00', 1),
          guestName: 'Khách Mẫu Chờ',
          roomCharge: 480000,
          systemPrice: 500000,
          priceOverrideReason: 'Giá nhóm mẫu',
          balance: 480000,
        ),
      ];

String _path([int code = _code]) => '/api/orders/$code';

/// Lễ tân thứ hai sửa [code] từ máy của họ, theo đúng bản đang có.
void _byOther(QaServer server, Map<String, Object?> body, [int code = _code]) {
  final (status, reply) = server.act(
    server.users.last,
    'PATCH',
    _path(code),
    body: {'version': server.booking(code).version, ...body},
  );
  expect(status, 200, reason: '$reply');
}

void _cancelByOther(QaServer server) {
  final (status, _) = server.act(
    server.users.last,
    'POST',
    '${_path()}/cancel',
    body: {
      'version': server.booking(_code).version,
      'reason': 'Máy khác huỷ',
      'refundAmount': 0,
      'retainedAmount': 200000,
    },
  );
  expect(status, 200);
}

final _dialog = find.byType(AlertDialog);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);
Finder _field(String label) => find.widgetWithText(TextField, label);
Finder _inDialog(String part) =>
    find.descendant(of: _dialog, matching: find.textContaining(part));
Finder _bar(String title) => find.widgetWithText(AppBar, title);
Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

/// Dropdown nằm trong ô có nhãn [label].
Finder _choice(String label) => find.descendant(
  of: find.ancestor(
    of: find.text(label),
    matching: find.byType(InputDecorator),
  ),
  matching: find.byType(DropdownButton<int>),
);

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(_button(label)).enabled;

String _typed(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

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

/// Vào từ Lịch phòng: Đặt phòng chưa có nút Sửa đơn, xem nhóm Đường vào.
Future<QaApp> _openDetail(
  WidgetTester tester,
  QaServer server, [
  int code = _code,
  String origin = 'Lịch phòng',
]) async {
  _screen(tester, const Size(800, 4000));
  final app = await QaApp.signedIn(tester, server);
  await _openFrom(app, origin, code);
  return app;
}

Future<void> _openFrom(QaApp app, String origin, [int code = _code]) async {
  await _go(app, origin);
  await app.tap(
    find
        .ancestor(
          of: find.textContaining(RegExp('(Đơn|đơn) $code(?!\\d)')),
          matching: find.byType(InkWell),
        )
        .first,
  );
  expect(_bar('Đơn $code'), findsOneWidget);
}

/// Màn sửa đơn [code] đang mở.
Future<QaApp> _openForm(
  WidgetTester tester,
  QaServer server, [
  int code = _code,
]) async {
  final app = await _openDetail(tester, server, code);
  await _press(app, _edit);
  expect(_button(_review), findsOneWidget);
  return app;
}

Future<void> _press(QaApp app, String label) async {
  await app.tester.ensureVisible(_button(label));
  await app.settle();
  await app.tap(_button(label));
}

Future<void> _type(QaApp app, String label, String text) async {
  await app.tester.ensureVisible(_field(label));
  await app.tester.enterText(_field(label), text);
  await app.tester.pump();
}

/// Chọn trong bảng thật; [name] là phần đầu của dòng.
Future<void> _choose(QaApp app, String label, String name) async {
  await app.tester.ensureVisible(_choice(label));
  await app.settle();
  await app.tap(_choice(label));
  await app.tap(find.textContaining(RegExp('^$name')).last);
}

Future<void> _changeRoom(QaApp app, String room) async {
  await _press(app, 'Đổi phòng');
  await _choose(app, 'Phòng mới', room);
}

/// Bấm nút giờ, chọn ngày trên lịch rồi gõ giờ, như người dùng.
Future<void> _pickTime(
  QaApp app,
  String label,
  String time, [
  int addDays = 0,
]) async {
  final tester = app.tester;
  final title = find.text(label);
  await tester.ensureVisible(title);
  await app.settle();
  final button = find.descendant(
    of: find.ancestor(of: title, matching: find.byType(Column)).first,
    matching: find.bySubtype<OutlinedButton>(),
  );
  final target = _at('12:00', addDays).toUtc();
  await app.tap(button);
  final calendar = find.byType(DatePickerDialog);
  final initial = tester.widget<DatePickerDialog>(calendar).initialDate!;
  final months =
      (target.year - initial.year) * 12 + target.month - initial.month;
  for (var i = 0; i < months.abs(); i++) {
    await app.tap(
      find.byIcon(months > 0 ? Icons.chevron_right : Icons.chevron_left),
    );
  }
  await app.tap(
    find.descendant(of: calendar, matching: find.text('${target.day}')),
  );
  await app.tap(find.text('OK'));
  await app.tap(find.byIcon(Icons.keyboard_outlined));
  final boxes = find.descendant(
    of: find.byType(TimePickerDialog),
    matching: find.byType(TextField),
  );
  final [hour, minute] = time.split(':');
  await tester.enterText(boxes.at(0), hour);
  await tester.enterText(boxes.at(1), minute);
  await app.tap(find.text('OK'));
  expect(find.byType(TimePickerDialog), findsNothing);
}

/// Điều kiện mặc định của màn Tìm phòng là 14:00 hôm nay tới 12:00 mai.
Future<void> _searchDefault(QaApp app) async {
  for (var i = 0; i < 2; i++) {
    await app.tap(find.text('Chọn ngày và giờ').first);
    await app.tap(find.text('OK'));
    await app.tap(find.text('OK'));
  }
  await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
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

bool _isUpdate(QaCall c) => c.method == 'PATCH';

/// Giữ câu trả lời của lệnh sửa kế tiếp.
Completer<void> _holdUpdate(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || !_isUpdate(c)) return null;
    held = true;
    return gate;
  };
  return gate;
}

void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget, reason: part);

void _expectAll(Iterable<String> parts) => parts.forEach(_expectText);

void _expectDialog(Iterable<String> parts) {
  for (final part in parts) {
    expect(_inDialog(part), findsOneWidget, reason: part);
  }
}

/// Về chi tiết đơn, máy chủ đã nhận.
void _expectSaved([int code = _code]) {
  expect(_dialog, findsNothing);
  expect(_button(_review), findsNothing);
  expect(_bar('Đơn $code'), findsOneWidget);
  _expectText('Đã lưu thay đổi của đơn $code');
}

/// Mọi lần gửi cùng khoá, cùng thân; máy chủ ghi đúng một lần.
void _expectOneWrite(QaServer server, {required int sends, int code = _code}) {
  final sent = server.updateCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((c) => c.key).toSet(), hasLength(1));
  expect(sent.map((c) => c.raw).toSet(), hasLength(1));
  expect(server.updateWrites, [(code: code, by: 'letan.1', version: 2)]);
  expect(server.booking(code).version, 2);
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}'),
  RegExp('650000|731000|842000|450000|200000|81000'),
  RegExp(r'\d\s*(₫|đ|đồng)(?!\p{L})', unicode: true),
  _handReason,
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

/// Như expectNoClippedText, trừ ô chọn: tên dài được cắt ở ô, đủ chữ ở bảng
/// chọn và ở hộp xem lại.
void _expectNoClipped(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final width = tester.view.physicalSize.width;
  final inChoice = find
      .descendant(
        of: find.byType(DropdownButton<int>),
        matching: find.byType(RichText),
      )
      .evaluate()
      .map((e) => e.renderObject)
      .toSet();
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  )) {
    final text = p.text.toPlainText();
    if (!inChoice.contains(p)) {
      expect(p.didExceedMaxLines, isFalse, reason: 'cắt dòng: $text');
    }
    final box = p.localToGlobal(Offset.zero) & p.size;
    expect(box.left, greaterThanOrEqualTo(-0.5), reason: text);
    expect(box.right, lessThanOrEqualTo(width + 0.5), reason: text);
  }
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    (int, Map<String, Object?>) send(
      Map<String, Object?> body, {
      int code = _code,
      String? key,
    }) {
      final (status, json) = server.act(
        user,
        'PATCH',
        _path(code),
        body: {
          'version':
              server.bookings
                  .where((b) => b.code == code)
                  .firstOrNull
                  ?.version ??
              0,
          ...body,
        },
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);
    List<String> types() => [for (final n in server.notifications) n.type];

    test('quyền trước, rồi dạng thân, rồi khoá, rồi đơn', () {
      user.permissions.remove(permUpdate);
      expect(codeOf(send({'version': null})), (403, 'FORBIDDEN'));
      user.permissions.add(permUpdate);
      for (final bad in <Map<String, Object?>>[
        {'version': null},
        {'version': -1},
        {'version': 'a'},
        {'roomId': 0},
        {'guestCount': 0},
        {'guestCount': 51},
        {'bookingSourceId': 0},
        {'guestName': ''},
        {'guestName': 'x' * 151},
        {'phone': '09a'},
        {'phone': '0' * 31},
        {'roomCharge': -1},
        {'roomCharge': 10000000001},
        {'priceOverrideReason': 'x' * 501},
        {'note': 'x' * 2001},
        {'checkInAt': '2026-12-23T14:00:00'},
        {'unassigned': 1},
        {'checkOutAt': _iso(_at('14:00'))},
        {'checkOutAt': _iso(_at('14:00', 32))},
      ]) {
        expect(send(bad).$1, 400, reason: '$bad');
      }
      expect(codeOf(send({}, key: 'ngan')), (400, 'IDEMPOTENCY_KEY_INVALID'));
      expect(codeOf(send({}, code: 999)), (404, 'NOT_FOUND'));
      expect(server.updateWrites, isEmpty);
    });

    test('phiên bản cũ xét trước mọi thứ, kể cả đơn đã đóng', () {
      server.booking(_code).status = 'CANCELLED';
      expect(codeOf(send({'version': 9, 'guestCount': 3})), (
        409,
        'VERSION_CONFLICT',
      ));
      final closed = send({'guestCount': 3});
      expect(codeOf(closed), (409, 'ORDER_CLOSED'));
      expect(closed.$2['message'], contains('chỉ sửa được ghi chú'));
      // Ghi chú thì vẫn sửa được, không báo ai
      expect(send({'note': 'x'}).$1, 200);
      expect(types(), isEmpty);
    });

    test('không đổi gì: không ghi, không tăng phiên bản; note rỗng là xoá, '
        'null là giữ', () {
      final same = {
        'roomId': 11,
        'checkInAt': _iso(_at('14:00')),
        'checkOutAt': _iso(_at('12:00', 1)),
        'guestCount': 2,
        'bookingSourceId': 1,
        'guestName': ' $_guest ',
        'roomCharge': 650000,
        'priceOverrideReason': 'Lý do khác',
        'note': null,
      };
      expect(send(same).$2['version'], 1);
      expect(server.updateWrites, isEmpty);
      expect(server.booking(_code).priceOverrideReason, _handReason);
      expect(send({'note': ' '}).$2['note'], null);
      expect(server.booking(_code).version, 2);
      expect(types(), ['ORDER_NOTE_UPDATED']);
    });

    test('đổi giờ, khách, phòng: tính lại giá, thiếu roomCharge thì lấy giá '
        'hệ thống; còn lại đi theo tiền', () {
      final later = send({'checkOutAt': _iso(_at('15:00', 1))}).$2;
      expect(
        (later['systemPrice'], later['priceOverrideReason']),
        (731000, null),
      );
      expect((later['money']! as Map)['roomCharge'], 731000);
      expect((later['money']! as Map)['balance'], 531000);
      expect(types(), ['BOOKING_RESCHEDULED', 'ORDER_PRICE_CHANGED']);
      expect(server.notifications.last.detail, {
        'oldRoomCharge': '650000',
        'newRoomCharge': '731000',
      });
      expect(send({'guestCount': 3}).$2['systemPrice'], 842000);
      final moved = send({'roomId': 12, 'guestCount': 2}).$2;
      expect((moved['roomCode'], moved['systemPrice']), ('302', 842000));
      // Giá không đổi thì chỉ báo đổi phòng
      expect(types().last, 'BOOKING_RESCHEDULED');
      expect(server.notifications.last.detail['oldRoomCode'], '301');
    });

    test('checkOverride: 403 trước 422; gửi lại đúng tiền cũ sau khi đổi giờ '
        'vẫn cần lý do', () {
      final out = {'checkOutAt': _iso(_at('15:00', 1))};
      expect(codeOf(send({...out, 'roomCharge': 650000})), (422, 'INVALID'));
      user.permissions.remove(permOverride);
      final denied = send({
        ...out,
        'roomCharge': 650000,
        'priceOverrideReason': 'x',
      });
      expect(codeOf(denied), (403, 'FORBIDDEN'));
      expect(denied.$2['message'], contains('731000 đồng'));
      // Về giá hệ thống thì không cần quyền
      expect(send({'roomCharge': 731000}).$2['priceOverrideReason'], null);
      user.permissions.add(permOverride);
      // Phòng chưa có bảng giá: không bắt buộc lý do
      expect(
        send({'roomId': 21, 'roomCharge': 1}).$2['priceOverrideReason'],
        startsWith('Chưa có giá hệ thống'),
      );
    });

    test('ORDER_OVERLAP loại chính đơn, kèm phút dọn; đơn huỷ và đơn chưa xếp '
        'không chiếm phòng', () {
      expect(send({'checkOutAt': _iso(_at('17:30', 1))}).$1, 200);
      final hit = send({'checkOutAt': _iso(_at('17:31', 1))});
      expect(codeOf(hit), (409, 'ORDER_OVERLAP'));
      expect((hit.$2['details']! as Map)['orderCode'], _next);
      server.booking(_next).status = 'CANCELLED';
      expect(send({'checkOutAt': _iso(_at('19:00', 1))}).$1, 200);
      expect(send({'roomId': 13}).$1, 200);
    });

    test('phòng khoá, ngừng bán, không có, nguồn đã ngừng', () {
      server.room(12).salesSuspended = true;
      expect(codeOf(send({'roomId': 12, 'bookingSourceId': 3})), (
        409,
        'ROOM_SUSPENDED',
      ));
      server.room(12).salesSuspended = false;
      server.locks = [QaLock(12, _at('12:10', 1), _at('13:00', 1))];
      expect(codeOf(send({'roomId': 12, 'bookingSourceId': 3})), (
        409,
        'ROOM_LOCKED',
      ));
      expect(codeOf(send({'roomId': 99})), (404, 'NOT_FOUND'));
      expect(codeOf(send({'bookingSourceId': 3})), (404, 'NOT_FOUND'));
      // Phòng của đơn đã ngừng bán: gia hạn vẫn được
      server.room(11).salesSuspended = true;
      expect(send({'checkOutAt': _iso(_at('13:00', 1))}).$1, 200);
    });

    test(
      'số điện thoại: một số một hồ sơ, đơn chuyển sang hồ sơ của số đó',
      () {
        server.customers = [
          ...server.customers,
          QaCustomer(72, 'Khách Mẫu Hai', phone: '000 000 0999'),
        ];
        final moved = send({'phone': '0000000999'}).$2;
        expect(
          (moved['customerId'], moved['customerPhone']),
          (72, '000 000 0999'),
        );
        expect(moved['guestName'], _guest);
        final blank = send({'phone': ''}).$2;
        expect(blank['customerPhone'], null);
        expect(server.customers, hasLength(3));
        // Gửi lại số cũ vẫn là một lần ghi
        send({'phone': _phone});
        final version = server.booking(_code).version;
        expect(send({'phone': _phone}).$2['version'], version + 1);
      },
    );

    test('Phòng chưa xếp: xếp lại phòng cũ giữ giá, sang phòng khác tính lại, '
        'sang phòng chưa có bảng giá giữ tiền', () {
      (Object?, Object?, Object?) priceOf(Map<String, Object?> d) => (
        (d['money']! as Map)['roomCharge'],
        d['systemPrice'],
        d['priceOverrideReason'],
      );
      expect(
        send({'guestCount': 3}, code: _waiting).$2['message'],
        contains('đổi sang phòng trống trước'),
      );
      user.permissions.remove(permOverride);
      expect(priceOf(send({'roomId': 13}, code: _waiting).$2), (
        480000,
        500000,
        'Giá nhóm mẫu',
      ));
      expect(send({'unassigned': true}, code: _waiting).$2['unassigned'], true);
      expect(
        priceOf(send({'roomId': 21, 'roomCharge': 480000}, code: _waiting).$2),
        (480000, 0, 'Giá nhóm mẫu'),
      );
      send({'unassigned': true}, code: _waiting);
      expect(priceOf(send({'roomId': 12}, code: _waiting).$2), (
        842000,
        842000,
        null,
      ));
      expect(codeOf(send({'roomId': 12, 'unassigned': true})), (
        422,
        'INVALID',
      ));
      expect(codeOf(send({'unassigned': true}, code: _staying)), (
        409,
        'INVALID_STATUS_TRANSITION',
      ));
    });

    test('cùng khoá: trả kết quả cũ, lọc theo quyền; khác nội dung thì 422; '
        'bị từ chối thì khoá không bị giữ', () {
      const body = {'version': 1, 'guestName': 'Khách Đổi'};
      expect(send({'version': 5}, key: 'khoa-mau-1').$1, 409);
      final first = send(body, key: 'khoa-mau-1');
      expect(first.$2['version'], 2);
      _byOther(server, {'note': 'Máy khác'});
      final again = send(body, key: 'khoa-mau-1');
      expect(jsonEncode(again.$2), jsonEncode(first.$2));
      expect(server.booking(_code).version, 3);
      expect(codeOf(send({...body, 'note': 'x'}, key: 'khoa-mau-1')), (
        422,
        'IDEMPOTENCY_KEY_REUSED',
      ));
      user.permissions.removeAll([permMoney, permContact]);
      final masked = send(body, key: 'khoa-mau-1').$2;
      expect((masked['money'], masked['customerPhone']), (null, null));
    });

    test('phòng trống: đơn chưa xếp không chiếm phòng; báo giá không xét đơn '
        'đang chiếm', () {
      final query = {
        'checkInAt': _iso(_at('14:00')),
        'checkOutAt': _iso(_at('12:00', 1)),
        'guestCount': '2',
      };
      final (_, json) = server.act(
        user,
        'GET',
        '/api/availability',
        query: query,
      );
      expect(
        [for (final r in (json! as Map)['rooms'] as List) (r as Map)['roomId']],
        [12, 13, 21],
      );
      final (status, _) = server.act(
        user,
        'GET',
        '/api/price-quote',
        query: {...query, 'roomId': '11'},
      );
      expect(status, 200);
    });
  });

  group('Đường vào:', () {
    for (final (origin, code) in [
      ('Đặt phòng', _code),
      ('Lịch phòng', _code),
      ('Khách lưu trú', _code),
      ('Đơn quá giờ', _staying),
    ]) {
      qaTest('từ $origin: có nút Sửa đơn, mở được form', (tester) async {
        final server = _server();
        server.booking(_staying)
          ..checkIn = _at('14:00', -2)
          ..actualIn = _at('14:00', -2)
          ..checkOut = DateTime.now().toUtc().subtract(
            const Duration(hours: 2),
          );
        final app = await _openDetail(tester, server, code, origin);
        expect(_button(_edit), findsOneWidget);
        await _press(app, _edit);
        expect(_button(_review), findsOneWidget);
      });
    }
  });

  group('Chỉ gửi trường đã đổi:', () {
    qaTest('đơn chốt tay chỉ sửa tên, ghi chú: tiền và lý do ở máy chủ giữ '
        'nguyên, không hỏi giá', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Tên khách', ' Khách Tên Mới ');
      await _type(app, 'Ghi chú', '');
      await _press(app, _review);
      _expectDialog([
        'Tên khách $_guest → Khách Tên Mới',
        'Ghi chú cũ: $_note',
        'Ghi chú sẽ bị xoá',
        'Tiền phòng giữ nguyên 650.000 đ',
        'Còn lại sau khi lưu 450.000 đ',
      ]);
      expect(server.updateCalls, isEmpty);
      await _press(app, _save);
      _expectSaved();
      expect(server.updateCalls.single.body, {
        'version': 1,
        'guestName': 'Khách Tên Mới',
        'note': '',
      });
      _expectOneWrite(server, sends: 1);
      final order = server.booking(_code);
      expect(
        (order.roomCharge, order.priceOverrideReason, order.balance),
        (650000, _handReason, 450000),
      );
      expect((order.note, order.phone), (null, _phone));
      expect(server.priceQuotes, isEmpty);
      expect(server.searches, isEmpty);
      expect(app.allText, contains('Khách Tên Mới'));
    });

    qaTest('nguồn, số điện thoại; bấm Sửa lại rồi lưu thì chỉ một lệnh', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await app.tap(_choice('Nguồn khách'));
      expect(find.text('Nguồn cũ'), findsNothing);
      await app.tap(find.text('Nguồn B').last);
      await _type(app, 'Số điện thoại', '000 000 0555');
      await _press(app, _review);
      _expectDialog([
        'Điện thoại $_phone → 000 000 0555',
        'hồ sơ khách của số mới',
        'Nguồn Nguồn A → Nguồn B',
      ]);
      await _press(app, _back);
      expect(server.updateCalls, isEmpty);
      expect(_typed(tester, 'Số điện thoại'), '000 000 0555');
      await _press(app, _review);
      await tester.tap(_button(_save));
      await tester.tap(_button(_save), warnIfMissed: false);
      await app.settle();
      _expectSaved();
      _expectOneWrite(server, sends: 1);
      expect(server.updateCalls.single.body, {
        'version': 1,
        'bookingSourceId': 2,
        'phone': '000 000 0555',
      });
      expect(server.booking(_code).customerId, isNot(71));
    });

    qaTest(
      'nguồn của đơn đã ngừng dùng: vẫn hiện, sửa ghi chú không gửi nguồn',
      (tester) async {
        final server = _server();
        server.booking(_code).sourceId = 3;
        final app = await _openForm(tester, server);
        _expectText('Nguồn cũ');
        await _type(app, 'Ghi chú', 'Khác');
        await _press(app, _review);
        await _press(app, _save);
        _expectSaved();
        expect(server.updateCalls.single.body.keys, ['version', 'note']);
      },
    );

    // Máy chủ coi có phone là có thay đổi, dù chỉ khác dấu cách
    qaTest('số điện thoại chỉ khác dấu cách: vẫn là số đó, không ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Số điện thoại', '0001112233');
      await _press(app, _review);
      expect(_inDialog('hồ sơ khách của số mới'), findsNothing);
      if (_button(_save).evaluate().isNotEmpty) await _press(app, _save);
      expect(server.booking(_code).version, 1);
    });
  });

  group('Tiền của chỗ ở mới:', () {
    qaTest('gia hạn đơn chốt tay bằng bảng chọn thật: thấy giá cũ, giá mới ở '
        'form và hộp, gửi đúng số đã thấy', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '16:15', 1);
      _expectAll([
        'Giá cũ của đơn 650.000 đ',
        'Giá chốt tay, lý do: $_handReason',
        'Giá mới của hệ thống 731.000 đ',
        'Còn lại sau khi lưu 531.000 đ',
      ]);
      expect(_typed(tester, 'Tiền phòng'), '731.000');
      await _press(app, _review);
      _expectDialog([
        'Giờ trả 12:00 ${_day(1)} → 16:15 ${_day(1)}',
        'Tiền phòng 650.000 đ → 731.000 đ',
        'Giá cũ là giá chốt tay ($_handReason)',
        'Còn lại sau khi lưu 531.000 đ',
      ]);
      await _press(app, _save);
      _expectSaved();
      expect(server.updateCalls.single.body, {
        'version': 1,
        'checkOutAt': _iso(_at('16:15', 1)),
        'roomCharge': 731000,
      });
      final order = server.booking(_code);
      expect((order.roomCharge, order.balance), (731000, 531000));
      expect(app.allText, contains('531.000'));
      expect(server.priceQuotes.last.query, {
        'roomId': '11',
        'checkInAt': _iso(_at('14:00')),
        'checkOutAt': _iso(_at('16:15', 1)),
        'guestCount': '2',
      });
    });

    qaTest('đã gõ giá rồi mới đổi phòng: giá gõ cho chỗ cũ không mang sang', (
      tester,
    ) async {
      final app = await _openForm(tester, _server());
      await _type(app, 'Tiền phòng', '700000');
      await _type(app, 'Lý do chốt giá', 'Khách quen mẫu');
      await _changeRoom(app, '302');
      expect(_typed(tester, 'Tiền phòng'), '842.000');
      await _press(app, _review);
      _expectDialog(['Tiền phòng 650.000 đ → 842.000 đ']);
      expect(_inDialog('Khách quen mẫu'), findsNothing);
    });

    qaTest('đổi giờ rồi chọn lại giờ cũ: như chưa đổi', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ nhận', '15:00');
      expect(_typed(tester, 'Tiền phòng'), '731.000');
      await _pickTime(app, 'Giờ nhận', '14:00');
      expect(_typed(tester, 'Tiền phòng'), '650.000');
      await _press(app, _review);
      _expectText('Chưa có gì thay đổi.');
      await _goBack(app);
      expect(_dialog, findsNothing);
      expect(_button(_edit), findsOneWidget);
      expect(server.updateCalls, isEmpty);
    });

    qaTest('đổi phòng và số khách của người thiếu quyền chốt giá: chỉ đọc giá, '
        'gửi đúng giá mới', (tester) async {
      final server = _server(permissions: _noOverride);
      final app = await _openForm(tester, server);
      expect(_field('Tiền phòng'), findsNothing);
      await _changeRoom(app, '302');
      await app.tap(find.byTooltip('Thêm khách'));
      _expectAll([
        'Giá mới của hệ thống 953.000 đ',
        'Lưu là mất giá đã chốt tay',
      ]);
      await _press(app, _review);
      _expectDialog([
        'Phòng 301 → 302, Cơ sở Mẫu Một',
        'Số khách 2 → 3',
        'Tiền phòng 650.000 đ → 953.000 đ',
      ]);
      await _press(app, _save);
      _expectSaved();
      expect(server.updateCalls.single.body, {
        'version': 1,
        'roomId': 12,
        'guestCount': 3,
        'roomCharge': 953000,
      });
      // Màn khác có ngay số mới
      await _goBack(app);
      expect(_bar('Lịch phòng'), findsOneWidget);
      await _go(app, 'Đặt phòng');
      expect(app.allText, contains('Phòng 302'));
    });

    qaTest('giữ lại giá đã chốt: gõ lại giá cũ, phải có lý do', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _changeRoom(app, '302');
      await _type(app, 'Tiền phòng', '650000');
      await _press(app, _review);
      _expectText('hãy ghi lý do');
      expect(_dialog, findsNothing);
      await _type(app, 'Lý do chốt giá', 'Đổi phòng do home');
      await _press(app, _review);
      _expectDialog([
        'Tiền phòng giữ nguyên 650.000 đ',
        'Giá chốt tay, giá hệ thống 842.000 đ',
        'Lý do chốt giá: Đổi phòng do home',
      ]);
      await _press(app, _save);
      _expectSaved();
      final order = server.booking(_code);
      expect(
        (order.roomId, order.roomCharge, order.priceOverrideReason),
        (12, 650000, 'Đổi phòng do home'),
      );
    });

    qaTest('giá hệ thống đổi trước khi xem lại: dừng, hiện giá mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _changeRoom(app, '302');
      server.room(12).price = 888000;
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectAll(['Giá hệ thống vừa thay đổi', 'Giá mới của hệ thống 888.000']);
      await _press(app, _review);
      server.room(12).price = 999000;
      await _press(app, _save);
      // Số đã xem khác giá lúc ghi: máy chủ từ chối, không tự lấy giá khác
      expect(server.updateWrites, isEmpty);
      expect(server.updateCalls.single.body['roomCharge'], 888000);
      _expectText('có thể vì giá vừa thay đổi');
      await _press(app, _close);
      _expectText('Giá mới của hệ thống 999.000');
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      expect(server.booking(_code).roomCharge, 999000);
      final [first, second] = server.updateCalls.toList();
      expect(first.key, isNot(second.key));
    });

    qaTest('khách trả thừa: nói rõ số phải hoàn, không số âm, ở form, hộp', (
      tester,
    ) async {
      final server = _server()..collect(_code, 400000);
      final app = await _openForm(tester, server);
      await _changeRoom(app, '303');
      _expectText('$_overpaid 100.000 đ');
      await _press(app, _review);
      _expectDialog(['$_overpaid 100.000 đ', 'phải hoàn cho khách']);
      expect(app.allText, isNot(contains(RegExp(r'[-−–]\s*100\.000'))));
      await _press(app, _save);
      _expectSaved();
      expect(server.booking(_code).balance, -100000);
      expect(app.allText, isNot(contains(RegExp(r'[-−–]\s*100\.000'))));
    });

    qaTest('thu thêm tiền khi hộp đang mở: hộp cũ không gửi được số cũ', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '15:00', 1);
      await _press(app, _review);
      server.collect(_code, 431000);
      await _reopen(app);
      expect(_dialog, findsNothing);
      _expectAll([
        'Tiền của đơn vừa thay đổi',
        'Còn lại sau khi lưu 100.000 đ',
      ]);
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      expect(server.booking(_code).balance, 100000);
    });

    qaTest('đơn không có giá hệ thống, chỉ sửa tiền: máy chủ không đòi lý do '
        'thì app cũng không đòi', (tester) async {
      final server = _server();
      server.booking(_code)
        ..roomId = 21
        ..systemPrice = 0
        ..unpriced = true;
      final app = await _openForm(tester, server);
      await _type(app, 'Tiền phòng', '700000');
      await _press(app, _review);
      expect(find.textContaining('hãy ghi lý do'), findsNothing);
      expect(_dialog, findsOneWidget);
      await _press(app, _save);
      _expectSaved();
      expect(server.booking(_code).roomCharge, 700000);
    });
  });

  group('Xếp phòng cho đơn chưa xếp:', () {
    for (final (name, room, sent, charge, reason) in [
      ('về đúng phòng cũ: giữ giá', '303', null, 480000, 'Giá nhóm mẫu'),
      ('sang phòng khác: giá mới', '302', 842000, 842000, null),
      (
        'sang phòng chưa có bảng giá: giữ tiền',
        '501',
        480000,
        480000,
        'Giá nhóm mẫu',
      ),
    ]) {
      for (final canOverride in [true, false]) {
        qaTest('$name${canOverride ? '' : ', thiếu quyền chốt giá'}', (
          tester,
        ) async {
          final server = _server(
            permissions: canOverride ? _full : _noOverride,
          );
          final app = await _openForm(tester, server, _waiting);
          _expectAll([
            'Chưa xếp phòng (trước ở 303)',
            'Xếp phòng và lưu trước',
          ]);
          expect(find.byTooltip('Thêm khách'), findsNothing);
          await _choose(app, 'Xếp vào phòng', room);
          await _press(app, _review);
          _expectDialog(['Xếp vào phòng $room']);
          expect(
            _inDialog('sẽ thay bằng giá hệ thống'),
            charge == 842000 ? findsOneWidget : findsNothing,
          );
          await _press(app, _save);
          _expectSaved(_waiting);
          expect(server.updateCalls.single.body, {
            'version': 1,
            'roomId': server.rooms.singleWhere((r) => r.code == room).id,
            'roomCharge': ?sent,
          });
          final order = server.booking(_waiting);
          expect(
            (order.unassigned, order.roomCharge, order.priceOverrideReason),
            (false, charge, reason),
          );
        });
      }
    }

    qaTest('phòng vừa bị người khác lấy: không ghi, mở được đơn đang giữ', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server, _waiting);
      await _choose(app, 'Xếp vào phòng', '302');
      server.beforeUpdate = () => _byOther(server, {'roomId': 12});
      await _press(app, _review);
      await _press(app, _save);
      expect(server.updateWrites.single.by, 'letan.2');
      _expectDialog(['Phòng 302 đã có đơn $_code']);
      await _press(app, _close);
      _expectText('Phòng 302 không còn trống ở giờ này');
      expect(server.booking(_waiting).unassigned, isTrue);
    });
  });

  group('Thiếu quyền:', () {
    qaTest('thiếu booking.update: không có nút', (tester) async {
      await _openDetail(
        tester,
        _server(permissions: _full.difference({permUpdate})),
      );
      expect(_button(_edit), findsNothing);
    });

    for (final code in [_code, _waiting]) {
      qaTest('thiếu money.view, đơn $code: không tiền, không đổi chỗ ở, dù máy '
          'chủ lỡ trả', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server(permissions: _full.difference({permMoney}))
          ..leakMoney = true
          ..leakPrice = true;
        final app = await _openForm(tester, server, code);
        _expectNo(app, _moneySigns);
        for (final label in ['Đổi phòng', 'Tiền phòng', 'Lý do chốt giá']) {
          expect(find.text(label), findsNothing);
        }
        expect(find.byTooltip('Thêm khách'), findsNothing);
        await _type(app, 'Tên khách', 'Khách Tên Mới');
        await _press(app, _review);
        _expectNo(app, _moneySigns);
        await _press(app, _save);
        _expectSaved(code);
        _expectNo(app, _moneySigns);
        expect(server.updateCalls.single.body, {
          'version': 1,
          'guestName': 'Khách Tên Mới',
        });
        expect(server.priceQuotes, isEmpty);
        expect(server.searches, isEmpty);
        handle.dispose();
      });
    }

    qaTest('thiếu guest.contact_view: không có ô, không lộ số, không gửi', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _full.difference({permContact}))
        ..leakContact = true;
      final app = await _openForm(tester, server);
      expect(_field('Số điện thoại'), findsNothing);
      await _type(app, 'Tên khách', 'Khách Tên Mới');
      await _press(app, _review);
      expect(_inDialog('Điện thoại'), findsNothing);
      _expectNo(app, [_phone]);
      await _press(app, _save);
      _expectSaved();
      _expectNo(app, [_phone]);
      expect(server.updateCalls.single.body.keys, ['version', 'guestName']);
      expect(server.booking(_code).phone, _phone);
      handle.dispose();
    });
  });

  group('Hai người cùng sửa:', () {
    qaTest('người kia lưu trước khi xem lại: không mở hộp, ô chưa đụng theo '
        'bản mới, ô đã đổi vẫn giữ', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Tên khách', 'Khách Tên Mới');
      _byOther(server, {'roomId': 12, 'note': 'Ghi chú máy khác'});
      await _press(app, _review);
      expect(_dialog, findsNothing);
      _expectAll([_conflict, 'Phòng 302', 'Tiền phòng của đơn 842.000 đ']);
      expect(_typed(tester, 'Tên khách'), 'Khách Tên Mới');
      expect(_typed(tester, 'Ghi chú'), 'Ghi chú máy khác');
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      expect(server.updateCalls.single.body, {
        'version': 2,
        'guestName': 'Khách Tên Mới',
      });
      final order = server.booking(_code);
      expect((order.roomId, order.note), (12, 'Ghi chú máy khác'));
    });

    qaTest('người kia lưu ngay lúc bấm Lưu: không ghi đè, đóng ra thì có bản '
        'mới, lưu lại bằng khoá mới', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '15:00', 1);
      server.beforeUpdate = () => _byOther(server, {'guestCount': 3});
      await _press(app, _review);
      await _press(app, _save);
      _expectDialog(['Đơn vừa được sửa ở nơi khác nên chưa lưu']);
      expect(_button(_resend), findsNothing);
      expect(server.booking(_code).checkOut, _at('12:00', 1).toUtc());
      await _press(app, _close);
      // Giá theo số khách của người kia và giờ của mình
      _expectAll([_conflict, 'Giá mới của hệ thống 842.000 đ']);
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      final [first, second] = server.updateCalls.toList();
      expect(first.key, isNot(second.key));
      expect(second.body, {
        'version': 2,
        'checkOutAt': _iso(_at('15:00', 1)),
        'roomCharge': 842000,
      });
      expect(server.booking(_code).guestCount, 3);
    });

    qaTest('người kia đổi số khách khi mình đã gõ giá: giá gõ bị bỏ thì phải '
        'nói, không nói là vẫn giữ', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Tiền phòng', '700000');
      await _type(app, 'Lý do chốt giá', 'Khách quen mẫu');
      _byOther(server, {'guestCount': 3});
      await _press(app, _review);
      expect(_dialog, findsNothing);
      if (_typed(tester, 'Tiền phòng') != '700.000' &&
          _typed(tester, 'Tiền phòng') != '700000') {
        expect(find.textContaining('ô bạn đã đổi vẫn giữ'), findsNothing);
      }
    });

    for (final atSave in [false, true]) {
      qaTest('đơn vừa bị huỷ ${atSave ? 'lúc bấm Lưu' : 'trước khi xem lại'}: '
          'không ghi, khoá form', (tester) async {
        final server = _server();
        final app = await _openForm(tester, server);
        await _type(app, 'Ghi chú', 'Khác');
        if (atSave) {
          server.beforeUpdate = () => _cancelByOther(server);
          await _press(app, _review);
          await _press(app, _save);
          await _press(app, _close);
        } else {
          _cancelByOther(server);
          await _press(app, _review);
        }
        expect(_dialog, findsNothing);
        _expectText(_locked);
        expect(server.updateWrites, isEmpty);
        await _goBack(app);
        expect(_bar('Đơn $_code'), findsOneWidget);
        expect(_button(_edit), findsNothing);
      });
    }

    qaTest('khách đang ở vừa trả phòng: không ghi, khoá form', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server, _staying);
      await _changeRoom(app, '302');
      await _press(app, _review);
      _expectDialog(['Khách đang ở, phải chuyển khách sang phòng mới']);
      server.checkOut(_staying);
      await _press(app, _save);
      await _press(app, _close);
      _expectText(_locked);
      expect(server.updateWrites, isEmpty);
      expect(server.booking(_staying).roomId, 15);
    });
  });

  group('Lưu xong thì màn khác có số mới:', () {
    qaTest('Tìm phòng sau khi đổi phòng', (tester) async {
      final server = _server();
      _screen(tester, const Size(800, 4000));
      final app = await QaApp.signedIn(tester, server);
      await _go(app, 'Tìm phòng');
      await _searchDefault(app);
      expect(_button('Đặt phòng 302'), findsOneWidget);
      expect(_button('Đặt phòng 301'), findsNothing);
      await _openFrom(app, 'Lịch phòng');
      await _press(app, _edit);
      await _changeRoom(app, '302');
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      await _goBack(app);
      await _go(app, 'Tìm phòng');
      expect(_button('Đặt phòng 302'), findsNothing);
      expect(_button('Đặt phòng 301'), findsOneWidget);
    });
  });

  group('Gia hạn đè đơn sau:', () {
    qaTest('nói trước ở form; vẫn lưu thì máy chủ từ chối, mở được đơn sau', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '20:00', 1);
      _expectText('Giờ trả đè lên đơn $_next, nhận lúc 18:00 ${_day(1)}');
      await _press(app, _review);
      await _press(app, _save);
      _expectDialog(['Phòng 301 đã có đơn $_next', '30 phút dọn']);
      expect(server.updateWrites, isEmpty);
      await _press(app, 'Mở đơn $_next');
      expect(_bar('Đơn $_next'), findsOneWidget);
      await _goBack(app);
      expect(_button(_review), findsOneWidget);
      // Đổi sang phòng khác thì được
      await _changeRoom(app, '302');
      expect(find.textContaining('Giờ trả đè lên'), findsNothing);
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      expect(server.booking(_code).roomId, 12);
    });
  });

  group('Mất câu trả lời:', () {
    qaTest('đã ghi, Gửi lại trong hộp: phiên bản chỉ tăng một', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _changeRoom(app, '302');
      await _press(app, _review);
      server.loseReplyOnce.add(_path());
      server.refuseWriteOnce = null;
      await _press(app, _save);
      _expectDialog([_uncertain]);
      server.expireAccessTokens();
      await _press(app, _resend);
      _expectSaved();
      final sent = server.updateCalls.toList();
      expect(sent.map((c) => c.key).toSet(), hasLength(1));
      expect(sent.map((c) => c.raw).toSet(), hasLength(1));
      expect(server.updateWrites, hasLength(1));
      expect(server.booking(_code).version, 2);
      app.expectNoReuse();
    });

    qaTest('đã ghi, đóng hộp: thấy bản mới, không còn gì để gửi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '15:00', 1);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      server.loseReplyOnce.add(_path());
      await _press(app, _save);
      await _press(app, _close);
      _expectText(_maybeSaved);
      await _press(app, _review);
      _expectText('Chưa có gì thay đổi.');
      await _goBack(app);
      expect(_dialog, findsNothing);
      expect(_button(_edit), findsOneWidget);
      _expectOneWrite(server, sends: 1);
    });

    // Máy chủ trả số như hồ sơ đang lưu, không như số vừa gõ
    qaTest('đã ghi số của hồ sơ có sẵn viết khác dấu cách: không ghi lần hai', (
      tester,
    ) async {
      final server = _server();
      server.customers = [
        ...server.customers,
        QaCustomer(72, 'Khách Mẫu Hai', phone: '000 000 0999'),
      ];
      final app = await _openForm(tester, server);
      await _type(app, 'Số điện thoại', '0000000999');
      await _press(app, _review);
      server.loseReplyOnce.add(_path());
      await _press(app, _save);
      await _press(app, _close);
      expect(server.booking(_code).customerId, 72);
      await _press(app, _review);
      if (_button(_save).evaluate().isNotEmpty) await _press(app, _save);
      expect(server.booking(_code).version, 2);
    });

    qaTest('chưa tới máy chủ, đóng rồi xem lại: gửi cùng khoá', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      server.dropRequestOnce.add(_path());
      await _press(app, _save);
      _expectDialog([_uncertain]);
      await _press(app, _close);
      _expectText(_unclear);
      await _goBack(app);
      _expectText('Lần gửi trước chưa rõ kết quả');
      await _press(app, 'Ở lại');
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      _expectOneWrite(server, sends: 2);
    });

    qaTest('đã ghi, ẩn rồi hiện app khi hộp còn mở, rồi đóng: nói có thể đã '
        'lưu, không giục gửi lại, ra được không bị hỏi', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      server.loseReplyOnce.add(_path());
      await _press(app, _save);
      await _reopen(app);
      expect(_dialog, findsOneWidget);
      await _press(app, _close);
      expect(server.booking(_code).version, 2);
      expect(find.textContaining(_conflict), findsNothing);
      expect(find.textContaining(_unclear), findsNothing);
      _expectText(_maybeSaved);
      await _goBack(app);
      expect(_dialog, findsNothing);
      expect(_button(_edit), findsOneWidget);
    });

    qaTest('đã ghi, ẩn rồi hiện app, Gửi lại trong hộp: vẫn một lần ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      server.loseReplyOnce.add(_path());
      await _press(app, _save);
      await _reopen(app);
      await _press(app, _resend);
      _expectSaved();
      _expectOneWrite(server, sends: 2);
    });
  });

  group('Quyền và phiên đổi giữa chừng:', () {
    for (final (permission, secrets) in [
      (permMoney, _moneySigns),
      (permContact, <Pattern>[_phone, '000 000 0555']),
      (permUpdate, <Pattern>['Khách Tên Mới']),
    ]) {
      qaTest('mất $permission khi hộp đang mở: hộp mất, không lộ, không gửi', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _openForm(tester, server);
        await _pickTime(app, 'Giờ trả', '15:00', 1);
        await _type(app, 'Số điện thoại', '000 000 0555');
        await _type(app, 'Tên khách', 'Khách Tên Mới');
        await _press(app, _review);
        expect(_dialog, findsOneWidget);
        await _setPermission(app, permission, false);
        expect(_dialog, findsNothing);
        _expectNo(app, secrets);
        expect(server.updateCalls, isEmpty);
        if (permission == permUpdate) {
          _expectText(_locked);
        } else {
          await _press(app, _review);
          await _press(app, _save);
          final body = server.updateCalls.single.body;
          expect(body['guestName'], 'Khách Tên Mới');
          for (final key in [
            if (permission == permMoney) ...['checkOutAt', 'roomCharge'],
            if (permission == permContact) 'phone',
          ]) {
            expect(body, isNot(contains(key)));
          }
          _expectNo(app, secrets);
        }
        handle.dispose();
      });
    }

    qaTest('mất quyền chốt giá khi hộp giá tay đang mở: về giá hệ thống', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _changeRoom(app, '302');
      await _type(app, 'Tiền phòng', '1000');
      await _type(app, 'Lý do chốt giá', 'Thử');
      await _press(app, _review);
      await _setPermission(app, permOverride, false);
      expect(_dialog, findsNothing);
      await _press(app, _review);
      await _press(app, _save);
      _expectSaved();
      expect(server.updateCalls.single.body, {
        'version': 1,
        'roomId': 12,
        'roomCharge': 842000,
      });
    });

    qaTest('mất quyền sửa lúc lệnh đang bay: đã ghi một lần, nói có thể đã '
        'lưu', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      final gate = _holdUpdate(server);
      await _press(app, _save);
      await _setPermission(app, permUpdate, false);
      _expectText(_locked);
      _expectText('có thể đã được lưu');
      gate.complete();
      await app.settle();
      expect(server.booking(_code).version, 2);
      expect(_button(_review), findsNothing);
      expect(tester.takeException(), isNull);
    });

    qaTest('mất quyền xem tiền lúc lệnh đang bay: không lộ, nói có thể đã lưu, '
        'không ghi lần hai', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '15:00', 1);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      final gate = _holdUpdate(server);
      await _press(app, _save);
      await _setPermission(app, permMoney, false);
      expect(_dialog, findsNothing);
      _expectNo(app, _moneySigns);
      gate.complete();
      await app.settle();
      _expectText(_maybeSaved);
      _expectNo(app, _moneySigns);
      await _press(app, _review);
      _expectText('Chưa có gì thay đổi.');
      _expectOneWrite(server, sends: 1);
      handle.dispose();
    });

    qaTest('hết phiên khi hộp đang mở, người khác vào: không còn gì của người '
        'trước', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Tên khách', 'Khách Tên Mới');
      await _press(app, _review);
      server.revokeAllSessions();
      await _reopen(app);
      expect(loginButton, findsOneWidget);
      _expectNo(app, ['Khách Tên Mới', _phone, _guest, _note]);
      await app.logIn(server.users.last);
      expect(_dialog, findsNothing);
      _expectNo(app, ['Khách Tên Mới', _phone, _note]);
      expect(server.updateCalls, isEmpty);
      handle.dispose();
    });

    qaTest('đăng xuất từ form đang sửa dở: ra được, không hỏi, không gửi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Tên khách', 'Khách Tên Mới');
      await tester.ensureVisible(find.byTooltip('Tài khoản').last);
      await app.tap(find.byTooltip('Tài khoản').last);
      await app.tap(find.text('Đăng xuất'));
      expect(loginButton, findsOneWidget);
      expect(_dialog, findsNothing);
      expect(server.updateCalls, isEmpty);
      expect(app.allText, isNot(contains('Khách Tên Mới')));
    });

    qaTest('phiên bị khoá khi lệnh đang bay: về đăng nhập, không lỗi', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _type(app, 'Ghi chú', 'Khác');
      await _press(app, _review);
      final gate = _holdUpdate(server);
      await _press(app, _save);
      server.revokeAllSessions();
      await _reopen(app);
      gate.complete();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(_dialog, findsNothing);
      expect(server.updateWrites, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    qaTest('ẩn rồi hiện app: giữ ô đang sửa, đọc lại đơn và giá', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _changeRoom(app, '302');
      await _type(app, 'Tên khách', 'Khách Tên Mới');
      server.room(12).price = 870000;
      await _reopen(app);
      _expectText('Giá mới của hệ thống 870.000 đ');
      expect(_typed(tester, 'Tiền phòng'), '870.000');
      expect(_typed(tester, 'Tên khách'), 'Khách Tên Mới');
      expect(_enabled(tester, _review), isTrue);
      await _goBack(app);
      _expectText('Bỏ thay đổi đang nhập?');
    });

    // Giờ trả trước giờ nhận thì máy chủ chắc chắn từ chối
    qaTest('giờ đang chọn chưa hợp lệ: ẩn rồi hiện app không hỏi giá', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _pickTime(app, 'Giờ trả', '10:00');
      expect(server.priceQuotes, isEmpty);
      await _reopen(app);
      expect(server.priceQuotes, isEmpty);
    });
  });

  group('Khổ màn, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    for (final size in const [Size(360, 640), Size(640, 360)]) {
      qaTest('${size.width.round()}x${size.height.round()}, chữ 200%, bàn '
          'phím mở: sửa, xem lại, gửi lại được, đủ chữ', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _openForm(tester, server);
        _screen(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await app.settle();
        _expectNoClipped(tester);
        await _press(app, 'Đổi phòng');
        await _choose(app, 'Phòng mới', '302');
        tester.view.viewInsets = FakeViewPadding(
          bottom: size.width > size.height ? 180 : 280,
        );
        await app.settle();
        for (final (label, text) in [
          ('Tiền phòng', '700000'),
          ('Lý do chốt giá', 'Khách quen mẫu'),
          ('Tên khách', 'Khách Tên Mới'),
          ('Số điện thoại', '000 000 0555'),
          ('Ghi chú', 'Khác'),
        ]) {
          await tester.ensureVisible(_field(label));
          await tester.showKeyboard(_field(label));
          await app.settle();
          await tester.enterText(_field(label), text);
          await app.settle();
          expect(_field(label).hitTestable(), findsOneWidget, reason: label);
          _expectNoClipped(tester);
        }
        await tester.ensureVisible(_button(_review));
        await app.settle();
        expect(_button(_review).hitTestable(), findsOneWidget);
        tester.view.resetViewInsets();
        await app.settle();
        await _press(app, _review);
        _expectNoClipped(tester);
        server.loseReplyWhen = _isUpdate;
        await _press(app, _save);
        final error = tester.getRect(find.textContaining(_uncertain));
        expect(error.top, greaterThanOrEqualTo(0));
        expect(error.bottom, lessThanOrEqualTo(size.height));
        await _press(app, _resend);
        _expectOneWrite(server, sends: 2);
        expect(app.allSemantics, contains('Đã lưu thay đổi của đơn $_code'));
        _expectNoClipped(tester);
        handle.dispose();
      });
    }

    qaTest('mọi ô có tên, vùng chạm đủ 48 dp, giá cũ và mới đọc được', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final app = await _openForm(tester, _server());
      await _changeRoom(app, '302');
      final labels = _tappables(tester);
      for (final label in [
        ...['Phòng mới', 'Giờ nhận', 'Giờ trả', 'Bớt khách', 'Thêm khách'],
        ...['Tiền phòng', 'Tên khách', 'Số điện thoại', 'Nguồn khách'],
        ...['Ghi chú', _review],
      ]) {
        expect(labels, contains(contains(label)), reason: label);
      }
      for (final text in ['Giá cũ của đơn 650.000', 'hệ thống 842.000']) {
        expect(app.allSemantics, contains(text));
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await _press(app, _review);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}
