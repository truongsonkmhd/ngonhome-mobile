// QA F002b: Đang dọn và đồ ăn khách để lại, chạy cả app thật với máy chủ giả
// viết theo CleaningTaskService, HousekeepingService, IdempotencyService.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/features/housekeeping/ui/housekeeping_page.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_card.dart';

import 'qa_app.dart';
import 'qa_server.dart';

const _uncertain =
    'Chưa rõ máy chủ đã ghi hay chưa. '
    'Bấm Gửi lại, lệnh không bị ghi hai lần.';
const _staleText =
    'Việc dọn này vừa được người khác sửa. Tải lại rồi làm tiếp.';
const _tasksMissing =
    'Chưa tải được việc dọn. '
    'Phòng đang có người dọn có thể vẫn hiện Bẩn.';
const _me = 'donphong.c';
const _tasksPath = '/api/cleaning-tasks';
const _roomsPath = '/api/housekeeping/rooms';

/// Dọn trả của phòng 301 trong [_server].
const _order301 = 900301;
const _start301 = '/api/orders/$_order301/cleaning-task';

QaUser _colleague() => QaUser(
  id: 4,
  username: 'donphong.d',
  password: 'mat-khau-mau-d',
  displayName: 'Dọn Phòng D',
  permissions: {permShort, permClean, permDirty, permGuestName},
);

/// Quản lý: thấy và sửa được mọi việc.
QaUser _lead() => QaUser(
  id: 5,
  username: 'quanly.e',
  password: 'mat-khau-mau-e',
  displayName: 'Quản Lý E',
  permissions: {permShort, permClean, permDirty, permAllTasks},
);

/// Thời điểm đã qua trong hôm nay (giờ Việt Nam), dù chạy test lúc nào: 0 là
/// 00:00, 1 là bây giờ.
DateTime _passed(double part) {
  final now = DateTime.now().toUtc();
  final start = qaDayStart(qaDay(now));
  return start.add(now.difference(start) * part);
}

DateTime _days(int n) => DateTime.now().toUtc().add(Duration(days: n));

/// Đơn vào hôm qua, trả trong hôm nay.
QaBooking _out(
  int code,
  int roomId, {
  double at = 0.5,
  String status = 'COMPLETED',
}) => QaBooking(
  code,
  roomId,
  checkIn: _days(-1),
  checkOut: _passed(at),
  status: status,
);

QaBooking _arriving(int code, int roomId, {double at = 0.7}) =>
    QaBooking(code, roomId, checkIn: _passed(at), checkOut: _days(1));

/// 301 bẩn vì khách vừa trả, có Dọn trả chờ làm; 302 sạch trống; 303 bẩn không
/// có việc dọn; 501 bẩn ở cơ sở 2, có Dọn trả chờ làm.
QaServer _server() =>
    QaServer(users: [QaServer.cleaner(), _colleague(), _lead()])
      ..rooms = [
        QaRoom(11, '301', 'DIRTY'),
        QaRoom(12, '302', 'CLEAN'),
        QaRoom(13, '303', 'DIRTY'),
        QaRoom(21, '501', 'DIRTY', facilityId: 2),
      ]
      ..bookings = [_out(_order301, 11), _out(900501, 21)];

Future<QaApp> _open(WidgetTester tester, QaServer server) {
  // Đủ cao để mọi thẻ đều được dựng
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return QaApp.signedIn(tester, server, landing: roomsBar);
}

final _dialog = find.byType(AlertDialog);
final _anyDialog = find.byType(AlertDialog, skipOffstage: false);
final _foodField = find.descendant(
  of: _dialog,
  matching: find.byType(TextField),
);

Finder _in(Finder scope, String text) =>
    find.descendant(of: scope, matching: find.text(text));

Finder _card(String code) => find.ancestor(
  of: find.text('Phòng $code'),
  matching: find.byType(RoomCard),
);

Finder _on(String code, String text) => _in(_card(code), text);

Future<void> _ask(QaApp app, String code, String button) async {
  await app.tap(_on(code, button));
  expect(_dialog, findsOneWidget);
}

Future<void> _press(QaApp app, String text) => app.tap(_in(_dialog, text));

/// Một nhịp tự tải.
Future<void> _autoReload(QaApp app) async {
  await app.tester.pump(const Duration(seconds: 31));
  await app.settle();
}

void _expectUncertain() {
  expect(_in(_dialog, _uncertain), findsOneWidget);
  expect(_in(_dialog, 'Gửi lại'), findsOneWidget);
  expect(_in(_dialog, 'Đóng'), findsOneWidget);
}

void _expectRefused(String text) {
  expect(_in(_dialog, text), findsOneWidget);
  expect(_in(_dialog, 'Đóng'), findsOneWidget);
  expect(
    find.descendant(of: _dialog, matching: find.byType(FilledButton)),
    findsNothing,
  );
}

/// Mọi lần gửi là cùng một lệnh: cùng khoá, thân, đường dẫn, tham số.
void _expectSameCommand(QaServer server, List<int?> statuses) {
  final sent = server.commands.toList();
  expect(sent.map((c) => c.status), statuses);
  expect(sent.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect({
    for (final c in sent) (c.method, c.path, '${c.query}', c.key, c.raw),
  }, hasLength(1));
}

void _expectCleaning(String code) {
  expect(_on(code, 'Đang dọn'), findsOneWidget);
  expect(_on(code, 'Bẩn'), findsNothing);
  expect(_on(code, 'Bắt đầu dọn'), findsNothing);
  expect(_on(code, 'Đã dọn xong'), findsOneWidget);
}

/// Cả bốn lệnh ghi của màn, đều làm được trong [_commandServer].
typedef _Command = ({
  String name,
  String room,
  String open,
  String submit,
  String method,
  String path,
  int Function(QaServer server) written,
  String done,
});

const _oldFood = 'bánh mì trên bàn';
const _typed = 'sữa chua trong tủ';

QaServer _commandServer() {
  final server = _server();
  server.room(11)
    ..foodNote = _oldFood
    ..foodReportedAt = _passed(0.8)
    ..foodReportedBy = 'nguoi.bao';
  return server;
}

final _commands = <_Command>[
  (
    name: 'bắt đầu dọn',
    room: '301',
    open: 'Bắt đầu dọn',
    submit: 'Bắt đầu dọn',
    method: 'PUT',
    path: _start301,
    written: (s) => s.taskWrites.length,
    done: 'Đã bắt đầu dọn phòng 301',
  ),
  (
    name: 'báo đồ ăn',
    room: '302',
    open: 'Báo có đồ ăn',
    submit: 'Lưu',
    method: 'PUT',
    path: '/api/rooms/12/food-note',
    written: (s) => s.foodWrites.length,
    done: 'Đã ghi đồ ăn của khách ở phòng 302',
  ),
  (
    name: 'xử lý đồ ăn',
    room: '301',
    open: 'Đã xử lý đồ ăn',
    submit: 'Đã xử lý',
    method: 'DELETE',
    path: '/api/rooms/11/food-note',
    written: (s) => s.foodWrites.length,
    done: 'Đã xử lý đồ ăn ở phòng 301',
  ),
  (
    name: 'báo sạch',
    room: '301',
    open: 'Đã dọn xong',
    submit: 'Đã dọn xong',
    method: 'PUT',
    path: '/api/rooms/11/housekeeping-status',
    written: (s) => s.writes.length,
    done: 'Phòng 301 đã chuyển sang Sạch',
  ),
];

/// Mở hộp của [c]; hộp đồ ăn thì gõ sẵn nội dung.
Future<void> _prepare(QaApp app, _Command c) async {
  await _ask(app, c.room, c.open);
  if (c.submit == 'Lưu') {
    await app.tester.enterText(_foodField, _typed);
    await app.tester.pump();
  }
}

Future<void> _sendLink(WidgetTester tester, String location) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': location}),
      ),
      (_) {},
    );

