// QA F013: khoá phòng, mở khoá trong Lịch phòng. Chạy cả app thật với máy chủ
// giả chép RoomLockController, RoomLockService. Mã đơn, tên khách đều là giả.
//
// App lấy giờ máy thật nên các ca chạy cả app dùng ngày mai (+1). Ca cần giờ
// chính xác thì dựng riêng màn lịch với đồng hồ đặt được.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_calendar_page.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts, testApp;
import 'qa_app.dart';
import 'qa_server.dart';

const _path = '/api/room-locks';
const _full = {
  ...{permShort, permFull, permBooking, permCreate, permClean, permDirty},
  ...{permMoney, permContact, permPay},
};

/// Quản lý nhóm dọn: xem lịch, không khoá được.
const _cleaningLead = {
  ...{permShort, permClean, permDirty, permGuestName},
  ...{permBooking, permAllTasks},
};

const _lockLabel = 'Khoá phòng';
const _unlockLabel = 'Mở khoá';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _again = 'Sửa lại';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _maybe = 'có thể đã được ghi';
const _changed = 'Quyền của bạn vừa thay đổi';
const _overlapText = 'Phòng 301 đã bị khoá trùng khoảng này.';

/// [time] `HH:mm` giờ Việt Nam của ngày cách hôm nay [days] ngày.
DateTime _on(int days, String time) =>
    DateTime.parse('${todayInVietnam(days)}T$time:00+07:00');

/// Giờ Việt Nam tháng 12/2026, `ddTHH:mm`.
DateTime _at(String stamp) => DateTime.parse('2026-12-$stamp:00+07:00');

/// `dd/MM/yyyy` của ngày cách hôm nay [days] ngày.
String _dmy(int days) => todayInVietnam(days).split('-').reversed.join('/');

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
  bool unassigned = false,
}) => QaBooking(
  code,
  roomId,
  checkIn: from,
  checkOut: to,
  status: status,
  unassigned: unassigned,
  guestName: 'Khách Mẫu $code',
);

/// 301 trống; 302 có đơn từ 14:00 ngày mai; 303 khoá sáng mai; 304 giữ cho
/// khách bốn ngày; 305 ngừng bán, đang khoá; 501 ở cơ sở 2.
QaServer _server({Set<String> permissions = _full}) =>
    QaServer(users: [_user(1, permissions), _user(2, _full)])
      ..rooms = [
        for (var i = 1; i <= 4; i++) QaRoom(i, '30$i', 'CLEAN', price: 500000),
        QaRoom(5, '305', 'CLEAN', salesSuspended: true),
        QaRoom(6, '501', 'CLEAN', facilityId: 2, price: 500000),
      ]
      ..bookings = [_order(402, 2, _on(1, '14:00'), _on(2, '12:00'))]
      ..locks = [
        QaLock(3, _on(1, '08:00'), _on(1, '12:00'), kind: 'MAINTENANCE'),
        QaLock(
          4,
          _on(-1, '09:30'),
          _on(3, '18:15'),
          kind: 'GUEST_HOLD',
          note: 'Giữ cho đoàn mẫu',
        ),
        QaLock(5, _on(1, '10:00'), _on(1, '11:00')),
      ];

typedef _Case = ({
  String name,
  int roomId,
  String label,
  String method,
  String path,
  int status,
  String action,
  String done,
});

const _Case _lock = (
  name: 'khoá',
  roomId: 1,
  label: _lockLabel,
  method: 'POST',
  path: _path,
  status: 201,
  action: 'ROOM_LOCKED',
  done: 'Đã khoá phòng 301',
);
const _Case _unlock = (
  name: 'mở khoá',
  roomId: 3,
  label: _unlockLabel,
  method: 'DELETE',
  path: '$_path/1',
  status: 204,
  action: 'ROOM_UNLOCKED',
  done: 'Đã mở khoá phòng 303',
);
const _cases = [_lock, _unlock];

final _bar = find.widgetWithText(AppBar, 'Lịch phòng');
final _dialog = find.byType(AlertDialog);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);
Finder _inDialog(Finder f) => find.descendant(of: _dialog, matching: f);
Finder _card(int roomId) => find.byKey(ValueKey(roomId));
Finder _onCard(int roomId, String label) =>
    find.descendant(of: _card(roomId), matching: _button(label));
Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void _bigText(WidgetTester tester) {
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
  expect(find.widgetWithText(AppBar, label), findsOneWidget);
}

Future<void> _nextDay(QaApp app) => app.tap(find.byTooltip('Ngày sau'));

/// Mở app rồi vào Lịch phòng ngày mai.
Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, {
  Size size = const Size(800, 5000),
  Finder? landing,
}) async {
  _screen(tester, size);
  final app = await QaApp.signedIn(tester, server, landing: landing);
  await _go(app, 'Lịch phòng');
  await _nextDay(app);
  return app;
}

