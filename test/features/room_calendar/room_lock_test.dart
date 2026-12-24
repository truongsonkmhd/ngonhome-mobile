import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/auto_refresh_binding.dart';
import 'package:ngonhome_mobile/features/room_calendar/data/room_calendar.dart';
import 'package:ngonhome_mobile/features/room_calendar/data/room_calendar_repository.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_calendar_controller.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_calendar_page.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_lock_dialogs.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'calendar_test_support.dart';

const _view = 'booking.view';
const _create = 'booking.create';

ApiException _error(int status, String code, [String message = 'Câu mẫu']) =>
    ApiException(status: status, code: code, message: message);

final _dialog = find.byType(AlertDialog);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);

void main() {
  late FakeRoomCalendarRepository repo;
  late FakeServer server;
  late List<String> permissions;
  late List<Map<String, Object?>> rooms;
  late List<Map<String, Object?>> orders;
  late List<Map<String, Object?>> locks;
  late DateTime now;

  setUpAll(loadRealFonts);

  setUp(() {
    permissions = [_view, _create];
    rooms = [roomJson(301), roomJson(303, suspended: true)];
    orders = [];
    locks = [];
    now = at(23, 10, 10);
    repo = FakeRoomCalendarRepository()
      ..onDay = (date) => calendarJson(
        day: date.day,
        rooms: rooms,
        orders: orders,
        locks: locks,
      );
    // Máy chủ giả ghi thật vào danh sách khoá
    repo.onWrite = (call) {
      if (call.unlockId != null) {
        locks.removeWhere((l) => l['id'] == call.unlockId);
        return null;
      }
      final lock = lockJson(
        9,
        call.roomId!,
        call.startsAt!,
        call.endsAt!,
        kind: call.kind!.wire,
        note: call.note,
      );
      locks.add(lock);
      return lock;
    };
  });

  Future<void> open(WidgetTester tester, {bool tall = true}) async {
    if (tall) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 1600);
      addTearDown(tester.view.reset);
    }
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(
      testApp(
        RoomCalendarPage(
          session: server.session,
          repository: repo,
          schedules: FakeScheduleRepository()
            ..onFacilities = () => [facility(1), facility(2)],
          memory: RoomCalendarMemory(),
          now: () => now,
          onOpenOrder: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(_button(label).last);
    await tester.pumpAndSettle();
  }

  Finder inDialog(String label) =>
      find.descendant(of: _dialog, matching: _button(label));

  Future<void> submit(WidgetTester tester, String label) async {
    await tester.tap(inDialog(label));
    await tester.pumpAndSettle();
  }

  group('Gọi máy chủ:', () {
    test('K2: khoá gửi đúng đường dẫn, khoá chống trùng, giờ UTC', () async {
      final server = FakeServer();
      await server.signIn();
      server.routes['/api/room-locks'] = (_) => jsonResponse({
        'items': [lockJson(9, 301, at(23, 14), at(24, 12))],
      }, status: 201);
      final repository = HttpRoomCalendarRepository(server.api);
      Future<RoomLock> lock(int roomId, String note) => repository.lock(
        roomId: roomId,
        startsAt: at(23, 14).toLocal(),
        endsAt: at(24, 12).toLocal(),
        kind: RoomLockKind.guestHold,
        note: note,
        idempotencyKey: 'khoa-mau-1',
      );
      final made = await lock(301, '');
      final request = server.requests.last;
      expect(request.method, 'POST');
      expect(request.headers['Idempotency-Key'], 'khoa-mau-1');
      expect(bodyOf(request), {
        'roomIds': [301],
        'startsAt': '2026-12-23T07:00:00.000Z',
        'endsAt': '2026-12-24T05:00:00.000Z',
        'kind': 'GUEST_HOLD',
        'note': null,
      });
      expect(made.id, 9);
      expect(made.createdBy, 'user:nhanvien.mau');
      await lock(301, 'Ghi chú');
      expect(bodyOf(server.requests.last)['note'], 'Ghi chú');
      // Trả lời của phòng khác thì không coi là đã khoá
      await expectLater(lock(302, ''), throwsA(isA<ApiException>()));
    });

    test('K2: mở khoá là DELETE, 204 rỗng là xong', () async {
      final server = FakeServer();
      await server.signIn();
      server.routes['/api/room-locks/9'] = (_) => http.Response('', 204);
      await HttpRoomCalendarRepository(server.api)
          .unlock(9, idempotencyKey: 'khoa-mau-2');
      final request = server.requests.last;
      expect(request.method, 'DELETE');
      expect(request.headers['Idempotency-Key'], 'khoa-mau-2');
      expect(request.body, isEmpty);
    });
  });

  group('Nút:', () {
    testWidgets('K1: phòng ngừng bán không khoá được, khoá cũ vẫn mở được', (
      tester,
    ) async {
      locks = [lockJson(5, 303, at(23, 6), at(25, 9))];
      await open(tester);
      expect(_button('Khoá phòng'), findsOneWidget);
      expect(_button('Mở khoá'), findsOneWidget);
    });

    testWidgets('K1: thiếu booking.create thì chỉ xem', (tester) async {
      permissions = [_view];
      locks = [lockJson(5, 301, at(23, 6), at(25, 9))];
      await open(tester);
      expect(find.textContaining('Sửa phòng'), findsOneWidget);
      expect(_button('Khoá phòng'), findsNothing);
      expect(_button('Mở khoá'), findsNothing);
    });

    testWidgets('ngày đã qua chỉ để xem', (tester) async {
      locks = [lockJson(5, 301, at(22, 6), at(22, 9))];
      await open(tester);
      await tester.tap(find.byTooltip('Ngày trước'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sửa phòng'), findsOneWidget);
      expect(_button('Khoá phòng'), findsNothing);
      expect(_button('Mở khoá'), findsNothing);
    });
  });

  group('Khoá:', () {
    testWidgets('K3: điền sẵn từ nửa giờ kế tiếp tới đơn sau, gửi một lệnh, '
        'báo theo lịch tải lại', (tester) async {
      orders = [
        orderJson(1, 301, at(23, 1), at(23, 5), status: 'COMPLETED'),
        orderJson(2, 301, at(23, 20), at(24, 12)),
      ];
      var written = 0;
      void count() => written++;
      orderWrites.addListener(count);
      addTearDown(() => orderWrites.removeListener(count));
      await open(tester);
      final before = repo.calls.length;
      await tap(tester, 'Khoá phòng');
      expect(repo.calls, hasLength(before + 1));
      expect(find.text('Khoá phòng 301'), findsWidgets);
      expect(find.text('Cơ sở Mẫu 1'), findsWidgets);
      expect(find.text('23/12/2026 10:30'), findsOneWidget);
      expect(find.text('23/12/2026 20:00'), findsOneWidget);
      expect(find.text('Khoá 9 giờ 30 phút'), findsOneWidget);
      await tap(tester, 'Khoá phòng');
      final call = repo.writes.single;
      expect(call.startsAt, at(23, 10, 30));
      expect(call.endsAt, at(23, 20));
      expect(call.kind, RoomLockKind.maintenance);
      expect(call.note, '');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Đã khoá phòng 301'), findsOneWidget);
      expect(_button('Mở khoá'), findsOneWidget);
      expect(written, 1);
    });

    testWidgets('K3: ngày sau điền cả ngày; hết khoảng trống thì để trống', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      await tap(tester, 'Khoá phòng');
      expect(find.text('24/12/2026 00:00'), findsOneWidget);
      expect(find.text('25/12/2026 00:00'), findsOneWidget);
      await submit(tester, 'Huỷ');
      expect(repo.writes, isEmpty);

      orders = [orderJson(1, 301, at(24, 0), at(25, 12))];
      await tap(tester, 'Khoá phòng');
      expect(find.text('Chọn ngày và giờ'), findsNWidgets(2));
      await submit(tester, 'Khoá phòng');
      expect(find.text('Hãy chọn giờ bắt đầu'), findsOneWidget);
      expect(find.text('Hãy chọn giờ kết thúc'), findsOneWidget);
      expect(repo.writes, isEmpty);
    });

    test('K4: giới hạn giờ và ghi chú', () {
      final now = at(23, 10);
      String? end(DateTime start, DateTime end) =>
          LockDraft(start: start, end: end).endError(now);
      expect(end(at(23, 12), at(23, 12)), contains('sau giờ bắt đầu'));
      expect(end(at(23, 8), at(23, 10)), contains('đã qua'));
      // Đang hỏng từ sáng thì khoá từ sáng được
      expect(end(at(23, 8), at(23, 11)), isNull);
      final start = at(23, 12);
      expect(end(start, start.add(const Duration(days: 366))), isNull);
      expect(
        end(start, start.add(const Duration(days: 366, minutes: 1))),
        contains('366 ngày'),
      );
      final draft = LockDraft()..note = 'a' * 500;
      expect(draft.noteError, isNull);
      draft.note += 'b';
      expect(draft.noteError, isNotNull);
      expect(
        formatLockLength(at(23, 8), at(25, 11, 30)),
        '2 ngày 3 giờ 30 phút',
      );
    });

    testWidgets('K4: giờ kết thúc sai thì chưa gửi; sửa giờ, loại, ghi chú '
        'thì gửi đúng', (tester) async {
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await tester.tap(find.text('24/12/2026 00:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('22'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Giờ kết thúc phải sau giờ bắt đầu'), findsOneWidget);
      await submit(tester, 'Khoá phòng');
      expect(repo.writes, isEmpty);
      await tester.tap(find.text('22/12/2026 00:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('25'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Khách đặt'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Đừng ghi số điện thoại'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  Giữ cho khách quen ');
      await submit(tester, 'Khoá phòng');
      final call = repo.writes.single;
      expect(call.endsAt, at(25, 0));
      expect(call.kind, RoomLockKind.guestHold);
      expect(call.note, 'Giữ cho khách quen');
    });

    testWidgets('K5: trùng đơn: hiện câu máy chủ, không báo xong; Sửa lại giữ '
        'nội dung, dùng khoá mới', (tester) async {
      final accept = repo.onWrite;
      repo.onWrite = (_) {
        orders = [orderJson(7, 301, at(23, 18), at(24, 12))];
        throw _error(
          409,
          'ROOM_LOCK_ORDER_OVERLAP',
          'Phòng 301 đã có đơn 7, không khoá được.',
        );
      };
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await tester.enterText(find.byType(TextField), 'Hỏng điều hoà');
      await submit(tester, 'Khoá phòng');
      expect(
        find.textContaining('Phòng 301 đã có đơn 7, không khoá được.'),
        findsOneWidget,
      );
      expect(inDialog('Gửi lại'), findsNothing);
      repo.onWrite = accept;
      await submit(tester, 'Sửa lại');
      expect(_dialog, findsOneWidget);
      expect(find.text('Hỏng điều hoà'), findsOneWidget);
      expect(find.textContaining('Khách Mẫu 7'), findsOneWidget);
      await submit(tester, 'Khoá phòng');
      expect(repo.writes, hasLength(2));
      expect(repo.writes.map((w) => w.key).toSet(), hasLength(2));
    });

    testWidgets('K5: trùng khoá khác, đóng hộp: lịch có khoá kia, không có câu '
        'đã khoá', (tester) async {
      repo.onWrite = (_) {
        locks = [lockJson(3, 301, at(23, 9), at(23, 22))];
        throw _error(409, 'ROOM_LOCK_OVERLAP', 'Phòng 301 đã bị khoá trùng.');
      };
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await submit(tester, 'Khoá phòng');
      expect(find.text('Phòng 301 đã bị khoá trùng.'), findsOneWidget);
      await submit(tester, 'Đóng');
      expect(find.textContaining('Đã khoá'), findsNothing);
      expect(find.textContaining('có thể đã được ghi'), findsNothing);
      expect(_button('Mở khoá'), findsOneWidget);
    });

    testWidgets('K6: bấm đúp nút và hộp: một lệnh', (tester) async {
      final gate = Completer<Map<String, Object?>?>();
      repo.onWrite = (_) => gate.future;
      await open(tester);
      final card = tester.getCenter(_button('Khoá phòng'));
      await tester.tapAt(card);
      await tester.tapAt(card);
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      final send = tester.getCenter(inDialog('Khoá phòng'));
      await tester.tapAt(send);
      await tester.tapAt(send);
      await tester.pump();
      await tester.tapAt(send);
      await tester.pump();
      expect(repo.writes, hasLength(1));
      // Đang gửi thì không sửa được nội dung
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      gate.complete(lockJson(9, 301, at(23, 10, 30), at(24, 0)));
      await tester.pumpAndSettle();
      expect(repo.writes, hasLength(1));
      expect(_dialog, findsNothing);
    });

    testWidgets('K7: chưa rõ kết quả thì gửi lại cùng khoá, cùng nội dung', (
      tester,
    ) async {
      final accept = repo.onWrite;
      final answers = [
        const ApiException.network(),
        _error(500, 'INTERNAL_ERROR'),
        _error(409, 'IN_PROGRESS'),
        _error(503, 'BUSY'),
      ];
      repo.onWrite = (call) =>
          answers.isNotEmpty ? throw answers.removeAt(0) : accept(call);
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await submit(tester, 'Khoá phòng');
      now = now.add(const Duration(hours: 1));
      for (var i = 0; i < 4; i++) {
        await submit(tester, 'Gửi lại');
      }
      expect(repo.writes, hasLength(5));
      expect(repo.writes.toSet(), hasLength(1));
      expect(find.textContaining('Đã khoá phòng 301'), findsOneWidget);
    });

    testWidgets('K7: mất câu trả lời rồi đóng hộp: nói có thể đã ghi, lịch cho '
        'thấy khoá', (tester) async {
      final accept = repo.onWrite;
      repo.onWrite = (call) {
        accept(call);
        throw const ApiException.network();
      };
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await submit(tester, 'Khoá phòng');
      await submit(tester, 'Đóng');
      expect(find.textContaining('có thể đã được ghi'), findsOneWidget);
      expect(find.textContaining('Đã khoá'), findsNothing);
      expect(_button('Mở khoá'), findsOneWidget);
    });

    testWidgets('gửi lại cùng khoá mà khoá đã bị mở: không báo đã khoá', (
      tester,
    ) async {
      repo.onWrite = (call) => lockJson(9, 301, call.startsAt!, call.endsAt!);
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await submit(tester, 'Khoá phòng');
      expect(find.textContaining('vừa được người khác mở'), findsOneWidget);
      expect(find.textContaining('Đã khoá'), findsNothing);
    });

    testWidgets('không tải lại được, phòng vừa ngừng bán: không mở hộp', (
      tester,
    ) async {
      await open(tester);
      final day = repo.onDay;
      repo.onDay = (_) => throw const ApiException.network();
      await tap(tester, 'Khoá phòng');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Chưa tải lại được lịch'), findsOneWidget);
      repo.onDay = day;
      rooms = [roomJson(301, suspended: true)];
      await tap(tester, 'Khoá phòng');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Phòng vừa thay đổi'), findsOneWidget);
    });

    testWidgets('ngay sau giờ khách trả: nhắc giờ dọn, câu từ chối cũng nói', (
      tester,
    ) async {
      orders = [orderJson(1, 301, at(23, 8), at(23, 12))];
      repo.onWrite = (_) =>
          throw _error(409, 'ROOM_LOCK_ORDER_OVERLAP', 'Phòng đã có đơn 1.');
      await open(tester);
      await tap(tester, 'Khoá phòng');
      expect(find.text('23/12/2026 12:00'), findsOneWidget);
      expect(find.textContaining('còn tính giờ dọn'), findsOneWidget);
      await submit(tester, 'Khoá phòng');
      expect(
        find.text(
          'Phòng đã có đơn 1. Máy chủ tính cả giờ dọn sau khi khách trả.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('nội dung sửa dở mở lại ở ngày khác: giữ ghi chú, gợi ý lại '
        'giờ', (tester) async {
      repo.onWrite = (_) => throw _error(409, 'ROOM_LOCK_OVERLAP');
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await tester.enterText(find.byType(TextField), 'Hỏng điều hoà');
      await submit(tester, 'Khoá phòng');
      final day = repo.onDay;
      repo.onDay = (_) => throw const ApiException.network();
      await submit(tester, 'Sửa lại');
      repo.onDay = day;
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      await tap(tester, 'Khoá phòng');
      expect(find.text('Hỏng điều hoà'), findsOneWidget);
      expect(find.text('24/12/2026 00:00'), findsOneWidget);
      expect(find.text('23/12/2026 10:30'), findsNothing);
    });

    testWidgets(
      'Sửa lại mà không tải lại được lịch: lần bấm sau còn nội dung',
      (tester) async {
        repo.onWrite = (_) => throw _error(409, 'ROOM_LOCK_OVERLAP');
        await open(tester);
        await tap(tester, 'Khoá phòng');
        await tester.enterText(find.byType(TextField), 'Hỏng điều hoà');
        await submit(tester, 'Khoá phòng');
        final day = repo.onDay;
        repo.onDay = (_) => throw const ApiException.network();
        await submit(tester, 'Sửa lại');
        expect(_dialog, findsNothing);
        repo.onDay = day;
        await tap(tester, 'Khoá phòng');
        expect(find.text('Hỏng điều hoà'), findsOneWidget);
      },
    );

    testWidgets(
      'máy chủ đã nhận mà không tải lại được lịch: không nói đã khoá',
      (tester) async {
        final accept = repo.onWrite;
        repo.onWrite = (call) {
          repo.onDay = (_) => throw const ApiException.network();
          return accept(call);
        };
        await open(tester);
        await tap(tester, 'Khoá phòng');
        await submit(tester, 'Khoá phòng');
        expect(find.textContaining('Máy chủ đã nhận lệnh'), findsOneWidget);
        expect(find.textContaining('Đã khoá'), findsNothing);
      },
    );

    testWidgets('chọn cơ sở khác khi đang tải lại sau khi khoá: không báo khoá '
        'bị mở', (tester) async {
      rooms = [roomJson(301), roomJson(501, facilityId: 2)];
      await open(tester);
      await tap(tester, 'Khoá phòng');
      expect(_dialog, findsOneWidget);
      await submit(tester, 'Huỷ');
      await tester.tap(_button('Khoá phòng').first);
      await tester.pumpAndSettle();
      final accept = repo.onWrite;
      final gate = Completer<void>();
      repo.onWrite = (call) {
        final lock = accept(call);
        repo.onDay = (date) async {
          await gate.future;
          return calendarJson(
            day: date.day,
            rooms: [roomJson(501, facilityId: 2)],
          );
        };
        return lock;
      };
      await submit(tester, 'Khoá phòng');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Đã khoá phòng 301'), findsOneWidget);
    });

    testWidgets('mất câu trả lời rồi bị chặn quyền: vẫn nói có thể đã ghi', (
      tester,
    ) async {
      final answers = [
        const ApiException.network(),
        _error(403, 'FORBIDDEN', 'Không có quyền.'),
      ];
      repo.onWrite = (_) => throw answers.removeAt(0);
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await submit(tester, 'Khoá phòng');
      await submit(tester, 'Gửi lại');
      await submit(tester, 'Đóng');
      expect(find.textContaining('có thể đã được ghi'), findsOneWidget);
    });

    testWidgets('khách trước chưa trả phòng thì nhắc', (tester) async {
      orders = [orderJson(1, 301, at(22, 14), at(23, 8), status: 'IN_STAY')];
      await open(tester);
      await tap(tester, 'Khoá phòng');
      expect(find.textContaining('Khách trước chưa trả phòng'), findsWidgets);
    });
  });

  group('Mở khoá:', () {
    testWidgets('K11: hỏi lại, nêu cả khoảng và nhắc khoá Khách đặt', (
      tester,
    ) async {
      locks = [
        lockJson(
          5,
          301,
          at(22, 6),
          at(25, 9),
          kind: 'GUEST_HOLD',
          note: 'Ghi chú khoá',
        ),
      ];
      await open(tester);
      await tap(tester, 'Mở khoá');
      Finder text(String text) =>
          find.descendant(of: _dialog, matching: find.textContaining(text));
      expect(text('06:00 22/12/2026'), findsOneWidget);
      expect(text('09:00 25/12/2026'), findsOneWidget);
      expect(text('Ghi chú khoá'), findsOneWidget);
      expect(text('nhanvien.mau'), findsOneWidget);
      expect(text('đang giữ cho khách'), findsOneWidget);
      expect(repo.writes, isEmpty);
      await submit(tester, 'Mở khoá');
      expect(repo.writes.single.unlockId, 5);
      expect(find.text('Đã mở khoá phòng 301'), findsOneWidget);
      expect(_button('Mở khoá'), findsNothing);
    });

    testWidgets('K7: chưa rõ kết quả thì gửi lại cùng khoá', (tester) async {
      locks = [lockJson(5, 301, at(23, 6), at(25, 9))];
      final accept = repo.onWrite;
      repo.onWrite = (call) {
        accept(call);
        repo.onWrite = accept;
        throw const ApiException.network();
      };
      await open(tester);
      await tap(tester, 'Mở khoá');
      await submit(tester, 'Mở khoá');
      await submit(tester, 'Gửi lại');
      expect(repo.writes, hasLength(2));
      expect(repo.writes.toSet(), hasLength(1));
      expect(find.text('Đã mở khoá phòng 301'), findsOneWidget);
    });

    testWidgets('đổi ngày khi đang tải để mở hộp: dừng, nói đúng lý do', (
      tester,
    ) async {
      locks = [lockJson(5, 301, at(23, 6), at(23, 22))];
      await open(tester);
      final gate = Completer<void>();
      final day = repo.onDay;
      repo.onDay = (date) async {
        await gate.future;
        return day(date);
      };
      await tester.tap(_button('Mở khoá'));
      await tester.pump();
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('Khoá này vừa được mở'), findsNothing);
      expect(
        find.textContaining('chuyển sang ngày hoặc cơ sở'),
        findsOneWidget,
      );
    });

    testWidgets('khoá đã hết giờ thì không có nút mở', (tester) async {
      locks = [lockJson(5, 301, at(23, 6), at(23, 9))];
      await open(tester);
      expect(find.textContaining('Sửa phòng'), findsOneWidget);
      expect(_button('Mở khoá'), findsNothing);
    });

    testWidgets('K9: người khác đã mở trước khi bấm thì không mở hộp', (
      tester,
    ) async {
      locks = [lockJson(5, 301, at(23, 6), at(25, 9))];
      await open(tester);
      locks = [];
      await tap(tester, 'Mở khoá');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Khoá này vừa được mở'), findsOneWidget);
      expect(repo.writes, isEmpty);
    });
  });

  group('K12: quyền, phiên:', () {
    Future<void> revoke(WidgetTester tester) async {
      permissions = [_view];
      unawaited(server.session.reloadPermissions());
      await tester.pumpAndSettle();
    }

    testWidgets('quyền đã đổi trước khi bấm: không mở hộp', (tester) async {
      await open(tester);
      permissions = [_view];
      await tap(tester, 'Khoá phòng');
      expect(_dialog, findsNothing);
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
    });

    testWidgets('rút quyền khi đang chọn ngày: gỡ cả bảng chọn lẫn hộp', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await tester.tap(find.text('24/12/2026 00:00'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await revoke(tester);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(_dialog, findsNothing);
      expect(find.byType(RoomCalendarPage), findsOneWidget);
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
      expect(repo.writes, isEmpty);
    });

    testWidgets('rút quyền khi đang gửi: gỡ hộp, có kết quả thì tải lại', (
      tester,
    ) async {
      final gate = Completer<void>();
      final accept = repo.onWrite;
      repo.onWrite = (call) async {
        await gate.future;
        return accept(call);
      };
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await tester.tap(inDialog('Khoá phòng'));
      await tester.pump();
      await revoke(tester);
      expect(_dialog, findsNothing);
      expect(find.textContaining('có thể đã được ghi'), findsOneWidget);
      final before = repo.calls.length;
      gate.complete();
      await tester.pumpAndSettle();
      expect(repo.calls.length, greaterThan(before));
      expect(find.textContaining('Sửa phòng'), findsOneWidget);
    });

    testWidgets('rời màn khi đang gửi: các màn khác vẫn được báo tải lại', (
      tester,
    ) async {
      final gate = Completer<void>();
      final accept = repo.onWrite;
      repo.onWrite = (call) async {
        await gate.future;
        return accept(call);
      };
      await open(tester);
      await tap(tester, 'Khoá phòng');
      await tester.tap(inDialog('Khoá phòng'));
      await tester.pump();
      var written = 0;
      void count() => written++;
      orderWrites.addListener(count);
      addTearDown(() => orderWrites.removeListener(count));
      await tester.pumpWidget(const SizedBox());
      gate.complete();
      await tester.pumpAndSettle();
      expect(written, 1);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('K13: 360 dp, chữ 200%: đủ chữ, đủ nhãn, chỗ chạm đủ lớn', (
    tester,
  ) async {
    useSmallScreenLargeText(tester);
    locks = [lockJson(5, 301, at(23, 18), at(25, 9), note: 'Ghi chú khoá')];
    final handle = tester.ensureSemantics();
    await open(tester, tall: false);
    Future<void> check() async {
      expectNoClippedText(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }

    await tester.scrollUntilVisible(
      find.text('Khoá phòng'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Khoá phòng 301'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('^Mở khoá phòng 301, Sửa phòng')),
      findsOneWidget,
    );
    await tap(tester, 'Khoá phòng');
    expect(_dialog, findsOneWidget);
    await check();
    await submit(tester, 'Huỷ');
    await tester.ensureVisible(find.text('Mở khoá'));
    await tester.pumpAndSettle();
    await tap(tester, 'Mở khoá');
    expect(_dialog, findsOneWidget);
    await check();
    handle.dispose();
  });
}
