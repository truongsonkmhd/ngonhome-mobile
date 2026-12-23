// QA F002a: màn Dọn phòng, chạy cả app thật với máy chủ giả đúng luật khoá.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/features/housekeeping/ui/room_card.dart';

import 'qa_app.dart';
import 'qa_server.dart';

const _uncertain =
    'Chưa rõ máy chủ đã ghi hay chưa. '
    'Bấm Gửi lại, lệnh không bị ghi hai lần.';
const _forbidden = 'Bạn không có quyền thực hiện thao tác này.';
const _put301 = '/api/rooms/11/housekeeping-status';
const _refresh = '/api/auth/app/refresh';
const _me = 'donphong.c';

/// 301 bẩn, 302 sạch ở cơ sở 1; 501 bẩn ở cơ sở 2.
List<QaRoom> _rooms() => [
  QaRoom(11, '301', 'DIRTY'),
  QaRoom(12, '302', 'CLEAN'),
  QaRoom(21, '501', 'DIRTY', facilityId: 2),
];

QaServer _server({Set<String>? permissions}) {
  final user = QaServer.cleaner();
  if (permissions != null) user.permissions = permissions;
  return QaServer(users: [user])..rooms = _rooms();
}

Future<QaApp> _open(WidgetTester tester, QaServer server) {
  _tallScreen(tester);
  return QaApp.signedIn(tester, server, landing: roomsBar);
}

/// Đủ cao để mọi thẻ đều được dựng.
void _tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Phòng [code] trả cách đây 5 phút, dù chạy test lúc nào.
QaOrder _justOut(String code) => QaOrder(
  checkOutAt: DateTime.now()
      .toUtc()
      .subtract(const Duration(minutes: 5))
      .toIso8601String(),
  roomCode: code,
);

final _dialog = find.byType(AlertDialog);
final _anyDialog = find.byType(AlertDialog, skipOffstage: false);
final _tabBar = find.byType(NavigationBar);

Finder _in(Finder scope, String text) =>
    find.descendant(of: scope, matching: find.text(text));

Finder _on(String code, String text) => _in(
  find.ancestor(of: find.text('Phòng $code'), matching: find.byType(RoomCard)),
  text,
);

/// Mở hộp của phòng [code] bằng nút trên thẻ.
Future<void> _ask(
  QaApp app,
  String code, [
  String button = 'Đã dọn xong',
]) async {
  await app.tap(_on(code, button));
  expect(_dialog, findsOneWidget);
}

Future<void> _press(QaApp app, String text) => app.tap(_in(_dialog, text));

void _expectUncertain() {
  expect(_in(_dialog, _uncertain), findsOneWidget);
  expect(_in(_dialog, 'Gửi lại'), findsOneWidget);
  expect(_in(_dialog, 'Đóng'), findsOneWidget);
}