/// Riêng màn lịch với đồng hồ [now], phiên và tầng gọi mạng vẫn là thật.
Future<QaApp> _openAt(
  WidgetTester tester,
  QaServer server,
  DateTime Function() now,
) async {
  _screen(tester, const Size(800, 3000));
  server.wallClock = now;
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

QaServer _december({
  List<QaBooking> bookings = const [],
  List<QaLock> locks = const [],
}) => QaServer(users: [_user(1, _full)])
  ..rooms = [QaRoom(1, '301', 'CLEAN')]
  ..bookings = [...bookings]
  ..locks = [...locks];

/// Bấm nút trên thẻ phòng, chờ hộp.
Future<void> _ask(QaApp app, _Case c) async {
  final button = _onCard(c.roomId, c.label);
  await app.tester.ensureVisible(button);
  await app.tap(button);
  expect(_dialog, findsOneWidget);
}

Future<void> _press(QaApp app, String label) async {
  final button = _inDialog(_button(label));
  await app.tester.ensureVisible(button);
  await app.tap(button);
}

const _start = 0, _end = 1;

Finder _stampButton(int which) =>
    _inDialog(find.byType(OutlinedButton)).at(which);

/// Gõ [day] `dd/MM/yyyy` và [time] `HH:mm` vào ô Bắt đầu hay Kết thúc.
Future<void> _setStamp(QaApp app, int which, String day, String time) async {
  final tester = app.tester;
  Finder inside(Type picker, Finder f) =>
      find.descendant(of: find.byType(picker), matching: f);
  await app.tap(_stampButton(which));
  await app.tap(find.byIcon(Icons.edit_outlined));
  await tester.enterText(inside(DatePickerDialog, find.byType(TextField)), day);
  await app.tap(find.text('OK'));
  await app.tap(find.byIcon(Icons.keyboard_outlined));
  final [hour, minute] = time.split(':');
  final boxes = inside(TimePickerDialog, find.byType(TextField));
  await tester.enterText(boxes.first, hour);
  await tester.enterText(boxes.last, minute);
  await app.tap(find.text('OK'));
  expect(
    find.descendant(of: _stampButton(which), matching: find.text('$day $time')),
    findsOneWidget,
  );
}

void _expectStamps(String start, String end) {
  for (final (i, text) in [start, end].indexed) {
    expect(
      find.descendant(of: _stampButton(i), matching: find.text(text)),
      findsOneWidget,
    );
  }
}

void _reopen(QaApp app) => app
  ..background()
  ..foreground();

/// Giữ câu trả lời của lệnh khoá, mở khoá kế tiếp.
Completer<void> _holdLock(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || !c.path.startsWith(_path)) return null;
    held = true;
    return gate;
  };
  return gate;
}

void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget);
void _expectNoText(String part) =>
    expect(find.textContaining(part), findsNothing);

/// Mọi lần gửi giống hệt nhau, và máy chủ chỉ ghi một lần.
void _expectSentOnce(QaServer server, _Case c, {required int sends}) {
  final sent = server.lockCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((s) => (s.method, s.path)).toSet(), {(c.method, c.path)});
  expect(sent.map((s) => s.key).toSet(), hasLength(1));
  expect(sent.first.key, isNotNull);
  expect(sent.map((s) => s.raw).toSet(), hasLength(1));
  expect(
    [for (final w in server.lockWrites) (w.action, w.by)],
    [(c.action, 'user:letan.1')],
  );
}

/// Lịch đang hiện đúng với kết quả đã ghi.
void _expectOnCalendar(_Case c) => expect(
  _onCard(c.roomId, _unlockLabel),
  c == _lock ? findsOneWidget : findsNothing,
);

Map<String, Object?> _body(QaCall call) =>
    (jsonDecode(call.raw) as Map).cast<String, Object?>();