void main() {
  group('Máy chủ giả làm đúng máy chủ thật:', () {
    qaTest('danh sách việc dọn', (tester) async {
      final today = todayInVietnam();
      final yesterday = todayInVietnam(-1);
      final server = _server();
      final [cleaner, colleague, lead] = server.users;
      final stay = QaBooking(
        900303,
        13,
        checkIn: _days(-1),
        checkOut: _days(1),
        status: 'IN_STAY',
      );
      server
        ..bookings = [
          _out(_order301, 11),
          _arriving(900302, 12),
          stay,
          _out(900304, 13, status: 'CANCELLED'),
        ]
        ..tasks = [
          QaTask(
            1,
            'OTHER',
            roomId: 21,
            scheduledAt: _passed(0.9),
            assigneeId: colleague.id,
            note: 'ghi chú việc',
          ),
        ];
      (int, List<Map<String, Object?>>) list(
        QaUser user, {
        String? from,
        String? to,
        String? facilityId,
      }) {
        final (status, json) = server.act(
          user,
          'GET',
          _tasksPath,
          query: {
            'from': from ?? today,
            'to': to ?? today,
            'facilityId': ?facilityId,
          },
        );
        final items = (json! as Map)['items'] as List? ?? const [];
        return (status, items.cast());
      }

      final (status, mine) = list(cleaner);
      expect(status, 200);
      // Đơn huỷ không có việc; việc giao cho người khác bị giấu
      expect(mine.map((t) => (t['orderCode'], t['type'])).toSet(), {
        (_order301, 'CHECKOUT'),
        (900302, 'ARRIVAL'),
        (900303, 'STAYOVER'),
      });
      final checkout = mine.singleWhere((t) => t['type'] == 'CHECKOUT');
      // Trống thì vẫn có mặt với giá trị null
      for (final key in ['taskId', 'assigneeId', 'assigneeName', 'note']) {
        expect(checkout.containsKey(key), isTrue, reason: key);
        expect(checkout[key], isNull, reason: key);
      }
      expect(checkout, containsPair('version', 0));
      expect(checkout, containsPair('status', 'PENDING'));
      expect(checkout, containsPair('guestName', 'Khách Mẫu B'));
      expect(checkout.containsKey('stayDay'), isFalse);
      final stayover = mine.singleWhere((t) => t['type'] == 'STAYOVER');
      expect(stayover, containsPair('taskDate', today));
      expect(stayover, containsPair('stayDay', 2));
      expect(stayover, containsPair('scheduledAt', '${today}T03:00:00Z'));

      final manual = list(lead).$2.singleWhere((t) => t['type'] == 'OTHER');
      expect(manual, containsPair('assigneeName', colleague.displayName));
      expect(manual, containsPair('note', 'ghi chú việc'));
      expect(manual['orderCode'], isNull);
      // Trường theo đơn bị bỏ hẳn; người thiếu quyền không nhận tên khách
      for (final key in ['guestName', 'orderStatus', 'checkInAt', 'stayDay']) {
        expect(manual.containsKey(key), isFalse, reason: key);
      }
      expect(list(lead).$2.any((t) => t.containsKey('guestName')), isFalse);
      expect(list(colleague).$2, hasLength(4));

      expect(list(lead, facilityId: '2').$2.single['type'], 'OTHER');
      expect(list(lead, from: yesterday, to: yesterday).$2, isEmpty);
      expect(list(lead, from: today, to: yesterday).$1, 422);
      expect(list(lead, from: 'hom-nay').$1, 400);
      cleaner.permissions = {permClean};
      expect(list(cleaner).$1, 403);
    });

    qaTest('sửa việc: thứ tự kiểm, thay cả bộ, phiên bản', (tester) async {
      final server = _server();
      final [cleaner, colleague, lead] = server.users;
      final at = qaInstant(server.booking(_order301).checkOut);
      Map<String, Object?> body(
        int version, {
        int? assigneeId,
        String? note,
        String? scheduledAt,
      }) => {
        'version': version,
        'scheduledAt': scheduledAt ?? at,
        'status': 'IN_PROGRESS',
        'assigneeId': ?assigneeId,
        'note': ?note,
      };
      (int, Object?) put(
        QaUser user,
        Map<String, Object?> body, {
        String path = _start301,
        Map<String, String> query = const {'type': 'CHECKOUT'},
      }) {
        final (status, json) = server.act(
          user,
          'PUT',
          path,
          query: query,
          body: body,
        );
        final map = json! as Map;
        return (status, map['code'] ?? map['version']);
      }

      expect(put(cleaner, body(0)..remove('version')), (
        400,
        'VALIDATION_FAILED',
      ));
      expect(put(cleaner, body(0, scheduledAt: '2026-12-24T10:00:00')), (
        400,
        'BAD_REQUEST',
      ));
      expect(put(cleaner, body(0), path: '/api/orders/1/cleaning-task'), (
        404,
        'NOT_FOUND',
      ));
      expect(put(cleaner, body(0), query: {'type': 'STAYOVER'}), (
        422,
        'INVALID',
      ));
      // Người được giao kiểm trước phiên bản
      expect(put(cleaner, body(9, assigneeId: colleague.id)), (
        403,
        'CLEANING_TASK_NOT_YOURS',
      ));
      expect(put(lead, body(9, assigneeId: 99)), (422, 'INVALID'));
      expect(put(cleaner, body(9)), (409, 'STALE_VERSION'));
      expect(server.taskWrites, isEmpty);
      expect(server.tasks, isEmpty);

      expect(put(lead, body(0, assigneeId: 4, note: ' để chìa khoá ')), (
        200,
        1,
      ));
      final row = server.taskOf(_order301, 'CHECKOUT')!;
      expect((row.assigneeId, row.note), (4, 'để chìa khoá'));
      expect(row.scheduledAt, isNull, reason: 'đúng giờ đơn thì đi theo đơn');
      expect(put(cleaner, body(1)), (403, 'CLEANING_TASK_NOT_YOURS'));
      expect(put(colleague, body(0)), (409, 'STALE_VERSION'));
      // Thiếu ô nào là xoá ô đó; cùng dòng, sửa qua mã việc cũng được
      final later = qaInstant(_passed(0.9));
      expect(
        put(
          colleague,
          body(1, scheduledAt: later),
          path: '/api/cleaning-tasks/${row.id}',
          query: const {},
        ),
        (200, 2),
      );
      expect((row.assigneeId, row.note, row.version), (null, null, 2));
      expect(qaInstant(row.scheduledAt!), later);
      expect(server.taskWrites, hasLength(2));

      server.booking(_order301).status = 'CANCELLED';
      expect(put(cleaner, body(2)), (409, 'CLEANING_TASK_ORDER_CANCELLED'));
      expect(put(cleaner, body(2), path: '/api/cleaning-tasks/${row.id}'), (
        404,
        'NOT_FOUND',
      ));
      cleaner.permissions = {permShort};
      expect(put(cleaner, body(2)), (403, 'FORBIDDEN'));
      expect(server.taskWrites, hasLength(2));
    });

    qaTest('đồ ăn, danh mục món', (tester) async {
      final server = _server();
      final user = server.users.first;
      const path = '/api/rooms/11/food-note';
      (int, Object?) put(Object? note) {
        final (status, json) = server.act(
          user,
          'PUT',
          path,
          body: {'note': note},
        );
        final map = json! as Map;
        return (status, map['code'] ?? map['changed']);
      }

      expect(put(null), (400, 'VALIDATION_FAILED'));
      expect(put(' \n '), (400, 'VALIDATION_FAILED'));
      expect(put('a' * 301), (400, 'VALIDATION_FAILED'));
      expect(put('  bánh \n  mì '), (200, true));
      expect(server.room(11).foodNote, 'bánh mì');
      expect(server.room(11).foodReportedBy, _me);
      expect(put('bánh mì'), (200, false));
      expect(put('a' * 300), (200, true));
      expect(server.foodWrites, hasLength(2));

      expect(server.act(user, 'DELETE', path).$2, {
        'roomId': 11,
        'foodNote': null,
        'changed': true,
      });
      expect(server.act(user, 'DELETE', path).$2, {
        'roomId': 11,
        'foodNote': null,
        'changed': false,
      });
      expect(server.act(user, 'DELETE', '/api/rooms/99/food-note').$1, 404);
      expect(server.foodWrites, hasLength(3));
      user.permissions = {permShort};
      expect(put('x'), (403, 'FORBIDDEN'));
      expect(server.act(user, 'DELETE', path).$1, 403);

      final (status, json) = server.act(user, 'GET', '/api/service-items');
      final items = ((json! as Map)['items'] as List).cast<Map>();
      expect(status, 200);
      expect(items.map((i) => i['unitPrice']).toSet(), {QaServer.itemPrice});
      expect(items.any((i) => i['active'] == false), isTrue);
      expect(items.map((i) => i['category']), contains('EXTRA_HOUR'));
    });

    qaTest('báo sạch đóng đúng các việc như closeCleaningTask', (tester) async {
      final server = _server();
      final [cleaner, colleague, _] = server.users;
      server
        ..bookings = [
          _out(1, 11, at: 0.2),
          _out(2, 11, at: 0.4),
          _out(3, 11, at: 0.6, status: 'IN_STAY'),
          _arriving(4, 11),
          QaBooking(5, 11, checkIn: _days(1), checkOut: _days(2)),
          _out(6, 21),
        ]
        ..tasks = [
          QaTask(11, 'CHECKOUT', orderCode: 1, status: 'IN_PROGRESS'),
          // Giao cho người khác cũng đóng
          QaTask(
            12,
            'CHECKOUT',
            orderCode: 2,
            status: 'IN_PROGRESS',
            assigneeId: colleague.id,
            note: 'giữ lại',
            version: 3,
          ),
          // Khách chưa trả phòng: về chờ, không đóng
          QaTask(17, 'CHECKOUT', orderCode: 3, status: 'IN_PROGRESS'),
          QaTask(13, 'ARRIVAL', orderCode: 3, status: 'IN_PROGRESS'),
          QaTask(14, 'OTHER', roomId: 11, scheduledAt: _passed(0.3)),
          QaTask(15, 'INSPECT', roomId: 11, scheduledAt: _days(1)),
          QaTask(16, 'OTHER', roomId: 21, scheduledAt: _passed(0.3)),
        ];
      final (status, json) = server.act(
        cleaner,
        'PUT',
        '/api/rooms/11/housekeeping-status',
        body: {'status': 'CLEAN'},
      );
      expect((status, (json! as Map)['changed']), (200, true));
      expect(server.taskWrites.map((w) => (w.orderCode, w.type, w.status)), [
        (2, 'CHECKOUT', 'DONE'),
        (1, 'CHECKOUT', 'DONE'),
        (3, 'CHECKOUT', 'PENDING'),
        (4, 'ARRIVAL', 'DONE'),
        (null, 'OTHER', 'DONE'),
      ]);
      final closed = server.taskOf(2, 'CHECKOUT')!;
      expect(
        (closed.version, closed.assigneeId, closed.note),
        (4, colleague.id, 'giữ lại'),
      );
      expect(server.taskOf(3, 'ARRIVAL')!.status, 'IN_PROGRESS');
      expect(server.taskOf(5, 'ARRIVAL'), isNull);
    });

    qaTest('một luật khoá cho cả bốn lệnh', (tester) async {
      final server = _server();
      final user = server.users.first;
      final login = await _raw(
        tester,
        server,
        'POST',
        '/api/auth/app/login',
        body: {'username': _me, 'password': user.password},
      );
      final token = (jsonDecode(login.body) as Map)['accessToken'];
      Future<(int, Object?)> send(
        String method,
        String path,
        Map<String, Object?>? body,
        String? key,
      ) async {
        final r = await _raw(
          tester,
          server,
          method,
          path,
          body: body,
          headers: {'authorization': 'Bearer $token', 'Idempotency-Key': ?key},
        );
        return (r.statusCode, (jsonDecode(r.body) as Map)['code']);
      }

      final at = server.booking(_order301).checkOut;
      Map<String, Object?> start(String scheduledAt, {String? note}) => {
        'version': 0,
        'scheduledAt': scheduledAt,
        'status': 'IN_PROGRESS',
        'note': note,
      };
      // Cùng một khoá dùng được cho từng lệnh vì đường khác nhau
      const key = 'khoa-mau-1';
      final cases = [
        (
          'PUT',
          _start301,
          start(qaInstant(at)),
          start(qaInstant(at), note: 'x'),
        ),
        ('PUT', '/api/rooms/11/food-note', {'note': 'a'}, {'note': 'b'}),
        ('DELETE', '/api/rooms/11/food-note', null, null),
        (
          'PUT',
          '/api/rooms/11/housekeeping-status',
          {'status': 'CLEAN'},
          {'status': 'DIRTY'},
        ),
      ];
      int writes() =>
          server.writes.length +
          server.foodWrites.length +
          server.taskWrites.where((w) => w.status != 'DONE').length;
      for (final (method, path, body, other) in cases) {
        final before = writes();
        Future<(int, Object?)> call(Map<String, Object?>? body, String? key) =>
            send(method, path, body, key);
        expect(await call(body, null), (400, 'IDEMPOTENCY_KEY_INVALID'));
        for (final (refusal, status) in const [
          (QaRefusal.busy, 503),
          (QaRefusal.inProgress, 409),
          (QaRefusal.internal, 500),
        ]) {
          server.refuseWriteOnce = refusal;
          expect((await call(body, key)).$1, status);
        }
        expect(writes(), before, reason: '$method $path bị từ chối');
        expect(await call(body, key), (200, null));
        expect(await call(body, key), (200, null));
        expect(writes(), before + 1, reason: '$method $path gửi lại');
        if (other == null) continue;
        expect(await call(other, key), (422, 'IDEMPOTENCY_KEY_REUSED'));
        expect(writes(), before + 1);
      }
      // Cùng thời điểm, khác cách viết: thân sau khi đọc vẫn là một
      final local = at.add(const Duration(hours: 7)).toIso8601String();
      expect(
        await send(
          'PUT',
          _start301,
          start('${local.substring(0, 19)}+07:00'),
          key,
        ),
        (200, null),
      );
      // type khác là đường khác
      expect(
        await send('PUT', '$_start301?type=ARRIVAL', start(qaInstant(at)), key),
        (404, 'NOT_FOUND'),
      );
      expect(writes(), 4);
    });
  });

  group('D1:', () {
    qaTest('thẻ Đang dọn đứng sau Bẩn, chip đếm đúng; phòng Sạch thì không', (
      tester,
    ) async {
      final server = _server()
        ..bookings = [_out(_order301, 11), _arriving(900302, 12)]
        ..tasks = [
          QaTask(1, 'CHECKOUT', orderCode: _order301, status: 'IN_PROGRESS'),
          QaTask(2, 'ARRIVAL', orderCode: 900302, status: 'IN_PROGRESS'),
        ];
      final app = await _open(tester, server);
      expect(server.taskLists.single.query, {
        'from': todayInVietnam(),
        'to': todayInVietnam(),
      });
      _expectCleaning('301');
      expect(_on('301', 'Đang dọn phòng'), findsOneWidget);
      expect(_on('302', 'Đang dọn'), findsNothing);
      double top(String code) => tester.getTopLeft(_card(code)).dy;
      expect(top('303'), lessThan(top('301')));
      expect(top('301'), lessThan(top('302')));
      expect(find.text('3 phòng, 1 bẩn'), findsOneWidget);
      for (final chip in [
        'Tất cả (4)',
        'Bẩn (2)',
        'Đang dọn (1)',
        'Có đồ ăn (0)',
      ]) {
        expect(find.text(chip), findsOneWidget, reason: chip);
      }
      await app.tap(find.text('Đang dọn (1)'));
      expect(find.byType(RoomCard), findsOneWidget);
      expect(_card('301'), findsOneWidget);
      expect(find.text(_tasksMissing), findsNothing);
    });
  });

  group('D2:', () {
    qaTest('chỉ có Bắt đầu dọn khi có việc bắt đầu được', (tester) async {
      final server = _server()
        ..rooms = [
          QaRoom(11, '301', 'DIRTY'),
          QaRoom(12, '302', 'DIRTY'),
          QaRoom(13, '303', 'DIRTY'),
          // Còn ghi Sạch mà đã tới giờ trả, khách chưa trả
          QaRoom(14, '304', 'CLEAN'),
          // Bị báo bẩn khi khách còn ở, chưa tới giờ trả
          QaRoom(15, '305', 'DIRTY'),
        ]
        ..bookings = [
          _out(_order301, 11),
          _out(900302, 12),
          _out(900304, 14, status: 'IN_STAY'),
          QaBooking(
            900305,
            15,
            checkIn: _passed(0.3),
            checkOut: _days(1),
            status: 'IN_STAY',
          ),
        ]
        ..tasks = [QaTask(1, 'CHECKOUT', orderCode: 900302, status: 'DONE')];
      final app = await _open(tester, server);
      for (final code in ['301', '302', '303', '304', '305']) {
        expect(_on(code, 'Bẩn'), findsOneWidget, reason: code);
        expect(_on(code, 'Đã dọn xong'), findsOneWidget, reason: code);
        expect(
          _on(code, 'Bắt đầu dọn'),
          const ['301', '304'].contains(code) ? findsOneWidget : findsNothing,
          reason: code,
        );
      }
      // Bấm trả phòng rồi nút vẫn còn
      server.checkOut(900304);
      await _autoReload(app);
      expect(_on('304', 'Bắt đầu dọn'), findsOneWidget);
    });
  });

  group('D3: đúng địa chỉ, giữ nguyên phân công và ghi chú,', () {
    final today = todayInVietnam();
    for (final (name, task, path, query) in <(String, QaTask, String, Map)>[
      (
        'việc theo đơn',
        QaTask(41, 'CHECKOUT', orderCode: 900305),
        '/api/orders/900305/cleaning-task',
        {'type': 'CHECKOUT'},
      ),
      (
        'việc Dọn lưu',
        QaTask(41, 'STAYOVER', orderCode: 900305, date: today),
        '/api/orders/900305/cleaning-task',
        {'type': 'STAYOVER', 'date': today},
      ),
      (
        'việc tạo tay',
        QaTask(41, 'OTHER', roomId: 13, scheduledAt: _passed(0.3)),
        '/api/cleaning-tasks/41',
        const <String, String>{},
      ),
    ]) {
      qaTest(name, (tester) async {
        task
          ..assigneeId = 3
          ..note = 'lau kính'
          ..version = 4;
        final server = _server()
          ..bookings = [
            if (task.type == 'CHECKOUT') _out(900305, 13),
            if (task.type == 'STAYOVER')
              QaBooking(
                900305,
                13,
                checkIn: _days(-1),
                checkOut: _days(1),
                status: 'IN_STAY',
              ),
          ]
          ..tasks = [task];
        final scheduledAt = task.scheduledAt;
        final app = await _open(tester, server);
        await _ask(app, '303', 'Bắt đầu dọn');
        expect(server.commands, isEmpty);
        final reload = Completer<void>();
        server.holdReply = (c) => c.path == _tasksPath ? reload : null;
        await _press(app, 'Bắt đầu dọn');

        _expectSameCommand(server, [200]);
        final sent = server.commands.single;
        expect((sent.method, sent.path), ('PUT', path));
        expect(sent.query, query);
        expect(sent.body, {
          'version': 4,
          'scheduledAt': isA<String>(),
          'status': 'IN_PROGRESS',
          'assigneeId': 3,
          'note': 'lau kính',
        });
        expect((task.status, task.version), ('IN_PROGRESS', 5));
        expect((task.assigneeId, task.note), (3, 'lau kính'));
        expect(task.scheduledAt, scheduledAt, reason: 'không ghim giờ mới');
        expect(server.taskWrites, hasLength(1));
        expect(server.writes, isEmpty);

        // Chỉ đổi thẻ khi tải lại xong
        expect(find.text('Đã bắt đầu dọn phòng 303'), findsOneWidget);
        expect(_on('303', 'Bẩn'), findsOneWidget);
        reload.complete();
        await app.settle();
        _expectCleaning('303');
        expect(_on('303', 'Dọn Phòng C đang dọn'), findsOneWidget);
      });
    }
  });

  group('D4: hai người cùng bắt đầu,', () {
    void otherStarts(QaServer server) {
      final (status, _) = server.act(
        server.users[1],
        'PUT',
        _start301,
        query: {'type': 'CHECKOUT'},
        body: {
          'version': 0,
          'scheduledAt': qaInstant(server.booking(_order301).checkOut),
          'status': 'IN_PROGRESS',
        },
      );
      expect(status, 200);
    }

    for (final racing in [false, true]) {
      qaTest(
        racing
            ? 'lệnh của mình đang trên đường thì người kia ghi trước'
            : 'người kia đã ghi trong lúc hộp của mình đang mở',
        (tester) async {
          final server = _server();
          final app = await _open(tester, server);
          await _ask(app, '301', 'Bắt đầu dọn');
          if (!racing) otherStarts(server);
          await tester.tap(_in(_dialog, 'Bắt đầu dọn'));
          await tester.pump(const Duration(milliseconds: 5));
          if (racing) {
            expect(server.commands.single.status, isNull);
            otherStarts(server);
          }
          await app.settle();
          _expectRefused(_staleText);
          await app.settle();
          expect(server.commands.map((c) => c.status), [409]);

          final lists = server.taskLists.length;
          await _press(app, 'Đóng');
          expect(_dialog, findsNothing);
          expect(server.taskLists, hasLength(lists + 1));
          _expectCleaning('301');
          expect(find.textContaining('Đã bắt đầu'), findsNothing);
          expect(server.taskWrites.single.by, 'donphong.d');
        },
      );
    }
  });

  group('D5: gửi lại cùng khoá, cùng thân, ghi một lần,', () {
    Future<void> resend(QaApp app, List<int?> statuses) async {
      await _press(app, 'Gửi lại');
      _expectSameCommand(app.server, statuses);
      expect(app.server.taskWrites, [
        (
          orderCode: _order301,
          type: 'CHECKOUT',
          status: 'IN_PROGRESS',
          version: 1,
          by: _me,
        ),
      ]);
      expect(_dialog, findsNothing);
      expect(find.text('Đã bắt đầu dọn phòng 301'), findsOneWidget);
      _expectCleaning('301');
    }

    qaTest('đã ghi nhưng mất câu trả lời', (tester) async {
      final server = _server()..loseReplyOnce.add(_start301);
      final app = await _open(tester, server);
      await _ask(app, '301', 'Bắt đầu dọn');
      await _press(app, 'Bắt đầu dọn');
      _expectUncertain();
      expect(server.taskWrites, hasLength(1));
      // Tự tải thấy việc đã sang phiên bản mới, lệnh trong hộp không đổi theo
      await _autoReload(app);
      expect(server.commands, hasLength(1));
      await resend(app, [200, 200]);
    });

    qaTest('mất mạng trước khi tới máy chủ', (tester) async {
      final server = _server()..dropRequestOnce.add(_start301);
      final app = await _open(tester, server);
      await _ask(app, '301', 'Bắt đầu dọn');
      await _press(app, 'Bắt đầu dọn');
      _expectUncertain();
      expect(server.taskWrites, isEmpty);
      await resend(app, [null, 200]);
    });

    for (final (refusal, status, text) in const [
      (QaRefusal.busy, 503, 'Hệ thống đang bận, bấm thử lại.'),
      (
        QaRefusal.inProgress,
        409,
        'Yêu cầu này đang được xử lý, vui lòng chờ giây lát.',
      ),
      (QaRefusal.internal, 500, _uncertain),
    ]) {
      qaTest('$status ${refusal.name}', (tester) async {
        final server = _server()..refuseWriteOnce = refusal;
        final app = await _open(tester, server);
        await _ask(app, '301', 'Bắt đầu dọn');
        await _press(app, 'Bắt đầu dọn');
        expect(_in(_dialog, text), findsOneWidget);
        expect(server.taskWrites, isEmpty);
        await resend(app, [status, 200]);
      });
    }

    qaTest('đóng khi chưa rõ thì tải lại, thấy kết quả thật', (tester) async {
      final server = _server()..loseReplyOnce.add(_start301);
      final app = await _open(tester, server);
      await _ask(app, '301', 'Bắt đầu dọn');
      await _press(app, 'Bắt đầu dọn');
      await _press(app, 'Đóng');
      _expectCleaning('301');
      expect(server.commands, hasLength(1));
      expect(server.taskWrites, hasLength(1));
    });
  });

  qaTest('D6: việc vừa giao cho người khác: 403, đóng thì tải lại', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    await _ask(app, '301', 'Bắt đầu dọn');
    final (status, _) = server.act(
      server.users[2],
      'PUT',
      _start301,
      body: {
        'version': 0,
        'scheduledAt': qaInstant(server.booking(_order301).checkOut),
        'status': 'PENDING',
        'assigneeId': 4,
      },
    );
    expect(status, 200);
    await _press(app, 'Bắt đầu dọn');
    _expectRefused('Việc này đã giao cho người khác.');
    expect(server.commands.single.status, 403);
    final lists = server.taskLists.length;
    await _press(app, 'Đóng');
    expect(server.taskLists, hasLength(lists + 1));
    // Máy chủ giấu việc của người khác
    expect(_on('301', 'Bẩn'), findsOneWidget);
    expect(_on('301', 'Bắt đầu dọn'), findsNothing);
    expect(server.taskWrites.map((w) => w.by), ['quanly.e']);
  });

  qaTest('D7: bắt đầu, báo sạch, khách kế tiếp trả phòng cùng ngày thì Bẩn', (
    tester,
  ) async {
    const next = 900399;
    final server = _server();
    server.bookings.add(
      QaBooking(next, 11, checkIn: _passed(0.7), checkOut: _passed(0.95)),
    );
    final app = await _open(tester, server);
    await _ask(app, '301', 'Bắt đầu dọn');
    await _press(app, 'Bắt đầu dọn');
    _expectCleaning('301');

    await _ask(app, '301', 'Đã dọn xong');
    await _press(app, 'Đã dọn xong');
    expect(server.commands.map((c) => c.path), [
      _start301,
      '/api/rooms/11/housekeeping-status',
    ]);
    expect(server.commands.last.raw, '{"status":"CLEAN"}');
    expect(server.writes, [(roomId: 11, status: 'CLEAN', by: _me)]);
    expect(server.taskOf(_order301, 'CHECKOUT')!.status, 'DONE');
    expect(server.taskOf(next, 'ARRIVAL')!.status, 'DONE');
    expect(_on('301', 'Đang dọn'), findsNothing);
    expect(_on('301', 'Đã dọn xong'), findsNothing);

    server.checkIn(next);
    await _autoReload(app);
    expect(_on('301', 'Khách đang ở'), findsOneWidget);
    server.checkOut(next);
    await _autoReload(app);
    expect(_on('301', 'Bẩn'), findsOneWidget);
    expect(_on('301', 'Đang dọn'), findsNothing);

    // Lượt mới bắt đầu đúng đơn mới
    await _ask(app, '301', 'Bắt đầu dọn');
    await _press(app, 'Bắt đầu dọn');
    expect(server.commands.last.path, '/api/orders/$next/cleaning-task');
    expect(server.commands.last.status, 200);
    _expectCleaning('301');
  });

  for (final status in ['IN_STAY', 'NEW']) {
    qaTest('D7: qua giờ trả chưa bấm trả ($status): bắt đầu, báo sạch, trả '
        'phòng thì Bẩn, bắt đầu lại được', (tester) async {
      const late = 900304;
      const path = '/api/orders/$late/cleaning-task';
      final server = _server()
        ..rooms = [QaRoom(11, '301', 'CLEAN')]
        ..bookings = [_out(late, 11, status: status)];
      final app = await _open(tester, server);
      expect(_on('301', 'Bẩn'), findsOneWidget);
      await _ask(app, '301', 'Bắt đầu dọn');
      await _press(app, 'Bắt đầu dọn');
      expect(server.commands.single.path, path);
      _expectCleaning('301');

      await _ask(app, '301', 'Đã dọn xong');
      await _press(app, 'Đã dọn xong');
      expect(server.taskOf(late, 'CHECKOUT')!.status, 'PENDING');
      expect(_on('301', 'Bẩn'), findsNothing);
      expect(_on('301', 'Đang dọn'), findsNothing);

      if (status == 'NEW') server.checkIn(late);
      server.checkOut(late);
      await _autoReload(app);
      expect(_on('301', 'Bẩn'), findsOneWidget);
      expect(_on('301', 'Đang dọn'), findsNothing);
      await _ask(app, '301', 'Bắt đầu dọn');
      await _press(app, 'Bắt đầu dọn');
      expect(server.commands.last.status, 200);
      _expectCleaning('301');
      await _ask(app, '301', 'Đã dọn xong');
      await _press(app, 'Đã dọn xong');
      expect(server.taskOf(late, 'CHECKOUT')!.status, 'DONE');
    });
  }

  qaTest('D7: máy khác báo sạch khi hộp bắt đầu đang mở, trả phòng thì Bẩn', (
    tester,
  ) async {
    const late = 900304;
    final server = _server()
      ..rooms = [QaRoom(11, '301', 'DIRTY')]
      ..bookings = [_out(late, 11, status: 'IN_STAY')];
    final app = await _open(tester, server);
    await _ask(app, '301', 'Bắt đầu dọn');
    server.markByOther(11, 'CLEAN');
    await _press(app, 'Bắt đầu dọn');
    expect(server.commands.single.status, 200);
    expect(_on('301', 'Đang dọn'), findsNothing);
    server.checkOut(late);
    await _autoReload(app);
    expect(_on('301', 'Bẩn'), findsOneWidget);
    expect(_on('301', 'Đang dọn'), findsNothing);
    expect(_on('301', 'Bắt đầu dọn'), findsOneWidget);
  });

  qaTest('D7: hoàn tác trả phòng khi đang dọn, báo sạch, trả lại thì Bẩn', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    await _ask(app, '301', 'Bắt đầu dọn');
    await _press(app, 'Bắt đầu dọn');
    server.undoCheckOut(_order301);
    await _autoReload(app);
    _expectCleaning('301');
    await _ask(app, '301', 'Đã dọn xong');
    await _press(app, 'Đã dọn xong');
    server.checkOut(_order301);
    await _autoReload(app);
    expect(_on('301', 'Bẩn'), findsOneWidget);
    expect(_on('301', 'Đang dọn'), findsNothing);
    expect(_on('301', 'Bắt đầu dọn'), findsOneWidget);
  });

  qaTest('D7: trả phòng ngược thứ tự: báo sạch đóng cả hai Dọn trả', (
    tester,
  ) async {
    final server = _server()
      ..bookings = [
        QaBooking(
          1,
          11,
          checkIn: _days(-1),
          checkOut: _passed(0.3),
          status: 'COMPLETED',
          // Lễ tân bấm trả khách này sau cùng
          actualOut: _passed(0.9),
        ),
        _out(2, 11, at: 0.6),
      ];
    final app = await _open(tester, server);
    await _ask(app, '301', 'Bắt đầu dọn');
    await _press(app, 'Bắt đầu dọn');
    expect(server.commands.single.path, '/api/orders/2/cleaning-task');
    await _ask(app, '301', 'Đã dọn xong');
    await _press(app, 'Đã dọn xong');
    server.markByOther(11, 'DIRTY');
    await _autoReload(app);
    expect(_on('301', 'Bẩn'), findsOneWidget);
    expect(_on('301', 'Đang dọn'), findsNothing);
  });

  group('D8: nhiều việc cùng phòng, chỉ một lệnh,', () {
    QaTask manual(int id, String type, {String status = 'PENDING'}) =>
        QaTask(id, type, roomId: 13, scheduledAt: _passed(0.1), status: status);
    QaBooking staying() => QaBooking(
      5,
      13,
      checkIn: _days(-1),
      checkOut: _days(1),
      status: 'IN_STAY',
    );
    for (final (name, bookings, tasks, path, type)
        in <(String, List<QaBooking>, List<QaTask>, String, String?)>[
          (
            'Dọn trả mới nhất trước mọi việc khác',
            [_out(1, 13, at: 0.2), _out(2, 13), _arriving(3, 13)],
            [manual(8, 'INSPECT'), manual(9, 'OTHER')],
            '/api/orders/2/cleaning-task',
            'CHECKOUT',
          ),
          (
            'Dọn nhận trước việc tay',
            [_arriving(3, 13)],
            [manual(8, 'INSPECT'), manual(9, 'OTHER')],
            '/api/orders/3/cleaning-task',
            'ARRIVAL',
          ),
          (
            'Phát sinh trước Kiểm tra',
            [staying()],
            [manual(8, 'INSPECT'), manual(9, 'OTHER')],
            '/api/cleaning-tasks/9',
            null,
          ),
          (
            'Kiểm tra trước Dọn lưu',
            [staying()],
            [manual(8, 'INSPECT')],
            '/api/cleaning-tasks/8',
            null,
          ),
          (
            'Dọn trả cũ và Dọn nhận đã có khách đang làm dở thì không tính',
            [
              _out(1, 13, at: 0.2),
              QaBooking(
                2,
                13,
                checkIn: _passed(0.4),
                checkOut: _passed(0.6),
                status: 'COMPLETED',
              ),
            ],
            [
              QaTask(8, 'CHECKOUT', orderCode: 1, status: 'IN_PROGRESS'),
              QaTask(9, 'ARRIVAL', orderCode: 2, status: 'IN_PROGRESS'),
            ],
            '/api/orders/2/cleaning-task',
            'CHECKOUT',
          ),
        ]) {
      qaTest(name, (tester) async {
        final server = _server()
          ..bookings = bookings
          ..tasks = tasks;
        final app = await _open(tester, server);
        expect(_on('303', 'Bẩn'), findsOneWidget);
        await _ask(app, '303', 'Bắt đầu dọn');
        await _press(app, 'Bắt đầu dọn');
        _expectSameCommand(server, [200]);
        expect(server.commands.single.path, path);
        expect(server.commands.single.query['type'], type);
        expect(server.taskWrites, hasLength(1));
        _expectCleaning('303');

        // Báo sạch xong thì các việc này không được làm thẻ "Đang dọn" lại
        await _ask(app, '303', 'Đã dọn xong');
        await _press(app, 'Đã dọn xong');
        expect(_on('303', 'Đang dọn'), findsNothing);
        expect(_on('303', 'Bẩn'), findsNothing);
      });
    }
  });

  group('D10: việc dọn lỗi thì vẫn đủ phòng, báo sạch được,', () {
    for (final (name, arrange) in <(String, void Function(QaServer, bool))>[
      (
        '503',
        (s, on) => on ? s.down.add(_tasksPath) : s.down.remove(_tasksPath),
      ),
      ('mất mạng', (s, on) => on ? s.dropRequestOnce.add(_tasksPath) : null),
      (
        'dữ liệu lạ',
        (s, on) => on
            ? s.replyInstead[_tasksPath] = {
                'items': [
                  {'taskId': 1, 'type': 'LOAI_MOI', 'status': 'PENDING'},
                ],
              }
            : s.replyInstead.clear(),
      ),
    ]) {
      qaTest(name, (tester) async {
        final server = _server();
        arrange(server, true);
        final app = await _open(tester, server);
        expect(find.text(_tasksMissing), findsOneWidget);
        expect(find.byType(RoomCard), findsNWidgets(4));
        expect(find.text('Bắt đầu dọn'), findsNothing);

        arrange(server, true);
        await _ask(app, '303', 'Đã dọn xong');
        await _press(app, 'Đã dọn xong');
        expect(_on('303', 'Sạch'), findsOneWidget);
        expect(find.text(_tasksMissing), findsOneWidget);

        arrange(server, false);
        await _autoReload(app);
        expect(find.text(_tasksMissing), findsNothing);
        expect(_on('301', 'Bắt đầu dọn'), findsOneWidget);
      });
    }

    qaTest('giữ "Đang dọn" của lần tải trước, ẩn Bắt đầu dọn', (tester) async {
      final server = _server()
        ..tasks = [
          QaTask(1, 'CHECKOUT', orderCode: _order301, status: 'IN_PROGRESS'),
        ];
      final app = await _open(tester, server);
      expect(_on('501', 'Bắt đầu dọn'), findsOneWidget);
      server.down.add(_tasksPath);
      await _autoReload(app);
      _expectCleaning('301');
      expect(find.text('Bắt đầu dọn'), findsNothing);
      expect(find.text(_tasksMissing), findsOneWidget);
      // Đổi cơ sở rồi quay lại: không còn dùng dữ liệu cũ
      await _pickFacility(app, 'Cơ sở Mẫu Hai');
      await _pickFacility(app, 'Tất cả cơ sở');
      expect(_on('301', 'Bẩn'), findsOneWidget);
    });
  });

  qaTest('D11: qua 00:00 thì việc hôm qua không tính, vẫn báo sạch được', (
    tester,
  ) async {
    // Router không cho đặt đồng hồ, nên dựng thẳng màn thật với phiên, kho dữ
    // liệu và máy chủ của app; chỉ đồng hồ là giả.
    final midnight = qaDayStart(todayInVietnam());
    var now = midnight.subtract(const Duration(minutes: 1));
    final server = _server()
      ..wallClock = (() => now)
      ..rooms = [QaRoom(11, '301', 'DIRTY')]
      ..bookings = [
        QaBooking(
          _order301,
          11,
          checkIn: midnight.subtract(const Duration(hours: 30)),
          checkOut: midnight.subtract(const Duration(hours: 1)),
          status: 'COMPLETED',
        ),
      ];
    final app = await _open(tester, server);
    final deps = app.dependencies;
    await tester.pumpWidget(
      MaterialApp(
        home: HousekeepingPage(
          session: deps.session,
          repository: deps.housekeeping,
          schedules: deps.checkoutSchedules,
          memory: deps.roomBoardFilterMemory,
          now: () => now,
        ),
      ),
    );
    await app.settle();
    expect(server.taskLists.last.query['from'], todayInVietnam(-1));
    await _ask(app, '301', 'Bắt đầu dọn');
    await _press(app, 'Bắt đầu dọn');
    _expectCleaning('301');

    // Lần tải đầu của ngày mới còn treo: thẻ đã phải về Bẩn
    now = midnight.add(const Duration(minutes: 1));
    final gate = Completer<void>();
    server.holdReply = (c) => c.path == _tasksPath ? gate : null;
    await _autoReload(app);
    void expectDirty() {
      expect(_on('301', 'Bẩn'), findsOneWidget);
      expect(_on('301', 'Đang dọn'), findsNothing);
      expect(_on('301', 'Bắt đầu dọn'), findsNothing);
    }

    expectDirty();
    gate.complete();
    await app.settle();
    expect(server.taskLists.last.query['from'], todayInVietnam());
    expectDirty();

    await _ask(app, '301', 'Đã dọn xong');
    await _press(app, 'Đã dọn xong');
    expect(_on('301', 'Sạch'), findsOneWidget);
    expect(server.taskOf(_order301, 'CHECKOUT')!.status, 'DONE');
  });

  group('D12: lần tải cũ về muộn thì bị bỏ,', () {
    /// Giữ câu trả lời việc dọn của từng lần tải.
    List<Completer<void>> holdTasks(QaServer server) {
      final gates = <Completer<void>>[];
      server.holdReply = (c) {
        if (c.path != _tasksPath) return null;
        gates.add(Completer<void>());
        return gates.last;
      };
      return gates;
    }

    qaTest('đổi cơ sở', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gates = holdTasks(server);
      await _autoReload(app);
      expect(gates, hasLength(1));
      // 501 được bắt đầu sau khi lần tải cũ đã đọc
      server.tasks.add(
        QaTask(1, 'CHECKOUT', orderCode: 900501, status: 'IN_PROGRESS'),
      );
      await _pickFacility(app, 'Cơ sở Mẫu Hai');
      expect(gates, hasLength(2));
      expect(server.taskLists.last.query['facilityId'], '2');
      gates.last.complete();
      await app.settle();
      _expectCleaning('501');
      gates.first.complete();
      await app.settle();
      _expectCleaning('501');
      expect(find.byType(RoomCard), findsOneWidget);
    });

    qaTest('ghi xong', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301', 'Bắt đầu dọn');
      final gates = holdTasks(server);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 100));
      expect(gates, hasLength(1));
      await _press(app, 'Bắt đầu dọn');
      expect(gates, hasLength(2));
      gates.first.complete();
      await app.settle();
      expect(_on('301', 'Đang cập nhật…'), findsOneWidget);
      await tester.tap(_on('301', 'Bắt đầu dọn'));
      await app.settle();
      expect(_dialog, findsNothing);
      gates.last.complete();
      await app.settle();
      _expectCleaning('301');
      expect(server.commands, hasLength(1));
    });
  });

  group('D13: báo đồ ăn,', () {
    for (final (name, typed, noodles, water, note) in const [
      ('ô ghi', '  bánh mì \n  trên   bàn ', 0, 0, 'bánh mì trên bàn'),
      ('chọn món', '', 2, 1, 'Mì tôm × 2, Nước suối × 1'),
      ('cả hai', ' trên  bàn', 2, 1, 'Mì tôm × 2, Nước suối × 1; trên bàn'),
    ]) {
      qaTest(name, (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, '302', 'Báo có đồ ăn');
        expect(_in(_dialog, 'Khách có đồ ăn, phòng 302'), findsOneWidget);
        // Món ngưng bán và nhóm khác không có trong hộp
        for (final hidden in [
          'Bánh đã ngưng',
          'Phụ thu giờ',
          'Thêm khách',
          'Giặt đồ',
        ]) {
          expect(_in(_dialog, hidden), findsNothing, reason: hidden);
        }
        for (var i = 0; i < noodles; i++) {
          await app.tap(find.bySemanticsLabel('Thêm Mì tôm'));
        }
        for (var i = 0; i < water; i++) {
          await app.tap(find.bySemanticsLabel('Thêm Nước suối'));
        }
        if (typed.isNotEmpty) {
          await tester.enterText(_foodField, typed);
          await tester.pump();
        }
        expect(_in(_dialog, note), findsOneWidget);
        await _press(app, 'Lưu');
        final sent = server.commands.single;
        expect((sent.method, sent.path), ('PUT', '/api/rooms/12/food-note'));
        expect(sent.body, {'note': note});
        expect(server.foodWrites, [(roomId: 12, note: note, by: _me)]);
        expect(_dialog, findsNothing);
        expect(_on('302', note), findsOneWidget);
        expect(_on('302', 'Sửa đồ ăn'), findsOneWidget);
        expect(_on('302', 'Đã xử lý đồ ăn'), findsOneWidget);
        expect(find.text('Có đồ ăn (1)'), findsOneWidget);
      });
    }
  });

  qaTest('D16: sửa thì có sẵn ghi chú cũ, gửi y cũ thì không đổi gì', (
    tester,
  ) async {
    final server = _commandServer();
    final app = await _open(tester, server);
    final reportedAt = server.room(11).foodReportedAt;
    await _ask(app, '301', 'Sửa đồ ăn');
    expect(tester.widget<TextField>(_foodField).controller!.text, _oldFood);
    await _press(app, 'Lưu');
    expect(server.commands.single.body, {'note': _oldFood});
    expect(
      find.text('Phòng 301 đã có đúng ghi chú này, không đổi gì'),
      findsOneWidget,
    );
    expect(server.foodWrites, isEmpty);
    expect(server.room(11).foodReportedAt, reportedAt);

    await _ask(app, '301', 'Sửa đồ ăn');
    await tester.enterText(_foodField, 'chỉ còn sữa');
    await _press(app, 'Lưu');
    expect(_on('301', 'chỉ còn sữa'), findsOneWidget);
    expect(_on('301', _oldFood), findsNothing);
  });

  group('D17: đã xử lý đồ ăn,', () {
    for (final gone in [false, true]) {
      qaTest(gone ? 'người khác đã xử lý trước' : 'xoá ghi chú', (
        tester,
      ) async {
        final server = _commandServer();
        final app = await _open(tester, server);
        await _ask(app, '301', 'Đã xử lý đồ ăn');
        expect(_in(_dialog, _oldFood), findsOneWidget);
        if (gone) {
          server.act(server.users[1], 'DELETE', '/api/rooms/11/food-note');
        }
        await _press(app, 'Đã xử lý');
        final sent = server.commands.single;
        expect(
          (sent.method, sent.path, sent.raw, sent.status),
          ('DELETE', '/api/rooms/11/food-note', '', 200),
        );
        expect(sent.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
        expect(server.foodWrites, hasLength(1));
        expect(_dialog, findsNothing);
        expect(
          find.text(
            gone
                ? 'Phòng 301 không còn ghi chú đồ ăn'
                : 'Đã xử lý đồ ăn ở phòng 301',
          ),
          findsOneWidget,
        );
        expect(_on('301', _oldFood), findsNothing);
        expect(_on('301', 'Báo có đồ ăn'), findsOneWidget);
      });
    }
  });

  group('D18: mất câu trả lời, người khác ghi chú mới ở giữa,', () {
    const theirs = 'hoa quả của khách mới';
    for (final (name, open, submit, path) in const [
      ('sửa đồ ăn', 'Sửa đồ ăn', 'Lưu', '/api/rooms/11/food-note'),
      ('xử lý đồ ăn', 'Đã xử lý đồ ăn', 'Đã xử lý', '/api/rooms/11/food-note'),
    ]) {
      Future<QaApp> lost(WidgetTester tester) async {
        final server = _commandServer();
        final app = await _open(tester, server);
        await _ask(app, '301', open);
        if (submit == 'Lưu') await tester.enterText(_foodField, _typed);
        server.loseReplyOnce.add(path);
        await _press(app, submit);
        _expectUncertain();
        expect(server.foodWrites, hasLength(1));
        final (status, _) = server.act(
          server.users[1],
          'PUT',
          path,
          body: {'note': theirs},
        );
        expect(status, 200);
        return app;
      }

      qaTest('$name rồi Gửi lại: ghi chú mới còn nguyên', (tester) async {
        final app = await lost(tester);
        final server = app.server;
        if (submit == 'Lưu') {
          expect(tester.widget<TextField>(_foodField).enabled, isFalse);
          final plus = find.widgetWithIcon(IconButton, Icons.add);
          for (final button in tester.widgetList<IconButton>(plus)) {
            expect(button.onPressed, isNull);
          }
        }
        // Tự tải thấy ghi chú mới, hộp vẫn giữ lệnh cũ
        await _autoReload(app);
        await _press(app, 'Gửi lại');
        _expectSameCommand(server, [200, 200]);
        expect(server.foodWrites.map((w) => w.by), [_me, 'donphong.d']);
        expect(server.room(11).foodNote, theirs);
        expect(_dialog, findsNothing);
        expect(_on('301', theirs), findsOneWidget);
      });

      qaTest('$name rồi Đóng: thẻ tải lại, hộp sau nêu ghi chú mới', (
        tester,
      ) async {
        final app = await lost(tester);
        await _press(app, 'Đóng');
        expect(app.server.commands, hasLength(1));
        expect(_on('301', theirs), findsOneWidget);
        await _ask(app, '301', 'Đã xử lý đồ ăn');
        expect(_in(_dialog, theirs), findsOneWidget);
        expect(_in(_dialog, _oldFood), findsNothing);
      });
    }
  });

  qaTest('D19: thiếu mark_clean: không có nút, vẫn thấy Đang dọn và ghi chú', (
    tester,
  ) async {
    final server = _commandServer()
      ..tasks = [
        QaTask(1, 'CHECKOUT', orderCode: _order301, status: 'IN_PROGRESS'),
      ];
    server.users.first.permissions = {permShort, permDirty};
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await QaApp.signedIn(tester, server);
    await app.tap(_in(find.byType(NavigationBar), 'Dọn phòng'));
    expect(_on('301', 'Đang dọn'), findsOneWidget);
    expect(_on('301', _oldFood), findsOneWidget);
    for (final button in [
      'Bắt đầu dọn',
      'Đã dọn xong',
      'Báo có đồ ăn',
      'Sửa đồ ăn',
      'Đã xử lý đồ ăn',
    ]) {
      expect(find.text(button), findsNothing, reason: button);
    }
    expect(server.to('/api/service-items'), isEmpty);
  });

  group('D20: access token hết hạn lúc gửi, gửi lại đúng một lần,', () {
    for (final c in _commands) {
      qaTest(c.name, (tester) async {
        final server = _commandServer();
        final app = await _open(tester, server);
        await _prepare(app, c);
        server.expireAccessTokens();
        final refreshes = server.refreshes.length;
        await _press(app, c.submit);
        _expectSameCommand(server, [401, 200]);
        final sent = server.commands.first;
        expect((sent.method, sent.path), (c.method, c.path));
        expect(
          server.commands.map((c) => c.bearer).toSet(),
          hasLength(2),
          reason: 'lần sau phải dùng token mới',
        );
        expect(server.refreshes, hasLength(refreshes + 1));
        expect(c.written(server), 1);
        expect(find.text(c.done), findsOneWidget);
        app.expectNoReuse();
      });
    }
  });

  group('D21: chạm hai lần liền chỉ một yêu cầu, Back không đóng hộp,', () {
    for (final c in _commands) {
      qaTest(c.name, (tester) async {
        final server = _commandServer();
        final app = await _open(tester, server);
        // Chạm đúp trên thẻ chỉ mở một hộp
        final button = tester.getCenter(_on(c.room, c.open));
        await tester.tapAt(button);
        await tester.tapAt(button);
        await app.settle();
        expect(_dialog, findsOneWidget);
        if (c.submit == 'Lưu') {
          await tester.enterText(_foodField, _typed);
          await tester.pump();
        }

        final gate = Completer<void>();
        final reload = Completer<void>();
        server.holdReply = (call) => call.method != 'GET'
            ? gate
            : call.path == _roomsPath
            ? reload
            : null;
        final at = tester.getCenter(_in(_dialog, c.submit));
        await tester.tapAt(at);
        await tester.tapAt(at);
        await app.settle();
        await tester.tapAt(at);
        await tester.binding.handlePopRoute();
        await tester.tapAt(const Offset(5, 5));
        await app.settle();
        expect(_in(_dialog, 'Đang gửi…'), findsOneWidget);
        expect(server.commands, hasLength(1));

        gate.complete();
        await app.settle();
        expect(_dialog, findsNothing);
        expect(roomsBar, findsOneWidget);
        final buttons = tester.widgetList<ButtonStyleButton>(
          find.descendant(
            of: _card(c.room),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        );
        expect(buttons, isNotEmpty);
        expect(buttons.map((b) => b.onPressed), everyElement(isNull));
        // Phòng khác vẫn bấm được
        expect(
          tester
              .widget<ButtonStyleButton>(
                find.ancestor(
                  of: _on('303', 'Đã dọn xong'),
                  matching: find.bySubtype<ButtonStyleButton>(),
                ),
              )
              .onPressed,
          isNotNull,
        );
        reload.complete();
        await app.settle();
        expect(_on(c.room, 'Đang cập nhật…'), findsNothing);
        expect(server.commands, hasLength(1));
        expect(c.written(server), 1);
      });

      qaTest('${c.name}: Back khi chưa gửi thì không gửi gì', (tester) async {
        final server = _commandServer();
        final app = await _open(tester, server);
        await _prepare(app, c);
        await tester.binding.handlePopRoute();
        await app.settle();
        expect(_dialog, findsNothing);
        expect(roomsBar, findsOneWidget);
        expect(server.commands, isEmpty);
      });

      qaTest('${c.name}: sang Lịch out khi đang gửi thì không gửi lại', (
        tester,
      ) async {
        final server = _commandServer();
        final app = await _open(tester, server);
        await _prepare(app, c);
        final gate = Completer<void>();
        server.holdReply = (call) => call.method != 'GET' ? gate : null;
        await _press(app, c.submit);
        await _sendLink(tester, '/lich-out');
        await app.settle();
        expect(scheduleBar, findsOneWidget);
        expect(_anyDialog, findsNothing);
        gate.complete();
        await app.settle();
        await app.tap(_in(find.byType(NavigationBar), 'Dọn phòng'));
        expect(_card('301'), findsOneWidget);
        expect(server.commands, hasLength(1));
        expect(c.written(server), 1);
      });
    }
  });

  group('D22: phiên bị thu hồi, người sau không thấy gì của người trước,', () {
    /// Người dọn khác đăng nhập trên cùng máy; dữ liệu của họ toàn phòng mới.
    Future<void> nextUser(QaApp app) async {
      final server = app.server;
      void expectNothing(String where) {
        for (final word in [
          '301',
          '302',
          _typed,
          _oldFood,
          'Đã ghi đồ ăn',
          'Ghi chú sẽ lưu',
        ]) {
          expect(app.allText, isNot(contains(word)), reason: '$where: $word');
        }
        expect(_anyDialog, findsNothing, reason: where);
      }

      expect(loginButton, findsOneWidget);
      expectNothing('màn đăng nhập');
      server
        ..rooms = [QaRoom(31, '701', 'CLEAN')]
        ..bookings = []
        ..tasks = [];
      await app.logIn(server.users[1]);
      expect(roomsBar, findsOneWidget);
      expect(_card('701'), findsOneWidget);
      expectNothing('người sau');
      await _ask(app, '701', 'Báo có đồ ăn');
      final field = app.tester.widget<TextField>(_foodField);
      expect(field.controller!.text, isEmpty);
      expect(_in(_dialog, '0'), findsNWidgets(2), reason: 'món đã chọn');
      app.expectNoReuse();
    }

    qaTest('hộp đồ ăn đang có chữ gõ dở', (tester) async {
      final server = _commandServer();
      final app = await _open(tester, server);
      await _ask(app, '302', 'Báo có đồ ăn');
      await app.tap(find.bySemanticsLabel('Thêm Mì tôm'));
      await tester.enterText(_foodField, _typed);
      await tester.pump();
      expect(app.allText, contains(_typed));
      server.revokeAllSessions();
      await _autoReload(app);
      expect(find.text(expiredText), findsOneWidget);
      await nextUser(app);
      expect(server.commands, isEmpty);
    });

    qaTest('đang gửi đồ ăn', (tester) async {
      final server = _commandServer();
      final app = await _open(tester, server);
      await _prepare(app, _commands[1]);
      server.revokeAllSessions();
      final gate = Completer<void>();
      server.holdReply = (c) => c.method == 'PUT' ? gate : null;
      await _press(app, 'Lưu');
      expect(_in(_dialog, 'Đang gửi…'), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      await nextUser(app);
      expect(server.commands.map((c) => c.status), [401]);
      expect(server.foodWrites, isEmpty);
    });

    qaTest('đã ghi, câu trả lời về sau khi người khác vào', (tester) async {
      final server = _commandServer();
      final app = await _open(tester, server);
      await _prepare(app, _commands[1]);
      final gate = Completer<void>();
      server.holdReply = (c) => c.method == 'PUT' ? gate : null;
      await _press(app, 'Lưu');
      expect(server.foodWrites, hasLength(1));
      server.revokeAllSessions();
      // Tự tải gặp 401 trong lúc lệnh ghi còn treo (dưới 20 giây)
      app.background();
      app.foreground();
      await app.settle();
      await nextUser(app);
      gate.complete();
      await app.settle();
      expect(app.allText, isNot(contains('302')));
      expect(server.commands, hasLength(1));
    });

    qaTest('thanh báo vừa hiện của người trước', (tester) async {
      final server = _commandServer();
      final app = await _open(tester, server);
      await _prepare(app, _commands[1]);
      await _press(app, 'Lưu');
      expect(find.text(_commands[1].done), findsOneWidget);
      server.revokeAllSessions();
      app.background();
      app.foreground();
      await app.settle();
      await nextUser(app);
    });
  });

  group('D23: không hiện tên khách, mã đơn, ghi chú việc, người báo, giá,', () {
    const secretNote = 'ghi chú kín của việc';
    void expectPrivate(QaApp app, String where) {
      for (final word in [
        'Bí Mật',
        secretNote,
        'nguoi.',
        'le.tan',
        '900301',
        '900302',
        '${QaServer.itemPrice}',
        '45.678',
        '45,678',
      ]) {
        expect(app.allText, isNot(contains(word)), reason: '$where: $word');
        expect(
          app.allSemantics,
          isNot(contains(word)),
          reason: '$where, semantics: $word',
        );
      }
    }

    QaServer leaky() {
      final server = _commandServer()
        ..leakInShort = true
        ..bookings = [
          QaBooking(
            _order301,
            11,
            checkIn: _days(-1),
            checkOut: _passed(0.5),
            status: 'COMPLETED',
            guestName: 'Khách Bí Mật',
          ),
          QaBooking(
            900302,
            11,
            checkIn: _passed(0.8),
            checkOut: _days(1),
            guestName: 'Khách Bí Mật',
          ),
        ]
        ..tasks = [
          QaTask(1, 'CHECKOUT', orderCode: _order301, note: secretNote),
        ];
      server.room(11).changedBy = 'nguoi.doi';
      return server;
    }

    qaTest('ở thẻ, bốn hộp, thanh báo và sau khi ghi', (tester) async {
      final semantics = tester.ensureSemantics();
      final server = leaky();
      final app = await _open(tester, server);
      // Phản hồi thật sự có dữ liệu cần giấu, phép dò đọc được thẻ thật
      final (_, json) = server.act(
        server.users.first,
        'GET',
        _tasksPath,
        query: {'from': todayInVietnam(), 'to': todayInVietnam()},
      );
      expect('$json', allOf(contains('Khách Bí Mật'), contains(secretNote)));
      expect(app.allSemantics, contains(_oldFood));
      expectPrivate(app, 'danh sách');

      for (final c in _commands) {
        await _prepare(app, c);
        expectPrivate(app, 'hộp ${c.name}');
        server.loseReplyOnce.add(c.path);
        await _press(app, c.submit);
        _expectUncertain();
        expectPrivate(app, 'hộp ${c.name} chưa rõ kết quả');
        await _press(app, 'Gửi lại');
        expect(find.text(c.done), findsOneWidget);
        expectPrivate(app, 'sau khi ${c.name}');
        // Thanh báo cũ đi hẳn trước lệnh sau
        await tester.pump(const Duration(seconds: 5));
        await app.settle();
      }
      expect(server.to('/api/service-items'), isNotEmpty);
      semantics.dispose();
    });

    for (final (name, code, arrange)
        in <(String, int, void Function(QaServer))>[
          // Đơn nhập nhầm nên huỷ sau khi trả phòng
          (
            'đơn vừa huỷ',
            409,
            (s) => s.booking(_order301).status = 'CANCELLED',
          ),
          // Việc Dọn lưu chưa ai sửa biến mất khi khách trả phòng sớm
          ('khách vừa trả phòng sớm', 404, (s) => s.checkOut(900302)),
        ]) {
      qaTest('câu từ chối khi bắt đầu dọn mà $name', (tester) async {
        final semantics = tester.ensureSemantics();
        final server = leaky();
        if (code == 404) {
          server
            ..tasks = []
            ..bookings = [
              QaBooking(
                900302,
                11,
                checkIn: _days(-1),
                checkOut: _days(1),
                status: 'IN_STAY',
              ),
            ];
        }
        final app = await _open(tester, server);
        await _ask(app, '301', 'Bắt đầu dọn');
        arrange(server);
        await _press(app, 'Bắt đầu dọn');
        expect(server.commands.single.status, code);
        expect(_in(_dialog, 'Đóng'), findsOneWidget);
        expect(_in(_dialog, 'Gửi lại'), findsNothing);
        expectPrivate(app, 'hộp bị từ chối');
        semantics.dispose();
      });
    }
  });
}

Future<void> _pickFacility(QaApp app, String name) async {
  await app.tap(find.byIcon(Icons.apartment_outlined));
  await app.tap(find.widgetWithText(ListTile, name));
}

/// Gọi thẳng máy chủ giả, không qua app.
Future<http.Response> _raw(
  WidgetTester tester,
  QaServer server,
  String method,
  String path, {
  Map<String, Object?>? body,
  Map<String, String> headers = const {},
}) async {
  final request = http.Request(
    method,
    Uri.parse('https://qa.example.test$path'),
  )..headers.addAll(headers);
  if (body != null) request.body = jsonEncode(body);
  final reply = server.send(request).then(http.Response.fromStream);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
  return reply;
}