/// Mọi lần gửi đều cùng khoá đúng mẫu, cùng thân.
void _expectSameCommand(QaServer server, List<int?> statuses, String status) {
  final puts = server.puts.toList();
  expect(puts.map((c) => c.status), statuses);
  expect(puts.map((c) => c.key).toSet(), hasLength(1));
  expect(puts.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect(puts.map((c) => c.raw).toSet(), {'{"status":"$status"}'});
  expect(puts.map((c) => c.path).toSet(), hasLength(1));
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
  qaTest('Máy chủ giả làm đúng luật khoá, quyền và ghi của máy chủ thật', (
    tester,
  ) async {
    final server = _server();
    final user = server.users.first;
    final token = (jsonDecode(
      await _raw(
        tester,
        server,
        'POST',
        '/api/auth/app/login',
        body: {'username': _me, 'password': user.password},
      ).then((r) => r.body),
    ) as Map)['accessToken'];
    Future<(int, Object?)> put(
      String status,
      String? key, {
      int room = 11,
    }) async {
      final r = await _raw(
        tester,
        server,
        'PUT',
        '/api/rooms/$room/housekeeping-status',
        body: {'status': status},
        headers: {'authorization': 'Bearer $token', 'Idempotency-Key': ?key},
      );
      final json = jsonDecode(r.body) as Map;
      return (r.statusCode, json['code'] ?? json['changed']);
    }

    expect(await put('CLEAN', null), (400, 'IDEMPOTENCY_KEY_INVALID'));
    expect(await put('CLEAN', 'ngan'), (400, 'IDEMPOTENCY_KEY_INVALID'));
    expect(await put('XONG', 'khoa-mau-1'), (400, 'BAD_REQUEST'));
    expect(await put('CLEAN', 'khoa-mau-1', room: 99), (404, 'NOT_FOUND'));
    expect(server.writes, isEmpty);

    expect(await put('CLEAN', 'khoa-mau-1'), (200, true));
    final first = server.room(11).changedAt;
    expect(await put('CLEAN', 'khoa-mau-1'), (200, true));
    expect(server.room(11).changedAt, first);
    expect(await put('DIRTY', 'khoa-mau-1'), (422, 'IDEMPOTENCY_KEY_REUSED'));
    expect(server.writes, hasLength(1));

    // Khoá mới, CLEAN lên CLEAN: đổi giờ dọn nhưng changed = false
    server.room(11).changedAt = DateTime.utc(2020);
    expect(await put('CLEAN', 'khoa-mau-2'), (200, false));
    expect(server.room(11).changedAt!.year, greaterThan(2020));
    expect(server.writes, hasLength(2));

    // DIRTY lên DIRTY: không đổi gì
    expect(await put('DIRTY', 'khoa-mau-3'), (200, true));
    final dirtyAt = server.room(11).changedAt;
    expect(await put('DIRTY', 'khoa-mau-4'), (200, false));
    expect(server.room(11).changedAt, dirtyAt);
    expect(server.writes, hasLength(3));

    user.permissions = {permShort, permClean};
    expect(await put('DIRTY', 'khoa-mau-5'), (403, 'FORBIDDEN'));
    expect(await put('CLEAN', 'khoa-mau-5'), (200, true));
    user.permissions = {permShort, permDirty};
    expect(await put('DIRTY', 'khoa-mau-6'), (403, 'FORBIDDEN'));
    expect(server.writes, hasLength(4));
  });

  qaTest('C1: vai trò Dọn phòng mở app vào Dọn phòng, gọi đúng tham số', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    expect(server.roomLists.single.query, isEmpty);
    expect(server.schedules.single.query, {
      'date': todayInVietnam(),
      'fromTime': '00:00',
      'toTime': '23:59',
      'view': 'SHORT',
    });
    expect(server.puts, isEmpty);
    for (final code in ['301', '302', '501']) {
      expect(find.text('Phòng $code'), findsOneWidget);
    }
  });

  qaTest('C8: tên khách có trong phản hồi cũng không hiện, không được đọc', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final server = _server()
      ..leakInShort = true
      ..orders = ((_) => [_justOut('302')])
      ..rooms = [
        QaRoom(
          11,
          '301',
          'DIRTY',
          guestName: 'Khách Bí Mật',
          changedBy: 'nguoi.doi',
          foodNote: 'sữa trong tủ lạnh',
          foodReportedAt: DateTime.utc(2026, 12, 23, 3),
          foodReportedBy: 'nguoi.bao',
        ),
        QaRoom(12, '302', 'CLEAN', guestName: 'Khách Bí Mật'),
        QaRoom(13, '303', 'CLEAN', guestName: 'Khách Bí Mật'),
      ];
    final app = await _open(tester, server);
    void expectPrivate(String where) {
      for (final word in ['Bí Mật', 'Khách Mẫu', 'nguoi.', '900001']) {
        expect(app.allText, isNot(contains(word)), reason: '$where: $word');
        expect(
          app.allSemantics,
          isNot(contains(word)),
          reason: '$where, semantics: $word',
        );
      }
    }

    // Phép dò đọc được thẻ thật
    expect(app.allSemantics, contains('sữa trong tủ lạnh'));
    expect(_on('303', 'Khách đang ở'), findsOneWidget);
    expectPrivate('danh sách');
    await _ask(app, '301');
    expectPrivate('hộp xác nhận');
    await _press(app, 'Đã dọn xong');
    expect(find.text('Phòng 301 đã chuyển sang Sạch'), findsOneWidget);
    expectPrivate('sau khi ghi');
    semantics.dispose();
  });

  group('C16:', () {
    for (final (code, id, button, target, before, after) in const [
      ('301', 11, 'Đã dọn xong', 'CLEAN', 'Bẩn', 'Sạch'),
      ('302', 12, 'Báo bẩn', 'DIRTY', 'Sạch', 'Bẩn'),
    ]) {
      qaTest('$button gửi đúng lệnh, thẻ chỉ đổi khi tải lại xong', (
        tester,
      ) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, code, button);
        expect(server.puts, isEmpty);
        final reload = Completer<void>();
        server.holdReply = (c) =>
            c.path == '/api/housekeeping/rooms' ? reload : null;
        final lists = server.roomLists.length;
        final schedules = server.schedules.length;
        await _press(app, button);

        _expectSameCommand(server, [200], target);
        expect(server.puts.single.path, '/api/rooms/$id/housekeeping-status');
        expect(server.writes, [(roomId: id, status: target, by: _me)]);
        expect(_dialog, findsNothing);
        expect(find.text('Phòng $code đã chuyển sang $after'), findsOneWidget);
        expect(server.roomLists, hasLength(lists + 1));
        expect(server.schedules, hasLength(schedules + 1));
        expect(_on(code, before), findsOneWidget);
        expect(_on(code, after), findsNothing);
        await app.tap(_on(code, 'Đang cập nhật…'));
        expect(_dialog, findsNothing);

        reload.complete();
        await app.settle();
        expect(_on(code, after), findsOneWidget);
        expect(_on(code, before), findsNothing);
        expect(server.puts, hasLength(1));
      });
    }

    qaTest('phòng ghi Sạch đã tới giờ out: báo sạch làm hết Bẩn', (
      tester,
    ) async {
      final server = _server()..orders = (_) => [_justOut('302')];
      final app = await _open(tester, server);
      expect(_on('302', 'Bẩn'), findsOneWidget);
      await _ask(app, '302');
      expect(
        _in(
          _dialog,
          'Phòng 302 đã tới giờ out. Ghi nhận đã dọn xong sau khi khách đi.',
        ),
        findsOneWidget,
      );
      await _press(app, 'Đã dọn xong');
      _expectSameCommand(server, [200], 'CLEAN');
      expect(server.writes, [(roomId: 12, status: 'CLEAN', by: _me)]);
      expect(find.text('Đã ghi nhận phòng 302 dọn xong'), findsOneWidget);
      expect(_on('302', 'Sạch'), findsOneWidget);
      expect(_on('302', 'Báo bẩn'), findsOneWidget);
    });
  });

  qaTest('C17: chạm hai lần liền chỉ một yêu cầu; đang gửi không đóng được', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    await _ask(app, '301');
    final gate = Completer<void>();
    server.holdReply = (c) => c.method == 'PUT' ? gate : null;
    final at = tester.getCenter(_in(_dialog, 'Đã dọn xong'));
    await tester.tapAt(at);
    await tester.tapAt(at);
    await app.settle();
    await tester.tapAt(at);
    await tester.binding.handlePopRoute();
    await app.settle();
    await tester.tapAt(const Offset(5, 5));
    await app.settle();
    expect(_in(_dialog, 'Đang gửi…'), findsOneWidget);
    expect(server.puts, hasLength(1));

    gate.complete();
    await app.settle();
    expect(_dialog, findsNothing);
    expect(roomsBar, findsOneWidget);
    expect(server.puts, hasLength(1));
    expect(server.writes, hasLength(1));
  });

  group('Đang gửi,', () {
    Future<(QaApp, Completer<void>)> sending(WidgetTester tester) async {
      final app = await _open(tester, _server());
      await _ask(app, '301');
      final gate = Completer<void>();
      app.server.holdReply = (c) => c.method == 'PUT' ? gate : null;
      await _press(app, 'Đã dọn xong');
      expect(_in(_dialog, 'Đang gửi…'), findsOneWidget);
      return (app, gate);
    }

    qaTest('C32: liên kết sang Lịch out thì hộp mất, không gửi lại', (
      tester,
    ) async {
      final (app, gate) = await sending(tester);
      await _sendLink(tester, '/lich-out');
      await app.settle();
      expect(scheduleBar, findsOneWidget);
      expect(_anyDialog, findsNothing);
      gate.complete();
      await app.settle();
      await app.tap(_in(_tabBar, 'Dọn phòng'));
      expect(_on('301', 'Sạch'), findsOneWidget);
      expect(app.server.puts, hasLength(1));
      expect(app.server.writes, hasLength(1));
    });

    qaTest('C14, C17: chạy nền rồi mở lại thì hộp còn, chỉ một yêu cầu', (
      tester,
    ) async {
      final (app, gate) = await sending(tester);
      app.background();
      await app.settle();
      app.foreground();
      await app.settle();
      expect(_in(_dialog, 'Đang gửi…'), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(_dialog, findsNothing);
      expect(_on('301', 'Sạch'), findsOneWidget);
      _expectSameCommand(app.server, [200], 'CLEAN');
    });
  });

  qaTest('C32: lệnh ghi gặp bắt đổi mật khẩu thì hộp mất, không gửi lại', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    await _ask(app, '301');
    server.users.first.mustChangePassword = true;
    await _press(app, 'Đã dọn xong');
    expect(changeButton, findsOneWidget);
    expect(_anyDialog, findsNothing);
    expect(app.allText, isNot(contains('301')));
    expect(server.puts.map((c) => c.status), [403]);
    expect(server.writes, isEmpty);
  });

  group('C18: Gửi lại cùng khoá, cùng thân, máy chủ ghi một lần,', () {
    Future<void> resend(QaApp app, List<int?> statuses) async {
      final server = app.server;
      _expectUncertain();
      // App không tự gửi lại
      await app.settle();
      expect(server.puts, hasLength(1));
      await _press(app, 'Gửi lại');
      _expectSameCommand(server, statuses, 'CLEAN');
      expect(server.writes, [(roomId: 11, status: 'CLEAN', by: _me)]);
      expect(_dialog, findsNothing);
      expect(find.text('Phòng 301 đã chuyển sang Sạch'), findsOneWidget);
      expect(_on('301', 'Sạch'), findsOneWidget);
    }

    qaTest('đã ghi nhưng mất câu trả lời', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301');
      server.loseReplyOnce.add(_put301);
      await _press(app, 'Đã dọn xong');
      expect(server.writes, hasLength(1));
      await resend(app, [200, 200]);
    });

    qaTest('mất mạng trước khi tới máy chủ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301');
      server.offline = true;
      await _press(app, 'Đã dọn xong');
      expect(server.writes, isEmpty);
      server.offline = false;
      await resend(app, [null, 200]);
    });

    qaTest('trả lời quá chậm nên hết giờ chờ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301');
      final gate = Completer<void>();
      server.holdReply = (c) => c.method == 'PUT' ? gate : null;
      await _press(app, 'Đã dọn xong');
      await tester.pump(const Duration(seconds: 21));
      await app.settle();
      server.holdReply = null;
      await resend(app, [200, 200]);
      // Câu trả lời cũ về muộn không gây thêm gì
      gate.complete();
      await app.settle();
      expect(server.puts, hasLength(2));
      expect(_on('301', 'Sạch'), findsOneWidget);
    });
  });

  group('C19: đóng hộp khi chưa rõ kết quả thì tải lại, hộp mới khoá mới,', () {
    for (final written in [true, false]) {
      qaTest(written ? 'máy chủ đã ghi' : 'máy chủ chưa nhận', (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, '301');
        (written ? server.loseReplyOnce : server.dropRequestOnce).add(_put301);
        await _press(app, 'Đã dọn xong');
        _expectUncertain();
        final lists = server.roomLists.length;
        await _press(app, 'Đóng');
        expect(_dialog, findsNothing);
        expect(server.roomLists, hasLength(lists + 1));
        expect(server.puts, hasLength(1));

        final (button, status) = written
            ? ('Báo bẩn', 'DIRTY')
            : ('Đã dọn xong', 'CLEAN');
        await _ask(app, '301', button);
        await _press(app, button);
        final puts = server.puts.toList();
        expect(puts, hasLength(2));
        expect(puts.last.key, isNot(puts.first.key));
        expect(puts.last.raw, '{"status":"$status"}');
        expect(server.writes.map((w) => w.status), [
          if (written) 'CLEAN',
          status,
        ]);
      });
    }
  });

  group('C20: access token hết hạn lúc gửi,', () {
    qaTest('làm mới rồi gửi lại đúng một lần, cùng khoá', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301');
      server.expireAccessTokens();
      final refreshes = server.refreshes.length;
      await _press(app, 'Đã dọn xong');
      _expectSameCommand(server, [401, 200], 'CLEAN');
      expect(server.refreshes, hasLength(refreshes + 1));
      expect(server.writes, hasLength(1));
      expect(find.text('Phòng 301 đã chuyển sang Sạch'), findsOneWidget);
      app.expectNoReuse();
    });

    for (final (name, arrange) in <(String, void Function(QaServer, bool))>[
      (
        'mất mạng',
        (s, on) => on
            ? s.dropRequestOnce.add(_refresh)
            : expect(s.dropRequestOnce, isEmpty),
      ),
      (
        'máy chủ 503',
        (s, on) => on ? s.down.add(_refresh) : s.down.remove(_refresh),
      ),
    ]) {
      qaTest('làm mới gặp $name rồi Gửi lại: cùng khoá, ghi một lần', (
        tester,
      ) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, '301');
        server.expireAccessTokens();
        arrange(server, true);
        await _press(app, 'Đã dọn xong');
        _expectUncertain();
        _expectSameCommand(server, [401], 'CLEAN');
        expect(server.writes, isEmpty);

        arrange(server, false);
        await _press(app, 'Gửi lại');
        _expectSameCommand(server, [401, 401, 200], 'CLEAN');
        expect(server.writes, hasLength(1));
        expect(_on('301', 'Sạch'), findsOneWidget);
        // Lần làm mới bị lỗi chưa tiêu token, nên gửi lại token đó là đúng
        expect(server.reusedRefreshTokens, 0);
      });
    }

    qaTest('lần gửi sau khi làm mới mất câu trả lời rồi Gửi lại', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301');
      server
        ..expireAccessTokens()
        ..loseReplyWhen = (c) => c.method == 'PUT' && c.status == 200;
      await _press(app, 'Đã dọn xong');
      _expectUncertain();
      await _press(app, 'Gửi lại');
      _expectSameCommand(server, [401, 200, 200], 'CLEAN');
      expect(server.writes, hasLength(1));
      app.expectNoReuse();
    });
  });

  qaTest('C21: người khác vừa báo xong thì báo lại vẫn được, không báo lỗi', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    server.markByOther(11, 'CLEAN');
    await _ask(app, '301');
    await _press(app, 'Đã dọn xong');
    expect(_dialog, findsNothing);
    expect(find.text('Đã ghi nhận phòng 301 dọn xong'), findsOneWidget);
    expect(_on('301', 'Sạch'), findsOneWidget);
    expect(server.room(11).changedBy, _me);

    // Chiều báo bẩn: không ghi gì, câu báo nói rõ
    server.markByOther(12, 'DIRTY');
    final writes = server.writes.length;
    await _ask(app, '302', 'Báo bẩn');
    await _press(app, 'Báo bẩn');
    expect(
      find.text('Phòng 302 đã ở trạng thái Bẩn, không đổi gì'),
      findsOneWidget,
    );
    expect(server.writes, hasLength(writes));
    expect(_on('302', 'Bẩn'), findsOneWidget);
  });

  qaTest('C22: gửi lại sau khi người khác báo bẩn thì thẻ theo máy chủ', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    await _ask(app, '301');
    server.loseReplyOnce.add(_put301);
    await _press(app, 'Đã dọn xong');
    server.markByOther(11, 'DIRTY');
    await _press(app, 'Gửi lại');
    _expectSameCommand(server, [200, 200], 'CLEAN');
    expect(server.writes, [
      (roomId: 11, status: 'CLEAN', by: _me),
      (roomId: 11, status: 'DIRTY', by: 'nguoi.khac'),
    ]);
    expect(_dialog, findsNothing);
    expect(_on('301', 'Bẩn'), findsOneWidget);
    expect(_on('301', 'Sạch'), findsNothing);
    expect(_on('301', 'Đã dọn xong'), findsOneWidget);
  });

  group('C23: máy chủ chưa ghi được, gửi lại cùng khoá,', () {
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
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, '301');
        server.refuseWriteOnce = refusal;
        await _press(app, 'Đã dọn xong');
        expect(_in(_dialog, text), findsOneWidget);
        expect(server.writes, isEmpty);
        expect(server.puts, hasLength(1));
        await _press(app, 'Gửi lại');
        _expectSameCommand(server, [status, 200], 'CLEAN');
        expect(server.writes, hasLength(1));
        expect(_on('301', 'Sạch'), findsOneWidget);
      });
    }
  });

  group('C24: bị từ chối thì chỉ còn Đóng, đóng thì tải lại,', () {
    for (final (status, text) in const [
      (403, _forbidden),
      (404, 'Không tìm thấy phòng.'),
    ]) {
      qaTest('$status', (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        await _ask(app, '301');
        if (status == 403) {
          server.users.first.permissions = {permShort};
        } else {
          server.rooms.removeWhere((r) => r.id == 11);
        }
        await _press(app, 'Đã dọn xong');
        expect(_in(_dialog, text), findsOneWidget);
        expect(
          find.descendant(of: _dialog, matching: find.byType(FilledButton)),
          findsNothing,
        );
        expect(_in(_dialog, 'Gửi lại'), findsNothing);
        final lists = server.roomLists.length;
        await _press(app, 'Đóng');
        expect(_dialog, findsNothing);
        expect(server.puts.single.status, status);
        expect(server.writes, isEmpty);
        expect(server.roomLists, hasLength(lists + 1));
        expect(
          find.text('Phòng 301'),
          status == 403 ? findsOneWidget : findsNothing,
        );
        expect(find.text('Phòng 302'), findsOneWidget);
      });
    }
  });

  qaTest('C25: tải lại lỗi thì phòng đó khoá tới khi tải được, phòng khác '
      'vẫn bấm được', (tester) async {
    final server = _server();
    final app = await _open(tester, server);
    server.down.add('/api/housekeeping/rooms');
    await _ask(app, '301');
    await _press(app, 'Đã dọn xong');
    expect(server.roomLists.last.status, 503);
    expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
    await app.tap(_on('301', 'Đang cập nhật…'));
    expect(_dialog, findsNothing);

    await _ask(app, '501');
    await _press(app, 'Đã dọn xong');
    expect(server.writes.map((w) => w.roomId), [11, 21]);
    // Một nhịp tự tải nữa vẫn lỗi: cả hai còn khoá
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(find.text('Đang cập nhật…'), findsNWidgets(2));
    expect(server.puts, hasLength(2));

    server.down.clear();
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(find.text('Đang cập nhật…'), findsNothing);
    for (final code in ['301', '501']) {
      expect(_on(code, 'Sạch'), findsOneWidget);
      expect(_on(code, 'Báo bẩn'), findsOneWidget);
    }
  });

  qaTest('C26: lần tự tải trước lệnh ghi về sau thì bị bỏ, không mở nút', (
    tester,
  ) async {
    final server = _server();
    final app = await _open(tester, server);
    await _ask(app, '301');
    final gates = <Completer<void>>[];
    server.holdReply = (c) {
      if (c.path != '/api/housekeeping/rooms') return null;
      final gate = Completer<void>();
      gates.add(gate);
      return gate;
    };
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(milliseconds: 100));
    // Lần tự tải đã đọc 301 còn Bẩn, trả lời đang treo
    expect(gates, hasLength(1));
    expect(server.writes, isEmpty);
    await _press(app, 'Đã dọn xong');
    expect(server.writes, hasLength(1));
    expect(gates, hasLength(2));

    gates.first.complete();
    await app.settle();
    expect(_on('301', 'Đang cập nhật…'), findsOneWidget);
    expect(_on('301', 'Đã dọn xong'), findsNothing);
    gates.last.complete();
    await app.settle();
    expect(_on('301', 'Sạch'), findsOneWidget);
    expect(_on('301', 'Báo bẩn'), findsOneWidget);
  });

  group('C27: nút theo quyền,', () {
    qaTest('chỉ báo sạch', (tester) async {
      final server = _server(permissions: {permShort, permClean});
      final app = await _open(tester, server);
      expect(find.text('Báo bẩn'), findsNothing);
      await _ask(app, '301');
      await _press(app, 'Đã dọn xong');
      expect(server.writes, [(roomId: 11, status: 'CLEAN', by: _me)]);
      expect(_on('301', 'Sạch'), findsOneWidget);
      expect(find.text('Báo bẩn'), findsNothing);
    });

    qaTest('chỉ báo bẩn: máy chủ không cho nên không có nút nào', (
      tester,
    ) async {
      _tallScreen(tester);
      final server = _server(permissions: {permShort, permDirty});
      final app = await QaApp.signedIn(tester, server);
      await app.tap(_in(_tabBar, 'Dọn phòng'));
      expect(roomsBar, findsOneWidget);
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Đã dọn xong'), findsNothing);
      expect(find.text('Báo bẩn'), findsNothing);
    });
  });

  qaTest('C28: thiếu quyền xem: hiện câu, không gọi API, không thanh dưới', (
    tester,
  ) async {
    final server = _server(permissions: {permClean, permDirty});
    final app = await _open(tester, server);
    expect(
      find.text(
        'Tài khoản của bạn chưa được xem danh sách phòng. '
        'Nhờ quản lý bật quyền Xem lịch out rút gọn.',
      ),
      findsOneWidget,
    );
    expect(_tabBar, findsNothing);
    final calls = server.calls.length;
    app.background();
    app.foreground();
    await tester.pump(const Duration(minutes: 2));
    expect(server.calls, hasLength(calls));
    for (final path in [
      '/api/housekeeping/rooms',
      '/api/checkout-schedule',
      '/api/facilities',
    ]) {
      expect(server.to(path), isEmpty, reason: path);
    }
  });

  qaTest('C29: chỉ xem lịch: vào Lịch out, mở /don-phong bị đưa về', (
    tester,
  ) async {
    final server = _server(permissions: {permShort});
    final app = await QaApp.signedIn(tester, server);
    expect(_tabBar, findsNothing);
    await _sendLink(tester, '/don-phong');
    await app.settle();
    expect(scheduleBar, findsOneWidget);
    expect(roomsBar, findsNothing);
    expect(server.roomLists, isEmpty);
  });

  group('C32: hộp xác nhận', () {
    qaTest('đang gửi: không chạm được thanh dưới; phiên bị huỷ thì mất cùng dữ '
        'liệu', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final tab = tester.getCenter(_in(_tabBar, 'Lịch out'));
      await _ask(app, '301');
      await tester.tapAt(tab);
      await app.settle();
      expect(_dialog, findsOneWidget);
      expect(scheduleBar, findsNothing);

      server.revokeAllSessions();
      final gate = Completer<void>();
      server.holdReply = (c) => c.method == 'PUT' ? gate : null;
      await _press(app, 'Đã dọn xong');
      await tester.tapAt(tab);
      await app.settle();
      expect(_in(_dialog, 'Đang gửi…'), findsOneWidget);
      expect(roomsBar, findsOneWidget);

      gate.complete();
      await app.settle();
      expect(_anyDialog, findsNothing);
      expect(app.allText, isNot(contains('301')));
      expect(loginButton, findsOneWidget);
      expect(find.text(expiredText), findsOneWidget);
      expect(server.puts, hasLength(1));
      expect(server.writes, isEmpty);
      expect(app.store.token, isNull);
    });

    qaTest('đã ghi, chưa rõ kết quả mà hết phiên: hộp mất, vào lại không tự '
        'gửi, thấy kết quả thật', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _ask(app, '301');
      server.loseReplyOnce.add(_put301);
      await _press(app, 'Đã dọn xong');
      _expectUncertain();
      server.revokeAllSessions();
      await tester.pump(const Duration(seconds: 31));
      await app.settle();
      expect(_anyDialog, findsNothing);
      expect(loginButton, findsOneWidget);
      await app.logIn(server.users.first);
      expect(roomsBar, findsOneWidget);
      expect(_on('301', 'Sạch'), findsOneWidget);
      expect(server.puts, hasLength(1));
      expect(server.writes, hasLength(1));
    });
  });

  qaTest('C33: người sau không thấy bộ lọc, dữ liệu của người trước, kể cả '
      'phản hồi về muộn', (tester) async {
    final next = QaServer.shortUser()
      ..permissions = {permShort, permClean, permDirty};
    final server = _server();
    server.users.add(next);
    final app = await _open(tester, server);
    await app.tap(find.text('Bẩn (2)'));
    expect(find.text('Phòng 302'), findsNothing);

    // Lần tải của người trước còn treo khi đăng xuất
    final old = Completer<void>();
    server.holdReply = (c) => c.path == '/api/housekeeping/rooms' ? old : null;
    await tester.pump(const Duration(seconds: 30));
    await app.tapLogout();
    await app.settle();
    expect(loginButton, findsOneWidget);
    expect(app.allText, isNot(contains('Phòng')));

    server.rooms = [QaRoom(31, '701', 'DIRTY'), QaRoom(32, '702', 'CLEAN')];
    final fresh = Completer<void>();
    server.holdReply = (c) =>
        c.path == '/api/housekeeping/rooms' ? fresh : null;
    await app.logIn(next);
    expect(roomsBar, findsOneWidget);
    expect(find.textContaining('Phòng 30'), findsNothing);
    old.complete();
    await app.settle();
    expect(find.textContaining('Phòng 30'), findsNothing);
    fresh.complete();
    await app.settle();
    // Bộ lọc về Tất cả: thấy cả phòng sạch
    expect(find.text('Phòng 701'), findsOneWidget);
    expect(find.text('Phòng 702'), findsOneWidget);
    expect(find.textContaining('Phòng 30'), findsNothing);
  });
}

/// Gọi thẳng máy chủ giả, không qua app.
Future<http.Response> _raw(
  WidgetTester tester,
  QaServer server,
  String method,
  String path, {
  required Map<String, Object?> body,
  Map<String, String> headers = const {},
}) async {
  final request =
      http.Request(method, Uri.parse('https://qa.example.test$path'))
        ..headers.addAll(headers)
        ..body = jsonEncode(body);
  final reply = server.send(request).then(http.Response.fromStream);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
  return reply;
}