Matcher _instant(DateTime t) =>
    predicate((v) => DateTime.parse(v! as String).isAtSameMomentAs(t), '$t');

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    Map<String, Object?> body(
      List<int> rooms,
      DateTime from,
      DateTime to, {
      Object? note,
      Object? kind = 'OTHER',
    }) => {
      'roomIds': rooms,
      'startsAt': from.toUtc().toIso8601String(),
      'endsAt': to.toUtc().toIso8601String(),
      'kind': kind,
      'note': note,
    };
    (int, Map<String, Object?>) post(
      Map<String, Object?> body, {
      String? key,
      QaUser? by,
    }) {
      final (status, json) = server.act(
        by ?? user,
        'POST',
        _path,
        body: body,
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    test('201 kèm items theo mã phòng; được tất cả hoặc không phòng nào', () {
      final (from, to) = (_on(1, '01:00'), _on(1, '02:00'));
      expect(codeOf(post(body([1, 4], from, to))), (409, 'ROOM_LOCK_OVERLAP'));
      expect(codeOf(post(body([1, 99], from, to))), (404, 'NOT_FOUND'));
      expect(server.lockWrites, isEmpty);
      final (status, json) = post(body([6, 1], from, to, note: '  Ghi chú  '));
      expect(status, 201);
      final items = (json['items']! as List).cast<Map<String, Object?>>();
      expect([for (final i in items) i['roomId']], [1, 6]);
      expect(items.first['note'], 'Ghi chú');
      expect(items.first['createdBy'], 'user:letan.1');
      expect(server.lockWrites, hasLength(2));
    });

    test('quyền xét trước thân; thân sai 400; luật sai 422', () {
      final (from, to) = (_on(1, '01:00'), _on(1, '02:00'));
      user.permissions = {..._cleaningLead};
      expect(codeOf(post(const {})), (403, 'FORBIDDEN'));
      expect(server.act(user, 'DELETE', '$_path/1').$1, 403);
      user.permissions = {..._full};
      for (final bad in [
        body([], from, to),
        body([for (var i = 1; i <= 51; i++) i], from, to),
        body([1], from, to, kind: 'KHAC'),
        body([1], from, to, note: 'x' * 501),
        {
          ...body([1], from, to),
          'endsAt': null,
        },
      ]) {
        expect(codeOf(post(bad)), (400, 'VALIDATION_FAILED'));
      }
      server.rooms.add(QaRoom(7, '501A', 'CLEAN', parentId: 6));
      final long = from.add(const Duration(days: 366));
      for (final bad in [
        body([1, 1], from, to),
        body([1], from, from),
        body([1], from, long.add(const Duration(seconds: 1))),
        body([6], from, to),
      ]) {
        expect(codeOf(post(bad)), (422, 'INVALID'));
      }
      expect(post(body([1], from, long, note: 'x' * 500)).$1, 201);
    });

    test('trùng đơn tính cả giờ dọn sau đơn; chạm mép thì được; đơn huỷ, '
        'không đến, chưa xếp không chặn', () {
      final gap = (_on(2, '12:00'), _on(2, '13:00'));
      final (status, json) = post(body([2], gap.$1, gap.$2));
      expect(status, 409);
      expect(json['code'], 'ROOM_LOCK_ORDER_OVERLAP');
      expect(
        json['message'],
        'Phòng 302 đã có đơn 402 từ 14:00 ${_dmy(1)} đến 12:00 ${_dmy(2)}, '
        'không khoá được.',
      );
      expect(json['details'], {'roomId': 2, 'orderCode': 402});
      expect(post(body([2], _on(2, '12:30'), gap.$2)).$1, 201);
      expect(post(body([2], _on(1, '13:00'), _on(1, '14:00'))).$1, 201);
      server.bookings = [
        _order(1, 1, _on(1, '01:00'), _on(1, '05:00'), status: 'CANCELLED'),
        _order(2, 1, _on(1, '01:00'), _on(1, '05:00'), status: 'NO_SHOW'),
        _order(3, 1, _on(1, '01:00'), _on(1, '05:00'), unassigned: true),
      ];
      expect(post(body([1], _on(1, '01:00'), _on(1, '05:00'))).$1, 201);
    });

    test('trùng khoá: chạm mép được, khoá đã gỡ không chặn', () {
      (int, Object?) at(String from, String to) =>
          codeOf(post(body([3], _on(1, from), _on(1, to))));
      expect(at('11:59', '13:00'), (409, 'ROOM_LOCK_OVERLAP'));
      expect(at('12:00', '13:00').$1, 201);
      expect(server.act(user, 'DELETE', '$_path/1').$1, 204);
      expect(at('08:00', '12:00').$1, 201);
    });

    test('khoá chống trùng gắn người gọi, đường dẫn, thân; bị từ chối thì '
        'không lưu', () {
      const key = 'khoa-mau-1';
      final one = body([1], _on(1, '01:00'), _on(1, '02:00'));
      final first = post(one, key: key);
      final id = ((first.$2['items']! as List).first as Map)['id'];
      expect(server.act(user, 'DELETE', '$_path/$id', key: key).$1, 204);
      final again = post(one, key: key);
      expect(again.$1, 201);
      expect(jsonEncode(again.$2), jsonEncode(first.$2));
      expect(server.lockWrites, hasLength(2));
      expect(codeOf(post({...one, 'note': 'Khác'}, key: key)), (
        422,
        'IDEMPOTENCY_KEY_REUSED',
      ));
      expect(post(one, key: key, by: server.users.last).$1, 201);
      expect(codeOf(post(one, key: 'khoa-mau-2')), (409, 'ROOM_LOCK_OVERLAP'));
      server.act(user, 'DELETE', '$_path/${server.locks.length}');
      expect(post(one, key: 'khoa-mau-2').$1, 201);
      expect(codeOf(post(one, key: 'ngan')), (400, 'IDEMPOTENCY_KEY_INVALID'));
    });

    test('mở khoá: gọi lại vẫn 204, chỉ ghi một lần; không có thì 404', () {
      expect(server.act(user, 'DELETE', '$_path/1'), (204, null));
      expect(server.act(server.users.last, 'DELETE', '$_path/1').$1, 204);
      expect(server.lockWrites, hasLength(1));
      expect(server.act(user, 'DELETE', '$_path/99').$1, 404);
    });

    test('Tìm phòng bỏ phòng đang khoá, tính cả giờ dọn sau khách mới', () {
      List<Object?> free(String from, String to) => [
        for (final r
            in (server
                        .act(
                          user,
                          'GET',
                          '/api/availability',
                          query: {
                            'checkInAt': qaInstant(_on(1, from)),
                            'checkOutAt': qaInstant(_on(1, to)),
                          },
                        )
                        .$2!
                    as Map)['rooms']!
                as List)
          (r as Map)['roomCode'],
      ];
      expect(free('05:00', '07:30'), ['301', '302', '303', '501']);
      expect(free('05:00', '07:31'), ['301', '302', '501']);
      expect(free('12:00', '13:00'), ['301', '302', '303', '501']);
      server.act(user, 'DELETE', '$_path/1');
      expect(free('08:00', '11:00'), contains('303'));
    });
  });

  group('K1: nút:', () {
    qaTest('đủ quyền: phòng ngừng bán không khoá được, khoá cũ mở được; hôm '
        'qua chỉ xem', (tester) async {
      final app = await _open(tester, _server());
      for (final id in [1, 2, 3, 4, 6]) {
        expect(_onCard(id, _lockLabel), findsOneWidget, reason: 'phòng $id');
      }
      expect(_onCard(5, _lockLabel), findsNothing);
      for (final id in [3, 4, 5]) {
        expect(_onCard(id, _unlockLabel), findsOneWidget, reason: 'phòng $id');
      }
      await app.tap(find.byTooltip('Ngày trước'));
      await app.tap(find.byTooltip('Ngày trước'));
      expect(_card(4), findsOneWidget);
      expect(_button(_lockLabel), findsNothing);
      expect(_button(_unlockLabel), findsNothing);
    });

    qaTest('quản lý nhóm dọn: thấy khoá, không có nút nào', (tester) async {
      await _open(
        tester,
        _server(permissions: _cleaningLead),
        landing: roomsBar,
      );
      expect(_card(3), findsOneWidget);
      expect(_button(_lockLabel), findsNothing);
      expect(_button(_unlockLabel), findsNothing);
    });
  });

  group('Khoá và mở khoá:', () {
    qaTest('K2, K10: đúng thân, một lần ghi; Lịch phòng và Tìm phòng mất '
        'phòng, mở khoá thì có lại', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      Future<void> search({bool first = false}) async {
        await _go(app, 'Tìm phòng');
        if (first) {
          for (var i = 0; i < 2; i++) {
            await app.tap(find.text('Chọn ngày và giờ').first);
            await app.tap(find.text('OK'));
            await app.tap(find.text('OK'));
          }
        }
        // Trở lại thẻ thì app tự tìm lại theo điều kiện cũ
        if (first) {
          await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
        }
        expect(find.textContaining('Phòng 302'), findsOneWidget);
      }

      await search(first: true);
      expect(find.textContaining('Phòng 301'), findsOneWidget);
      await _go(app, 'Lịch phòng');

      await _ask(app, _lock);
      _expectStamps('${_dmy(1)} 00:00', '${_dmy(2)} 00:00');
      _expectText('Khoá 1 ngày');
      final before = server.calendars.length;
      await _press(app, _lockLabel);
      expect(_dialog, findsNothing);
      _expectText('Đã khoá phòng 301 từ 00:00 ${_dmy(1)} đến 00:00 ${_dmy(2)}');
      _expectSentOnce(server, _lock, sends: 1);
      final sent = _body(server.lockCalls.single);
      expect(sent.keys.toSet(), {
        ...{'roomIds', 'startsAt', 'endsAt', 'kind', 'note'},
      });
      expect(sent['roomIds'], [1]);
      expect(sent['kind'], 'MAINTENANCE');
      expect(sent['note'], isNull);
      expect(sent['startsAt'], _instant(_on(1, '00:00')));
      expect(sent['endsAt'], _instant(_on(2, '00:00')));
      expect(server.calendars.length, greaterThan(before));
      expect(server.calendars.last.query['from'], todayInVietnam(1));
      _expectOnCalendar(_lock);

      await search();
      expect(find.textContaining('Phòng 301'), findsNothing);
      await _go(app, 'Lịch phòng');
      await app.tap(_onCard(1, _unlockLabel));
      await _press(app, _unlockLabel);
      _expectText('Đã mở khoá phòng 301');
      expect(_onCard(1, _unlockLabel), findsNothing);
      await search();
      expect(find.textContaining('Phòng 301'), findsOneWidget);
    });

    qaTest('loại và ghi chú gửi đúng, bỏ khoảng trắng thừa; chỉ nhắc ghi chú '
        'cho khoá Khách đặt', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      _expectNoText('Đừng ghi số điện thoại');
      await app.tap(find.widgetWithText(ChoiceChip, 'Khách đặt'));
      _expectText('Đừng ghi số điện thoại');
      await tester.enterText(
        _inDialog(find.byType(TextField)),
        '  Giữ cho đơn mẫu \n',
      );
      await _press(app, _lockLabel);
      final sent = _body(server.lockCalls.single);
      expect((sent['kind'], sent['note']), ('GUEST_HOLD', 'Giữ cho đơn mẫu'));
      expect(
        find.descendant(
          of: _card(1),
          matching: find.textContaining('Giữ cho đơn mẫu'),
        ),
        findsOneWidget,
      );
    });

    qaTest('đang lọc Trống cả ngày ở cơ sở 1: khoá xong phòng rời danh sách, '
        'giữ bộ lọc và ngày', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(find.text('Tất cả cơ sở'));
      await app.tap(find.widgetWithText(ListTile, 'Cơ sở Mẫu Một'));
      await app.tap(find.textContaining('Trống cả ngày ('));
      expect(_card(1), findsOneWidget);
      await _ask(app, _lock);
      expect(_inDialog(find.text('Cơ sở Mẫu Một')), findsOneWidget);
      await _press(app, _lockLabel);
      _expectText(_lock.done);
      expect(_card(1), findsNothing);
      expect(find.text('Trống cả ngày (0)'), findsOneWidget);
      expect(server.calendars.last.query['facilityId'], '1');
    });

    qaTest('K11: khoá ba ngày: hiện ở mọi ngày, hộp mở nêu đủ khoảng, mở là '
        'mở cả khoảng', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      await _setStamp(app, _end, _dmy(4), '09:30');
      _expectText('Khoá 3 ngày 9 giờ 30 phút');
      await _press(app, _lockLabel);
      _expectText('Đã khoá phòng 301 từ 00:00 ${_dmy(1)} đến 09:30 ${_dmy(4)}');
      for (var day = 2; day <= 4; day++) {
        await _nextDay(app);
        expect(_onCard(1, _unlockLabel), findsOneWidget, reason: 'ngày +$day');
      }
      await app.tap(_onCard(1, _unlockLabel));
      expect(_inDialog(find.text('Từ 00:00 ${_dmy(1)}')), findsOneWidget);
      expect(_inDialog(find.text('Đến 09:30 ${_dmy(4)}')), findsOneWidget);
      expect(_inDialog(find.textContaining('letan.1')), findsOneWidget);
      await _press(app, _unlockLabel);
      for (var day = 4; day >= 1; day--) {
        expect(_onCard(1, _unlockLabel), findsNothing, reason: 'ngày +$day');
        await app.tap(find.byTooltip('Ngày trước'));
      }
    });

    qaTest('K11: khoá Khách đặt: nhắc bán được cho người khác; Huỷ thì không '
        'gửi', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_onCard(4, _unlockLabel));
      _expectText('Mở khoá là bán được cho người khác');
      expect(_inDialog(find.text('Từ 09:30 ${_dmy(-1)}')), findsOneWidget);
      expect(_inDialog(find.text('Đến 18:15 ${_dmy(3)}')), findsOneWidget);
      expect(_inDialog(find.text('Ghi chú: Giữ cho đoàn mẫu')), findsOneWidget);
      await _press(app, 'Huỷ');
      expect(_dialog, findsNothing);
      expect(server.lockCalls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(
        tester.widget<OutlinedButton>(_onCard(4, _unlockLabel)).enabled,
        isTrue,
      );
    });
  });

  group('K6, K7, K8: mạng và gửi lại:', () {
    for (final c in _cases) {
      qaTest('${c.name}: bấm đúp nút trên thẻ và nút gửi: một hộp, một lệnh', (
        tester,
      ) async {
        final server = _server();
        final app = await _open(tester, server);
        final button = _onCard(c.roomId, c.label);
        await tester.tap(button);
        await tester.tap(button);
        await app.settle();
        expect(_dialog, findsOneWidget);
        final send = _inDialog(_button(c.label));
        await tester.tap(send);
        await tester.tap(send, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 5));
        await tester.tap(_inDialog(find.byType(FilledButton)));
        await app.settle();
        expect(_dialog, findsNothing);
        _expectSentOnce(server, c, sends: 1);
        _expectText(c.done);
      });

      for (final before in [true, false]) {
        qaTest('${c.name}: mất mạng ${before ? 'trước' : 'sau'} khi máy chủ '
            'ghi: chưa báo xong, gửi lại cùng khoá, ghi một lần', (
          tester,
        ) async {
          final server = _server();
          final app = await _open(tester, server);
          await _ask(app, c);
          (before ? server.dropRequestOnce : server.loseReplyOnce).add(c.path);
          await _press(app, c.label);
          expect(_dialog, findsOneWidget);
          _expectText(_uncertain);
          _expectNoText(c.done);
          expect(server.lockWrites, hasLength(before ? 0 : 1));
          await _press(app, _resend);
          expect(_dialog, findsNothing);
          _expectText(c.done);
          _expectSentOnce(server, c, sends: 2);
          expect(server.lockCalls.last.status, c.status);
          _expectOnCalendar(c);
        });
      }

      qaTest('${c.name}: mất câu trả lời rồi Đóng: nói có thể đã ghi, lịch '
          'cho thấy sự thật', (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, c);
        server.loseReplyOnce.add(c.path);
        await _press(app, c.label);
        await _press(app, _close);
        _expectText(_maybe);
        _expectNoText(c.done);
        _expectSentOnce(server, c, sends: 1);
        _expectOnCalendar(c);
      });

      qaTest('${c.name}: token hết hạn giữa lệnh: làm mới, gửi lại cùng khoá', (
        tester,
      ) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, c);
        final refreshed = server.refreshes.length;
        server.expireAccessTokens();
        await _press(app, c.label);
        expect(server.refreshes.length, refreshed + 1);
        expect(server.lockCalls.map((s) => s.status), [401, c.status]);
        _expectSentOnce(server, c, sends: 2);
        _expectText(c.done);
        app.expectNoReuse();
      });

      for (final refusal in QaRefusal.values) {
        qaTest('${c.name}: máy chủ trả ${refusal.name}: gửi lại cùng khoá', (
          tester,
        ) async {
          final server = _server();
          final app = await _open(tester, server);
          await _ask(app, c);
          server.refuseWriteOnce = refusal;
          await _press(app, c.label);
          _expectNoText(c.done);
          _expectText(switch (refusal) {
            QaRefusal.busy => 'Hệ thống đang bận',
            QaRefusal.inProgress => 'đang được xử lý',
            QaRefusal.internal => _uncertain,
          });
          await _press(app, _resend);
          _expectSentOnce(server, c, sends: 2);
          _expectText(c.done);
        });
      }
    }

    qaTest('mất câu trả lời, rồi token cũng hết hạn: vẫn cùng khoá, ghi một '
        'lần', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      server.loseReplyOnce.add(_path);
      await _press(app, _lockLabel);
      server.expireAccessTokens();
      await _press(app, _resend);
      expect(server.lockCalls.map((s) => s.status), [201, 401, 201]);
      _expectSentOnce(server, _lock, sends: 3);
    });

    qaTest('chờ quá 20 giây: không đóng được khi đang gửi, hết hạn thì cho '
        'gửi lại; ô nhập bị khoá', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      final gate = _holdLock(server);
      await _press(app, _lockLabel);
      _expectText('Đang gửi');
      await tester.binding.handlePopRoute();
      await app.settle();
      expect(_dialog, findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      await app.settle();
      _expectText(_uncertain);
      expect(
        tester.widget<OutlinedButton>(_stampButton(_start)).enabled,
        isFalse,
      );
      expect(
        tester.widget<TextField>(_inDialog(find.byType(TextField))).enabled,
        isFalse,
      );
      await _press(app, _resend);
      gate.complete();
      await app.settle();
      _expectSentOnce(server, _lock, sends: 2);
      _expectText(_lock.done);
    });

    qaTest('mất câu trả lời, người khác mở khoá, gửi lại: không báo là đang '
        'khoá', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      server.loseReplyOnce.add(_path);
      await _press(app, _lockLabel);
      server.act(server.users.last, 'DELETE', '$_path/${server.locks.length}');
      await _press(app, _resend);
      _expectNoText(_lock.done);
      _expectText('vừa được người khác mở');
      expect(_onCard(1, _unlockLabel), findsNothing);
      expect(server.lockWrites, hasLength(2));
    });

    qaTest('mất mạng lúc bấm nút trên thẻ: không mở hộp trên lịch cũ', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      server.offline = true;
      for (final c in _cases) {
        await app.tap(_onCard(c.roomId, c.label));
        expect(_dialog, findsNothing);
        _expectText('Chưa tải lại được lịch');
      }
      server.offline = false;
      await _ask(app, _lock);
      expect(server.lockCalls, isEmpty);
    });

    qaTest(
      'ghi xong nhưng không tải lại được lịch: nói máy chủ đã nhận, lịch báo '
      'cũ',
      (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, _lock);
        server.down.add('/api/room-calendar');
        await _press(app, _lockLabel);
        _expectText('Máy chủ đã nhận lệnh khoá phòng 301');
        _expectNoText(_lock.done);
        _expectText('Chưa cập nhật được');
        expect(_onCard(1, _unlockLabel), findsNothing);
        _expectSentOnce(server, _lock, sends: 1);
      },
    );
  });

  group('K5, K9: máy chủ từ chối, hai người cùng làm:', () {
    qaTest('đơn mới vừa vào: câu máy chủ, không báo đã khoá; Sửa lại giữ nội '
        'dung, khoá mới', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      await app.tap(find.widgetWithText(ChoiceChip, 'Khác'));
      await tester.enterText(_inDialog(find.byType(TextField)), 'Ghi chú A');
      server.bookings.add(_order(450, 1, _on(1, '09:00'), _on(1, '12:00')));
      await _press(app, _lockLabel);
      _expectText(
        'Phòng 301 đã có đơn 450 từ 09:00 ${_dmy(1)} đến 12:00 ${_dmy(1)}, '
        'không khoá được.',
      );
      _expectNoText(_lock.done);
      expect(_inDialog(_button(_resend)), findsNothing);
      await _press(app, _again);
      expect(_dialog, findsOneWidget);
      expect(find.text('Ghi chú A'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Khác'))
            .selected,
        isTrue,
      );
      _expectStamps('${_dmy(1)} 00:00', '${_dmy(2)} 00:00');
      // Hết giờ khách lúc 12:00, còn 30 phút dọn
      await _setStamp(app, _start, _dmy(1), '12:30');
      await _press(app, _lockLabel);
      _expectText('Đã khoá phòng 301 từ 12:30');
      expect(server.lockCalls.map((c) => c.status), [409, 201]);
      expect(server.lockCalls.map((c) => c.key).toSet(), hasLength(2));
      expect(server.lockWrites, hasLength(1));
    });

    qaTest(
      'trùng đơn rồi Đóng: lịch đã có đơn mới, không câu nào nói đã khoá',
      (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, _lock);
        server.bookings.add(_order(450, 1, _on(1, '09:00'), _on(1, '12:00')));
        await _press(app, _lockLabel);
        await _press(app, _close);
        _expectNoText('Đã khoá');
        _expectNoText(_maybe);
        _expectText('đơn 450');
        expect(_onCard(1, _unlockLabel), findsNothing);
        expect(server.lockWrites, isEmpty);
      },
    );

    qaTest('khách trả 12:00: giờ điền sẵn 12:00 bị từ chối vì còn giờ dọn, app '
        'hiện đúng câu; sửa thành 12:30 thì được', (tester) async {
      final server = _december(
        bookings: [
          _order(451, 1, _at('23T08:00'), _at('23T12:00'), status: 'IN_STAY'),
        ],
      );
      final app = await _openAt(tester, server, () => _at('23T10:10'));
      await _ask(app, _lock);
      _expectStamps('23/12/2026 12:00', '24/12/2026 00:00');
      await _press(app, _lockLabel);
      _expectText('Phòng 301 đã có đơn 451');
      _expectNoText(_lock.done);
      expect(server.lockWrites, isEmpty);
      await _press(app, _again);
      await _setStamp(app, _start, '23/12/2026', '12:30');
      await _press(app, _lockLabel);
      _expectText(_lock.done);
    });

    qaTest('hai người cùng khoá: người sau thấy câu trùng khoá và khoá của '
        'người kia', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      final (status, _) = server.act(
        server.users.last,
        'POST',
        _path,
        body: {
          'roomIds': [1],
          'startsAt': qaInstant(_on(1, '10:00')),
          'endsAt': qaInstant(_on(1, '11:00')),
          'kind': 'OTHER',
          'note': 'Khoá của người kia',
        },
      );
      expect(status, 201);
      await _press(app, _lockLabel);
      _expectText(_overlapText);
      await _press(app, _close);
      _expectNoText('Đã khoá');
      _expectText('Khoá của người kia');
      expect([for (final w in server.lockWrites) w.by], ['user:letan.2']);
    });

    qaTest('hai người cùng mở: hộp đang mở thì vẫn xong, ghi một lần', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _unlock);
      server.act(server.users.last, 'DELETE', '$_path/1');
      await _press(app, _unlockLabel);
      _expectText(_unlock.done);
      expect(server.lockCalls.single.status, 204);
      expect([for (final w in server.lockWrites) w.by], ['user:letan.2']);
      expect(_onCard(3, _unlockLabel), findsNothing);
    });

    qaTest('người khác mở trước khi bấm: không mở hộp, nói rõ, lịch mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      server.act(server.users.last, 'DELETE', '$_path/1');
      await app.tap(_onCard(3, _unlockLabel));
      expect(_dialog, findsNothing);
      _expectText('Khoá này vừa được mở');
      expect(_onCard(3, _unlockLabel), findsNothing);
      expect(server.lockCalls, isEmpty);
    });

    qaTest('bấm Mở khoá rồi sang ngày khác khi đang tải: không báo sai là '
        'khoá đã được mở', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await tester.tap(_onCard(3, _unlockLabel));
      await tester.pump(const Duration(milliseconds: 5));
      await _nextDay(app);
      expect(server.locks.first.deleted, isFalse);
      _expectNoText('Khoá này vừa được mở');
    });

    qaTest('phòng không còn (404): câu máy chủ, chỉ Đóng được', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      server.rooms.removeWhere((r) => r.id == 1);
      await _press(app, _lockLabel);
      _expectText('Không tìm thấy phòng 1.');
      expect(_inDialog(find.byType(FilledButton)), findsNothing);
      await _press(app, _close);
      _expectNoText('Đã khoá');
      expect(_card(1), findsNothing);
    });

    qaTest('200 mà thân hỏng: không coi là đã khoá, cho gửi lại', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      server.replyInstead[_path] = {'items': <Object?>[]};
      await _press(app, _lockLabel);
      _expectText(_uncertain);
      _expectNoText(_lock.done);
      server.replyInstead.clear();
      await _press(app, _resend);
      _expectSentOnce(server, _lock, sends: 2);
    });
  });

  group('K3, K4: giờ Việt Nam và giới hạn:', () {
    qaTest('00:10 giờ Việt Nam, UTC còn hôm trước: khoá từ 00:30 của ngày '
        'mới', (tester) async {
      final server = _december();
      final app = await _openAt(tester, server, () => _at('23T00:10'));
      await _ask(app, _lock);
      _expectStamps('23/12/2026 00:30', '24/12/2026 00:00');
      await _press(app, _lockLabel);
      final sent = _body(server.lockCalls.single);
      expect(sent['startsAt'], _instant(DateTime.utc(2026, 12, 22, 17, 30)));
      expect(sent['endsAt'], _instant(DateTime.utc(2026, 12, 23, 17)));
    });

    qaTest('23:45: hết khoảng trống nên để trống, bấm gửi thì nhắc, chưa gửi; '
        'khoá vắt nửa đêm hiện ở cả hai ngày', (tester) async {
      final server = _december();
      final app = await _openAt(tester, server, () => _at('23T23:45'));
      await _ask(app, _lock);
      expect(find.text('Chọn ngày và giờ'), findsNWidgets(2));
      await _press(app, _lockLabel);
      _expectText('Hãy chọn giờ bắt đầu');
      _expectText('Hãy chọn giờ kết thúc');
      expect(server.lockCalls, isEmpty);
      await _setStamp(app, _start, '23/12/2026', '23:30');
      await _setStamp(app, _end, '24/12/2026', '01:15');
      _expectText('Khoá 1 giờ 45 phút');
      await _press(app, _lockLabel);
      final sent = _body(server.lockCalls.single);
      expect(sent['startsAt'], _instant(DateTime.utc(2026, 12, 23, 16, 30)));
      expect(sent['endsAt'], _instant(DateTime.utc(2026, 12, 23, 18, 15)));
      expect(_onCard(1, _unlockLabel), findsOneWidget);
      await _nextDay(app);
      expect(_onCard(1, _unlockLabel), findsOneWidget);
    });

    qaTest('hộp mở qua nửa đêm: giờ kết thúc đã qua thì không gửi', (
      tester,
    ) async {
      var now = _at('23T23:20');
      final server = _december();
      final app = await _openAt(tester, server, () => now);
      await _ask(app, _lock);
      _expectStamps('23/12/2026 23:30', '24/12/2026 00:00');
      now = _at('24T00:00');
      await _press(app, _lockLabel);
      _expectText('Giờ kết thúc đã qua');
      expect(server.lockCalls, isEmpty);
      await _setStamp(app, _end, '24/12/2026', '00:01');
      await _press(app, _lockLabel);
      expect(server.lockCalls.single.status, 201);
    });

    qaTest('điền sẵn bỏ qua khoảng đã qua và khoảng có khách, có khoá', (
      tester,
    ) async {
      final server = _december(
        bookings: [
          _order(1, 1, _at('23T10:00'), _at('23T14:00'), status: 'IN_STAY'),
        ],
        locks: [QaLock(1, _at('23T18:00'), _at('23T20:00'))],
      );
      var now = _at('23T09:40');
      final app = await _openAt(tester, server, () => now);
      for (final (time, start, end) in [
        // Còn 20 phút trước khách, làm tròn lên thì hết khoảng
        ('09:40', '23/12/2026 14:00', '23/12/2026 18:00'),
        ('15:01', '23/12/2026 15:30', '23/12/2026 18:00'),
        ('17:31', '23/12/2026 20:00', '24/12/2026 00:00'),
      ]) {
        now = _at('23T$time');
        await _ask(app, _lock);
        _expectStamps(start, end);
        await _press(app, 'Huỷ');
      }
    });

    qaTest('sai thứ tự, đã qua, quá 366 ngày, ghi chú 501: chưa gửi; đúng 366 '
        'ngày thì được', (tester) async {
      final server = _december();
      final app = await _openAt(tester, server, () => _at('23T10:00'));
      await _ask(app, _lock);
      Future<void> refuse(String day, String time, String text) async {
        await _setStamp(app, _end, day, time);
        await _press(app, _lockLabel);
        _expectText(text);
        expect(server.lockCalls, isEmpty);
      }

      await refuse('23/12/2026', '10:00', 'phải sau giờ bắt đầu');
      await refuse('24/12/2027', '10:01', 'tối đa 366 ngày');
      await _setStamp(app, _start, '22/12/2026', '10:00');
      await refuse('23/12/2026', '09:59', 'Giờ kết thúc đã qua');
      await _setStamp(app, _end, '23/12/2027', '10:00');
      final note = _inDialog(find.byType(TextField));
      await tester.enterText(note, 'x' * 501);
      await _press(app, _lockLabel);
      _expectText('501 ký tự');
      expect(server.lockCalls, isEmpty);
      await tester.enterText(note, 'x' * 500);
      await _press(app, _lockLabel);
      expect(server.lockCalls.single.status, 201);
    });
  });

  group('K12: quyền, phiên:', () {
    // Mở hộp khoá tới bước cần thử. Trả completer khi lệnh đang bị giữ.
    Future<Completer<void>?> reach(
      QaApp app,
      QaServer server,
      String stage,
    ) async {
      await _ask(app, _lock);
      switch (stage) {
        case 'chọn ngày':
          await app.tap(_stampButton(_end));
          expect(find.byType(DatePickerDialog), findsOneWidget);
        case 'chọn giờ':
          await app.tap(_stampButton(_end));
          await app.tap(find.text('OK'));
          expect(find.byType(TimePickerDialog), findsOneWidget);
        case 'đang gửi':
          final gate = _holdLock(server);
          await _press(app, _lockLabel);
          return gate;
      }
      return null;
    }

    // Lịch phòng không tự đọc lại quyền, nên cho phiên đọc lại như khi một màn
    // khác vừa hỏi
    Future<void> revoke(QaApp app, QaServer server) async {
      server.users.first.permissions.remove(permCreate);
      unawaited(app.dependencies.session.reloadPermissions());
      await app.settle();
    }

    void expectNoDialogs() {
      expect(find.byType(Dialog), findsNothing);
      expect(_dialog, findsNothing);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(find.byType(TimePickerDialog), findsNothing);
    }

    for (final stage in ['mở hộp', 'chọn ngày', 'chọn giờ', 'đang gửi']) {
      qaTest('rút quyền khi $stage: gỡ sạch hộp, hết nút, không báo đã khoá', (
        tester,
      ) async {
        final server = _server();
        final app = await _open(tester, server);
        final gate = await reach(app, server, stage);
        await revoke(app, server);
        expectNoDialogs();
        expect(_bar, findsOneWidget);
        _expectText(_changed);
        if (gate != null) _expectText(_maybe);
        expect(_button(_lockLabel), findsNothing);
        final loads = server.calendars.length;
        gate?.complete();
        await app.settle();
        _expectNoText(_lock.done);
        expect(server.lockCalls, hasLength(gate == null ? 0 : 1));
        if (gate != null) {
          expect(server.calendars.length, greaterThan(loads));
        }
        expect(tester.takeException(), isNull);
      });

      qaTest('hết phiên khi $stage: về đăng nhập, không còn hộp; người khác '
          'vào không thấy gì của lần trước', (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        final gate = await reach(app, server, stage);
        server.revokeAllSessions();
        _reopen(app);
        await app.settle();
        expectNoDialogs();
        expect(find.text(expiredText), findsOneWidget);
        expect(app.allText, isNot(contains('301')));
        await app.logIn(server.users.last);
        gate?.complete();
        await app.settle();
        expectNoDialogs();
        _expectNoText('khoá phòng');
        _expectNoText(_maybe);
        expect(find.byType(SnackBar), findsNothing);
        expect(server.lockCalls, hasLength(gate == null ? 0 : 1));
        expect(tester.takeException(), isNull);
      });
    }

    qaTest('rút quyền khi đang gửi lệnh mở khoá: gỡ hộp, kết quả muộn làm '
        'lịch tải lại', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _unlock);
      final gate = _holdLock(server);
      await _press(app, _unlockLabel);
      await revoke(app, server);
      expectNoDialogs();
      final loads = server.calendars.length;
      gate.complete();
      await app.settle();
      expect(server.calendars.length, greaterThan(loads));
      _expectSentOnce(server, _unlock, sends: 1);
    });

    for (final c in _cases) {
      qaTest(
        '${c.name}: máy chủ trả 403 lúc gửi: câu máy chủ, không báo xong',
        (tester) async {
          final server = _server();
          final app = await _open(tester, server);
          await _ask(app, c);
          server.users.first.permissions.remove(permCreate);
          await _press(app, c.label);
          _expectText('Bạn không có quyền thực hiện thao tác này.');
          await _press(app, _close);
          _expectNoText(c.done);
          expect(server.lockWrites, isEmpty);
          // Bấm lại thì app nhận ra quyền đã đổi
          await app.tap(_onCard(c.roomId, c.label));
          expect(_dialog, findsNothing);
          _expectText(_changed);
          expect(_button(c.label), findsNothing);
        },
      );
    }

    qaTest('bấm Khoá phòng rồi sang thẻ khác khi đang tải: hộp không hiện ở '
        'màn kia', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = Completer<void>();
      server.holdReply = (c) => c.path == '/api/auth/me' ? gate : null;
      await app.tap(_onCard(1, _lockLabel));
      expect(_dialog, findsNothing);
      await _go(app, 'Tìm phòng');
      gate.complete();
      await app.settle();
      expect(_dialog, findsNothing);
      await _go(app, 'Lịch phòng');
      await _ask(app, _lock);
    });
  });

  group('K13: màn nhỏ, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    qaTest('360 dp, chữ 200%: hộp khoá có lỗi, câu từ chối, hộp mở khoá ghi '
        'chú dài: đủ chữ, bấm được', (tester) async {
      final server = _server();
      server.locks = [
        ...server.locks,
        QaLock(
          6,
          _on(1, '08:00'),
          _on(9, '12:00'),
          kind: 'GUEST_HOLD',
          note: 'Ghi chú mẫu khá dài ' * 20,
        ),
      ];
      _bigText(tester);
      final app = await _open(tester, server, size: const Size(360, 5000));
      tester.view.physicalSize = const Size(360, 720);
      await app.settle();
      Future<void> show(Finder f) async {
        await tester.scrollUntilVisible(
          f,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(f);
        await app.settle();
      }

      await show(_onCard(1, _lockLabel));
      await _ask(app, _lock);
      expectNoClippedText(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await tester.enterText(_inDialog(find.byType(TextField)), 'x' * 501);
      await _press(app, _lockLabel);
      expect(server.lockCalls, isEmpty);
      expectNoClippedText(tester);
      await tester.enterText(_inDialog(find.byType(TextField)), 'Ngắn');
      server.bookings.add(_order(450, 1, _on(1, '09:00'), _on(1, '12:00')));
      await _press(app, _lockLabel);
      expectNoClippedText(tester);
      // Câu từ chối phải tự hiện ra trước mắt
      expect(find.textContaining('đã có đơn 450').hitTestable(), findsOne);
      await _press(app, _close);

      await show(_onCard(6, _unlockLabel));
      await app.tap(_onCard(6, _unlockLabel));
      expectNoClippedText(tester);
      await _press(app, _unlockLabel);
      expect(server.lockWrites.single.id, 4);
      expect(tester.takeException(), isNull);
    });

    qaTest('màn ngang 640x360, chữ 200%, bàn phím mở: gõ ghi chú, chọn giờ, '
        'khoá được', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, _lock);
      _screen(tester, const Size(640, 360));
      _bigText(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await app.settle();
      expect(tester.takeException(), isNull);
      final box = _inDialog(find.byType(TextField));
      await tester.ensureVisible(box);
      await tester.enterText(box, 'Ghi chú ngang');
      await app.settle();
      tester.view.resetViewInsets();
      await app.settle();
      await tester.ensureVisible(_stampButton(_end));
      await app.tap(_stampButton(_end));
      expect(tester.takeException(), isNull);
      await app.tap(find.text('OK'));
      await app.tap(find.text('OK'));
      await _press(app, _lockLabel);
      expect(_body(server.lockCalls.single)['note'], 'Ghi chú ngang');
      expect(tester.takeException(), isNull);
    });

    qaTest('trình đọc màn hình: nút nêu phòng nào, khoá nào; ô giờ đọc kèm '
        'nhãn; câu lỗi tự đọc', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      for (final label in [
        'Khoá phòng 301',
        'Mở khoá phòng 303, Sửa phòng, từ 08:00 ${_dmy(1)}',
      ]) {
        final node = tester.getSemantics(find.bySemanticsLabel(label));
        expect(node.flagsCollection.isButton, isTrue);
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      }
      await _ask(app, _lock);
      expect(
        find.bySemanticsLabel('Bắt đầu: ${_dmy(1)} 00:00'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Kết thúc: ${_dmy(2)} 00:00'),
        findsOneWidget,
      );
      // Lịch phía sau không đọc lẫn vào hộp
      expect(app.allSemantics, isNot(contains('Phòng 302')));
      server.bookings.add(_order(450, 1, _on(1, '09:00'), _on(1, '12:00')));
      await _press(app, _lockLabel);
      expect(
        tester
            .getSemantics(find.textContaining('đã có đơn 450'))
            .flagsCollection
            .isLiveRegion,
        isTrue,
      );
      handle.dispose();
    });
  });
}
