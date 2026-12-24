import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule_repository.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/cleaning_task.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/food.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_repository.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/housekeeping_page.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_board_filter.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_card.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/write_dialog.dart';

import '../../../core/support/fake_server.dart';
import '../../auth/ui/ui_test_support.dart';
import '../../checkout_schedule/ui/schedule_test_support.dart';
import 'housekeeping_test_support.dart';

const _all = [viewShort, markClean, markDirty];
const _roomsPath = '/api/housekeeping/rooms';
const _putPath = '/api/rooms/301/housekeeping-status';
const _outsWarning =
    'Chưa tải được giờ trả phòng. Phòng khách vừa trả có thể chưa hiện Bẩn.';
const _tasksWarning =
    'Chưa tải được việc dọn. '
    'Phòng đang có người dọn có thể vẫn hiện Bẩn.';
const _noAccess =
    'Tài khoản của bạn chưa được xem danh sách phòng. '
    'Nhờ quản lý bật quyền Xem lịch out rút gọn.';

Future<FakeServer> _signIn(WidgetTester tester, List<String> perms) async {
  final server = FakeServer();
  server.routes[FakeServer.me] = (_) =>
      jsonResponse({...meJson(), 'permissions': perms});
  final done = server.signIn();
  await tester.pump();
  await done;
  expect(server.session.status, SessionStatus.signedIn);
  return server;
}

FakeScheduleRepository _noOuts() =>
    FakeScheduleRepository()..onGet = (_) => schedule([]);

Future<FakeServer> _open(
  WidgetTester tester,
  HousekeepingRepository repo, {
  CheckoutScheduleRepository? schedules,
  List<String> permissions = _all,
  RoomBoardFilterMemory? memory,
  DateTime Function()? now,
}) async {
  final server = await _signIn(tester, permissions);
  await tester.pumpWidget(
    testApp(
      HousekeepingPage(
        session: server.session,
        repository: repo,
        schedules: schedules ?? _noOuts(),
        memory: memory ?? RoomBoardFilterMemory(),
        now: now ?? () => afternoon,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return server;
}

Finder _card(String code) => find.ancestor(
  of: find.text('Phòng $code'),
  matching: find.byType(RoomCard),
);

/// Chữ [text] trên thẻ của phòng [code].
Finder _on(String code, String text) =>
    find.descendant(of: _card(code), matching: find.text(text));

final _dialog = find.byType(AlertDialog);

Finder _inDialog(String text) =>
    find.descendant(of: _dialog, matching: find.text(text));

/// Mở hộp của phòng [code] bằng nút [button] trên thẻ.
Future<void> _openDialog(
  WidgetTester tester,
  String code, [
  String button = 'Đã dọn xong',
]) async {
  await tester.ensureVisible(_on(code, button));
  await tester.pumpAndSettle();
  await tester.tap(_on(code, button));
  await tester.pumpAndSettle();
  expect(_dialog, findsOneWidget);
}

Future<void> _press(WidgetTester tester, String text) async {
  await tester.tap(_inDialog(text));
  await tester.pumpAndSettle();
}

ApiException _error(int status, String code, [String message = 'Câu mẫu.']) =>
    ApiException(status: status, code: code, message: message);

void main() {
  group('Xem phòng', () {
    testWidgets('C1, C8: gọi đúng tham số, không hiện tên khách', (
      tester,
    ) async {
      final server = await _signIn(tester, _all);
      const schedulePath = '/api/checkout-schedule';
      server.routes[_roomsPath] = (_) => jsonResponse({
        'items': [
          {
            'roomId': 301,
            'roomCode': '301',
            'facilityId': 1,
            'housekeepingStatus': 'CLEAN',
            'salesSuspended': false,
            'occupied': true,
            'changedAt': null,
            'guestName': 'Khách Mẫu A',
            'foodNote': null,
            'foodReportedAt': null,
            'foodReportedBy': null,
          },
        ],
      });
      server.routes[schedulePath] = (_) => jsonResponse({
        'view': 'SHORT',
        'rows': <Object>[],
        'roomCount': 0,
        'text': '',
      });
      await tester.pumpWidget(
        testApp(
          HousekeepingPage(
            session: server.session,
            repository: HttpHousekeepingRepository(server.api),
            schedules: HttpCheckoutScheduleRepository(server.api),
            memory: RoomBoardFilterMemory(),
            now: () => afternoon,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(server.to(_roomsPath).single.url.query, isEmpty);
      expect(server.to(schedulePath).single.url.queryParameters, {
        'date': '2026-12-23',
        'fromTime': '00:00',
        'toTime': '23:59',
        'view': 'SHORT',
      });
      expect(find.text('Dọn phòng'), findsOneWidget);
      expect(_on('301', 'Có khách'), findsOneWidget);
      expect(_on('301', 'Khách đang ở'), findsOneWidget);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
    });

    testWidgets('C2–C6: thẻ theo trạng thái, đúng nút, đúng thứ tự', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 6000);
      addTearDown(tester.view.reset);
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [
          room('301'),
          room('302', occupied: true),
          room('303'),
          room('304', dirty: true),
          room('305'),
          room('305', facilityId: 2),
        ];
      final schedules = FakeScheduleRepository()
        ..onFacilities = (() => [facility(1), facility(2)])
        ..onGet = (_) => schedule([
          row('303', checkOutAt: at(14, 7)),
          row('304', checkOutAt: at(14, 10)),
          row('305', checkOutAt: at(12)),
        ]);
      await _open(tester, repo, schedules: schedules);
      await tester.pumpAndSettle();
      expect(
        [
          for (final card in tester.widgetList<RoomCard>(find.byType(RoomCard)))
            card.entry.room.roomId,
        ],
        [304, 305, 303, 302, 301, 1305],
      );
      for (final (code, state, reason, button) in [
        ('304', 'Bẩn', 'Chờ dọn', 'Đã dọn xong'),
        ('303', 'Sắp bẩn', 'Khách out sau 10 phút (14:07)', 'Báo bẩn'),
        ('302', 'Có khách', 'Khách đang ở', 'Báo bẩn'),
        ('301', 'Sạch', 'Sẵn sàng đón khách', 'Báo bẩn'),
      ]) {
        for (final text in [state, reason, button]) {
          expect(_on(code, text), findsOneWidget, reason: '$code $text');
        }
        expect(
          find.descendant(
            of: _card(code),
            matching: find.byWidgetPredicate(
              (w) => w is FilledButton || w is OutlinedButton,
            ),
          ),
          findsOneWidget,
        );
      }
      expect(find.text('Đã tới giờ out 12:00, chờ dọn'), findsOneWidget);
      expect(find.text('Cơ sở Mẫu 1'), findsOneWidget);
      expect(find.text('5 phòng, 2 bẩn'), findsOneWidget);
      expect(find.text('1 phòng, 0 bẩn'), findsOneWidget);
    });

    testWidgets('Đồ ăn: nội dung và giờ báo theo giờ Việt Nam', (tester) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [
          room(
            '301',
            food: '  Bánh kem trong tủ lạnh ',
            foodAt: DateTime.utc(2026, 12, 22, 18, 5),
          ),
          room('302', food: '  '),
        ];
      await _open(tester, repo);
      expect(_on('301', 'Khách có đồ ăn'), findsOneWidget);
      expect(_on('301', 'Bánh kem trong tủ lạnh'), findsOneWidget);
      expect(_on('301', 'Báo lúc 01:05 23/12/2026'), findsOneWidget);
      expect(find.text('Khách có đồ ăn'), findsOneWidget);
    });

    testWidgets('C7, C9: số trên chip bằng số thẻ, chip rỗng có câu riêng', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 6000);
      addTearDown(tester.view.reset);
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [
          room('301', dirty: true, food: 'hoa quả'),
          room('302', dirty: true, suspended: true),
          room('303', occupied: true),
          room('304'),
          room('305'),
          room('306'),
        ];
      final schedules = FakeScheduleRepository()
        ..onGet = (_) => schedule([row('304', checkOutAt: at(14, 5))]);
      await _open(tester, repo, schedules: schedules);
      for (final (label, count) in [
        ('Tất cả', 5),
        ('Bẩn', 1),
        ('Sắp bẩn', 1),
        ('Sạch', 2),
        ('Có đồ ăn', 1),
      ]) {
        await tester.tap(find.text('$label ($count)'));
        await tester.pump();
        expect(find.byType(RoomCard), findsNWidgets(count), reason: label);
      }
      expect(find.text('Phòng 302'), findsNothing);

      repo.onRooms = (_) => [];
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      for (final (label, empty) in [
        ('Tất cả', 'Không có phòng'),
        ('Bẩn', 'Không có phòng bẩn'),
        ('Sắp bẩn', 'Không có phòng sắp bẩn'),
        ('Sạch', 'Không có phòng sạch trống'),
        ('Có đồ ăn', 'Không có phòng có đồ ăn'),
      ]) {
        await tester.tap(find.text('$label (0)'));
        await tester.pump();
        expect(find.text(empty), findsOneWidget);
        expect(find.byType(RoomCard), findsNothing);
      }
    });

    testWidgets('C10: đổi cơ sở nhanh hai lần, hiện cơ sở chọn sau cùng', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      final schedules = _noOuts()
        ..onFacilities = () => [facility(1), facility(2), facility(3)];
      await _open(tester, repo, schedules: schedules);
      final gates = <int?, Completer<List<HousekeepingRoom>>>{};
      repo.onRooms = (id) => (gates[id] = Completer()).future;
      Future<void> pick(String from, String to) async {
        await tester.tap(find.widgetWithText(OutlinedButton, from));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, to));
        await tester.pumpAndSettle();
      }

      await pick('Tất cả cơ sở', 'Cơ sở Mẫu 2');
      expect(find.bySemanticsLabel('Đang tải danh sách phòng'), findsOneWidget);
      await pick('Cơ sở Mẫu 2', 'Cơ sở Mẫu 3');
      gates[3]!.complete([room('701', facilityId: 3)]);
      await tester.pump();
      gates[2]!.complete([room('501', facilityId: 2)]);
      await tester.pumpAndSettle();
      expect(repo.roomCalls, [null, 2, 3]);
      expect(find.text('Phòng 701'), findsOneWidget);
      expect(find.text('Phòng 501'), findsNothing);
    });

    testWidgets('C11: giờ trả lỗi: hiện phòng kèm dải cảnh báo', (
      tester,
    ) async {
      final schedules = FakeScheduleRepository()
        ..onGet = (_) => throw const ApiException.network();
      await _open(tester, FakeHousekeepingRepository(), schedules: schedules);
      expect(find.text(_outsWarning), findsOneWidget);
      expect(find.text('Phòng 301'), findsOneWidget);
      schedules.onGet = (_) => schedule([]);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text(_outsWarning), findsNothing);
    });

    testWidgets('C12: lần đầu lỗi có Thử lại; tải lại lỗi giữ danh sách; '
        '403 thì xoá', (tester) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => throw const ApiException.network();
      await _open(tester, repo);
      expect(find.text(networkErrorMessage), findsOneWidget);
      expect(find.text('Không có phòng'), findsNothing);
      repo.onRooms = (_) => [room('301')];
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(find.text('Phòng 301'), findsOneWidget);
      repo.onRooms = (_) => throw const ApiException.network();
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(repo.roomCalls, hasLength(3));
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(
        find.text('Chưa cập nhật được, dữ liệu lúc 14:00'),
        findsOneWidget,
      );
      repo.onRooms = (_) => throw _error(403, 'FORBIDDEN');
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text('Phòng 301'), findsNothing);
      expect(find.text('Câu mẫu.'), findsOneWidget);
    });

    testWidgets('C14: chạy nền thì ngừng, mở lại tải ngay, 30 giây một lần', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      final schedules = _noOuts();
      await _open(tester, repo, schedules: schedules);
      sendToBackground(tester);
      await tester.pump(const Duration(minutes: 5));
      expect(repo.roomCalls, hasLength(1));
      bringToFront(tester);
      expect(repo.roomCalls, hasLength(2));
      await tester.pump();
      await tester.pump(const Duration(seconds: 29));
      expect(repo.roomCalls, hasLength(2));
      await tester.pump(const Duration(seconds: 1));
      expect(repo.roomCalls, hasLength(3));
      expect(schedules.queries, hasLength(3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      expect(repo.roomCalls, hasLength(3));
    });

    testWidgets('C14: tới giờ trả thì tự chuyển Bẩn khi mạng lỗi hoặc treo', (
      tester,
    ) async {
      for (final hang in [false, true]) {
        var now = afternoon;
        final repo = FakeHousekeepingRepository()
          ..onRooms = (_) => [room('301')];
        final schedules = FakeScheduleRepository()
          ..onGet = (_) => schedule([row('301', checkOutAt: at(14, 1))]);
        await _open(tester, repo, schedules: schedules, now: () => now);
        expect(_on('301', 'Sắp bẩn'), findsOneWidget);
        repo.onRooms = (_) => hang
            ? Completer<List<HousekeepingRoom>>().future
            : throw const ApiException.network();
        for (var i = 0; i < 2; i++) {
          now = now.add(const Duration(seconds: 30));
          await tester.pump(const Duration(seconds: 30));
          await tester.pump();
        }
        expect(_on('301', 'Bẩn'), findsOneWidget, reason: 'treo: $hang');
        expect(find.text('Đã tới giờ out 14:01, chờ dọn'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('Báo sạch, báo bẩn', () {
    testWidgets('C15: hộp nêu phòng và trạng thái đích; huỷ thì không gửi', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [room('301', dirty: true), room('302'), room('303')];
      final schedules = FakeScheduleRepository()
        ..onGet = (_) => schedule([row('303', checkOutAt: at(12))]);
      await _open(tester, repo, schedules: schedules);
      for (final (code, button, title, text) in [
        (
          '301',
          'Đã dọn xong',
          'Xác nhận đã dọn xong',
          'Phòng 301 sẽ chuyển từ Bẩn sang Sạch.',
        ),
        (
          '303',
          'Đã dọn xong',
          'Xác nhận đã dọn xong',
          'Phòng 303 đã tới giờ out. Ghi nhận đã dọn xong sau khi khách đi.',
        ),
        (
          '302',
          'Báo bẩn',
          'Xác nhận báo bẩn',
          'Phòng 302 sẽ chuyển từ Sạch sang Bẩn.',
        ),
      ]) {
        await tester.ensureVisible(_on(code, button));
        await _openDialog(tester, code, button);
        for (final expected in [title, text, button]) {
          expect(_inDialog(expected), findsOneWidget);
        }
        expect(_inDialog('Cơ sở Mẫu 1'), findsNothing);
        await _press(tester, 'Huỷ');
        expect(_dialog, findsNothing);
      }
      expect(repo.sent, isEmpty);
      expect(repo.roomCalls, hasLength(1), reason: 'huỷ thì không tải lại');
      expect(find.text('Đang cập nhật…'), findsNothing);
    });

    testWidgets('C15: nhiều cơ sở thì hộp nêu cơ sở; chạm ngoài không đóng, '
        'Back thì đóng', (tester) async {
      final repo = FakeHousekeepingRepository();
      final schedules = _noOuts()
        ..onFacilities = () => [facility(1), facility(2)];
      await _open(tester, repo, schedules: schedules);
      await _openDialog(tester, '301');
      expect(_inDialog('Cơ sở Mẫu 1'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(repo.sent, isEmpty);
    });

    testWidgets('C15: danh sách tải lại không đổi nội dung hộp', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      repo.onRooms = (_) => [room('302', dirty: true)];
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('Phòng 301'), findsNothing);
      await _press(tester, 'Đã dọn xong');
      expect(repo.sent.single.roomId, 301);
      expect(repo.sent.single.target, HousekeepingStatus.clean);
    });

    testWidgets('C16: đổi thẻ theo dữ liệu tải lại, không đổi trước', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      final gate = Completer<List<HousekeepingRoom>>();
      repo.onRooms = (_) => gate.future;
      await _press(tester, 'Đã dọn xong');
      expect(_dialog, findsNothing);
      expect(repo.sent.single.target, HousekeepingStatus.clean);
      expect(find.text('Phòng 301 đã chuyển sang Sạch'), findsOneWidget);
      expect(repo.roomCalls, hasLength(2));
      expect(_on('301', 'Bẩn'), findsOneWidget);
      expect(_on('301', 'Đã dọn xong'), findsNothing);
      await tester.tap(_on('301', 'Đang cập nhật…'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      gate.complete([room('301'), room('302')]);
      await tester.pumpAndSettle();
      expect(_on('301', 'Sạch'), findsOneWidget);
      expect(_on('301', 'Báo bẩn'), findsOneWidget);
    });

    testWidgets('C16, C21: câu báo theo phản hồi', (tester) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      for (final (code, button, changed, text) in [
        ('301', 'Đã dọn xong', true, 'Phòng 301 đã chuyển sang Sạch'),
        ('301', 'Đã dọn xong', false, 'Đã ghi nhận phòng 301 dọn xong'),
        ('302', 'Báo bẩn', true, 'Phòng 302 đã chuyển sang Bẩn'),
        (
          '302',
          'Báo bẩn',
          false,
          'Phòng 302 đã ở trạng thái Bẩn, không đổi gì',
        ),
      ]) {
        repo.onSet = (call) => HousekeepingResult(
          roomId: call.roomId,
          status: call.target,
          changed: changed,
        );
        ScaffoldMessenger.of(tester.element(find.byType(CustomScrollView)))
            .removeCurrentSnackBar();
        await tester.pump();
        await _openDialog(tester, code, button);
        await _press(tester, button);
        expect(find.text(text), findsOneWidget);
      }
      expect(repo.sent.map((c) => c.key).toSet(), hasLength(4));
    });

    testWidgets('C17: chạm hai lần chỉ một yêu cầu, đang gửi không đóng được', (
      tester,
    ) async {
      final gate = Completer<HousekeepingResult>();
      final repo = FakeHousekeepingRepository()..onSet = (_) => gate.future;
      await _open(tester, repo);
      // Hai lần chạm trong cùng một khung hình
      await tester.tap(_on('301', 'Đã dọn xong'));
      await tester.tap(_on('301', 'Đã dọn xong'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      await tester.tap(_inDialog('Đã dọn xong'));
      await tester.tap(_inDialog('Đã dọn xong'));
      await tester.pumpAndSettle();
      expect(repo.sent, hasLength(1));
      for (final button in tester.widgetList<ButtonStyleButton>(
        find.descendant(
          of: _dialog,
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      )) {
        expect(button.enabled, isFalse);
      }
      expect(_inDialog('Đang gửi…'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      gate.complete(
        const HousekeepingResult(
          roomId: 301,
          status: HousekeepingStatus.clean,
          changed: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(repo.sent, hasLength(1));
    });

    testWidgets('C18, C23: chưa rõ kết quả thì gửi lại cùng khoá', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      var button = 'Đã dọn xong';
      for (final (error, text) in [
        (const ApiException.network(), uncertainWriteText),
        (const ApiException.badResponse(), uncertainWriteText),
        (_error(500, 'INTERNAL'), uncertainWriteText),
        (_error(503, 'UNKNOWN'), uncertainWriteText),
        (_error(503, 'BUSY', 'Máy chủ đang bận mẫu.'), 'Máy chủ đang bận mẫu.'),
        (_error(409, 'IN_PROGRESS', 'Lệnh đang chạy.'), 'Lệnh đang chạy.'),
      ]) {
        repo.onSet = (_) => throw error;
        await _press(tester, button);
        button = 'Gửi lại';
        expect(_inDialog(text), findsOneWidget, reason: '$error');
        expect(_inDialog('Gửi lại'), findsOneWidget);
        expect(_inDialog('Đóng'), findsOneWidget);
      }
      expect(repo.roomCalls, hasLength(1), reason: 'hộp chưa đóng');
      repo.onSet = (call) => HousekeepingResult(
        roomId: call.roomId,
        status: call.target,
        changed: true,
      );
      await _press(tester, 'Gửi lại');
      expect(_dialog, findsNothing);
      expect(repo.sent, hasLength(7));
      expect(repo.sent.toSet(), hasLength(1), reason: 'cùng khoá, cùng đích');
      expect(repo.roomCalls, hasLength(2));
    });

    testWidgets('C19: đóng khi chưa rõ thì tải lại, hộp mới có khoá mới', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onSet = (_) => throw const ApiException.network();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      final gate = Completer<List<HousekeepingRoom>>();
      repo.onRooms = (_) => gate.future;
      await _press(tester, 'Đóng');
      expect(repo.roomCalls, hasLength(2));
      expect(_on('301', 'Đang cập nhật…'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      gate.complete([room('301', dirty: true)]);
      await tester.pumpAndSettle();
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      expect(repo.sent, hasLength(2));
      expect(repo.sent[0].key, isNot(repo.sent[1].key));
    });

    testWidgets('C24: bị từ chối thì chỉ còn Đóng, đóng thì tải lại', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      var loads = 1;
      for (final error in [
        _error(403, 'FORBIDDEN'),
        _error(404, 'NOT_FOUND'),
        _error(400, 'VALIDATION_FAILED'),
        _error(422, 'IDEMPOTENCY_KEY_REUSED'),
        _error(401, 'UNAUTHORIZED'),
        _error(409, 'CONFLICT'),
        _error(429, 'RATE_LIMITED'),
      ]) {
        repo.onSet = (_) => throw error;
        await _openDialog(tester, '301');
        await _press(tester, 'Đã dọn xong');
        expect(_inDialog('Câu mẫu.'), findsOneWidget, reason: '$error');
        expect(
          find.descendant(
            of: _dialog,
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
          findsOneWidget,
        );
        expect(repo.roomCalls, hasLength(loads));
        await _press(tester, 'Đóng');
        expect(repo.roomCalls, hasLength(++loads));
        expect(_on('301', 'Đã dọn xong'), findsOneWidget);
      }
    });

    testWidgets('SESSION_CHANGED: đóng hộp, không báo gì', (tester) async {
      final repo = FakeHousekeepingRepository()
        ..onSet = (_) => throw const ApiException.sessionChanged();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      expect(_dialog, findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('Phiên đăng nhập'), findsNothing);
      expect(repo.roomCalls, hasLength(1));
    });

    testWidgets('C25: tải lại lỗi thì phòng đó vẫn khoá, phòng khác bấm được', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      repo.onRooms = (_) => throw const ApiException.network();
      await _press(tester, 'Đã dọn xong');
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(_on('301', 'Đang cập nhật…'), findsOneWidget);
      await _openDialog(tester, '302', 'Báo bẩn');
      await _press(tester, 'Huỷ');
      repo.onRooms = (_) => [room('301')];
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(_on('301', 'Báo bẩn'), findsOneWidget);
    });

    testWidgets('C26: lần tự tải trước lệnh ghi về muộn thì bị bỏ', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      await _openDialog(tester, '301');
      final gates = <Completer<List<HousekeepingRoom>>>[];
      repo.onRooms = (_) {
        gates.add(Completer());
        return gates.last.future;
      };
      await tester.pump(const Duration(seconds: 30));
      expect(gates, hasLength(1));
      await _press(tester, 'Đã dọn xong');
      expect(gates, hasLength(2));
      gates[0].complete([room('301', dirty: true)]);
      await tester.pumpAndSettle();
      expect(_on('301', 'Đang cập nhật…'), findsOneWidget);
      gates[1].complete([room('301')]);
      await tester.pumpAndSettle();
      expect(_on('301', 'Báo bẩn'), findsOneWidget);
    });
  });

  group('Qua HTTP', () {
    late String status;
    late Map<String, Object?> replies;
    late int writes;

    /// Máy chủ giả theo luật khoá: cùng khoá thì trả kết quả cũ.
    http.Response put(http.Request request) {
      final target = bodyOf(request)['status']! as String;
      final reply = replies.putIfAbsent(
        request.headers['Idempotency-Key']!,
        () {
          final changed = status != target;
          status = target;
          writes++;
          return {'roomId': 301, 'status': target, 'changed': changed};
        },
      );
      return jsonResponse(reply);
    }

    Future<FakeServer> open(WidgetTester tester) async {
      status = 'DIRTY';
      replies = {};
      writes = 0;
      final server = await _signIn(tester, _all);
      server.routes[_roomsPath] = (_) => jsonResponse({
        'items': [
          {
            'roomId': 301,
            'roomCode': '301',
            'facilityId': 1,
            'housekeepingStatus': status,
            'salesSuspended': false,
            'occupied': false,
          },
        ],
      });
      server.routes[_putPath] = put;
      // Như ShellRoute: hết phiên thì gỡ cả Navigator của màn
      await tester.pumpWidget(
        testApp(
          ListenableBuilder(
            listenable: server.session,
            builder: (_, _) => server.session.user == null
                ? const Scaffold()
                : Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => HousekeepingPage(
                        session: server.session,
                        repository: HttpHousekeepingRepository(server.api),
                        schedules: _noOuts(),
                        memory: RoomBoardFilterMemory(),
                        now: () => afternoon,
                      ),
                    ),
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('C16: PUT đúng thân và khoá đúng mẫu', (tester) async {
      final server = await open(tester);
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      final request = server.to(_putPath).single;
      expect(request.method, 'PUT');
      expect(request.body, '{"status":"CLEAN"}');
      expect(
        request.headers['Idempotency-Key'],
        matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')),
      );
      expect(server.to(_roomsPath), hasLength(2));
      expect(_on('301', 'Sạch'), findsOneWidget);
    });

    testWidgets('C18, C22: mất câu trả lời rồi gửi lại: ghi một lần, thẻ theo '
        'dữ liệu tải lại', (tester) async {
      final server = await open(tester);
      server.routes[_putPath] = (request) {
        put(request);
        throw http.ClientException('mất mạng');
      };
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      expect(_inDialog(uncertainWriteText), findsOneWidget);
      // Người khác vừa báo bẩn lại
      status = 'DIRTY';
      server.routes[_putPath] = put;
      await _press(tester, 'Gửi lại');
      final [first, second] = server.to(_putPath);
      expect(
        second.headers['Idempotency-Key'],
        first.headers['Idempotency-Key'],
      );
      expect(second.body, first.body);
      expect(writes, 1);
      expect(find.text('Phòng 301 đã chuyển sang Sạch'), findsOneWidget);
      expect(_on('301', 'Bẩn'), findsOneWidget);
      expect(_on('301', 'Đã dọn xong'), findsOneWidget);
    });

    testWidgets('C20: 401 thì làm mới rồi gửi lại một lần, cùng khoá', (
      tester,
    ) async {
      final server = await open(tester);
      server.routes[_putPath] = (request) => bearerOf(request) == 'access-1'
          ? errorResponse(401, 'UNAUTHORIZED')
          : put(request);
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      final requests = server.to(_putPath);
      expect(requests.map(bearerOf), ['access-1', 'access-2']);
      expect(
        requests.map((r) => r.headers['Idempotency-Key']).toSet(),
        hasLength(1),
      );
      expect(writes, 1);
      expect(_dialog, findsNothing);
    });

    testWidgets('C32: phiên hết hạn lúc đang gửi: hộp mất, không gửi lại', (
      tester,
    ) async {
      final server = await open(tester);
      server.routes[_putPath] = (_) => errorResponse(401, 'UNAUTHORIZED');
      server.routes[FakeServer.refresh] = (_) =>
          errorResponse(401, 'UNAUTHORIZED');
      await _openDialog(tester, '301');
      await _press(tester, 'Đã dọn xong');
      expect(server.session.status, SessionStatus.signedOut);
      expect(tester.takeException(), isNull);
      expect(_dialog, findsNothing);
      expect(find.textContaining('301'), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      expect(server.to(_putPath), hasLength(1));
      expect(server.to(_roomsPath), hasLength(1));
    });
  });

  group('Quyền', () {
    testWidgets('C27: nút theo quyền', (tester) async {
      for (final (permissions, clean, dirty) in [
        ([viewShort, markClean], findsOneWidget, findsNothing),
        ([viewShort, markDirty], findsNothing, findsNothing),
        ([viewShort], findsNothing, findsNothing),
      ]) {
        await _open(
          tester,
          FakeHousekeepingRepository(),
          permissions: permissions,
        );
        expect(find.byType(RoomCard), findsNWidgets(2));
        expect(find.text('Đã dọn xong'), clean);
        expect(find.text('Báo bẩn'), dirty);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('C28: thiếu view_short: hiện câu, không gọi API', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      final schedules = _noOuts();
      await _open(
        tester,
        repo,
        schedules: schedules,
        permissions: [markClean, markDirty],
      );
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pump(const Duration(minutes: 2));
      expect(find.text(_noAccess), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(repo.roomCalls, isEmpty);
      expect(schedules.queries, isEmpty);
      expect(schedules.facilityCalls, 0);
    });

    testWidgets('C33: mở lại màn thì giữ chip; đăng xuất thì hết dữ liệu', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      final memory = RoomBoardFilterMemory();
      await _open(tester, repo, memory: memory);
      await tester.tap(find.text('Bẩn (1)'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      final server = await _open(tester, repo, memory: memory);
      expect(find.byType(RoomCard), findsOneWidget);
      await tester.tap(find.byTooltip('Tài khoản'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đăng xuất'));
      await tester.pumpAndSettle();
      expect(server.session.status, SessionStatus.signedOut);
      expect(find.textContaining('Phòng 30'), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      expect(repo.roomCalls, hasLength(2));
    });
  });

  testWidgets('C35: thẻ đọc liền, nút đọc kèm số phòng, không lặp', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final repo = FakeHousekeepingRepository()
      ..onRooms = (_) => [
        room('301', dirty: true, food: 'Hoa quả', foodAt: at(9)),
        room('302'),
      ];
    final schedules = _noOuts()
      ..onFacilities = () => [facility(1), facility(2)];
    await _open(tester, repo, schedules: schedules);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Phòng 301')),
      isSemantics(
        label:
            'Phòng 301\nBẩn\nChờ dọn\nKhách có đồ ăn\nHoa quả\n'
            'Báo lúc 09:00 23/12/2026',
        isButton: false,
      ),
    );
    for (final (code, button) in [('301', 'Đã dọn xong'), ('302', 'Báo bẩn')]) {
      expect(
        tester.getSemantics(_on(code, button)),
        isSemantics(
          label: '$button, phòng $code',
          isButton: true,
          isEnabled: true,
        ),
      );
    }
    expect(
      tester.getSemantics(find.text('Tất cả (2)')),
      isSemantics(label: 'Tất cả (2)', isButton: true, isSelected: true),
    );
    Future<void> checkGuidelines() async {
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }

    await checkGuidelines();
    await _openDialog(tester, '301');
    expect(
      tester.getSemantics(_inDialog('Đã dọn xong')),
      isSemantics(label: 'Đã dọn xong', isButton: true),
    );
    await checkGuidelines();
    repo.onSet = (_) => throw const ApiException.network();
    await _press(tester, 'Đã dọn xong');
    expect(
      tester.getSemantics(_inDialog(uncertainWriteText)),
      isSemantics(label: uncertainWriteText, isLiveRegion: true),
    );
    repo.onRooms = (_) => Completer<List<HousekeepingRoom>>().future;
    await _press(tester, 'Đóng');
    expect(
      tester.getSemantics(_on('301', 'Đang cập nhật…')),
      isSemantics(
        label: 'Đang cập nhật…, phòng 301',
        isButton: true,
        isEnabled: false,
      ),
    );
    semantics.dispose();
  });

  group('Đang dọn', () {
    final cleaning = task(
      '301',
      status: CleaningTaskStatus.inProgress,
      assigneeName: 'Lan',
    );

    testWidgets('D1, D9: thẻ Đang dọn, chỉ có Đã dọn xong; chip riêng', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = ((_) => [
          room('301', dirty: true),
          room('302', dirty: true),
        ])
        ..onTasks = () => [
          cleaning,
          task('302', status: CleaningTaskStatus.inProgress),
        ];
      await _open(tester, repo);
      expect(_on('301', 'Đang dọn'), findsOneWidget);
      expect(_on('301', 'Lan đang dọn'), findsOneWidget);
      expect(_on('302', 'Đang dọn phòng'), findsOneWidget);
      expect(find.text('Đã dọn xong'), findsNWidgets(2));
      expect(find.text('Bắt đầu dọn'), findsNothing);
      expect(find.text('Báo bẩn'), findsNothing);
      expect(find.text('2 phòng, 0 bẩn'), findsOneWidget);
      repo.onTasks = () => [];
      await tester.tap(find.text('Đang dọn (2)'));
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text('Đang dọn (0)'), findsOneWidget);
      expect(find.text('Không có phòng đang dọn'), findsOneWidget);
    });

    testWidgets('D2: có Bắt đầu dọn chỉ khi có việc bắt đầu được', (
      tester,
    ) async {
      for (final (tasks, start) in [
        ([task('301')], findsOneWidget),
        (<CleaningTask>[], findsNothing),
        ([task('301', status: CleaningTaskStatus.done)], findsNothing),
        (
          [task('301', orderStatus: 'IN_STAY', checkOutAt: at(23))],
          findsNothing,
        ),
        // Qua giờ trả mà lễ tân chưa bấm trả phòng
        ([task('301', orderStatus: 'IN_STAY')], findsOneWidget),
      ]) {
        final repo = FakeHousekeepingRepository()..onTasks = () => tasks;
        await _open(tester, repo);
        expect(_on('301', 'Bắt đầu dọn'), start);
        expect(_on('301', 'Đã dọn xong'), findsOneWidget);
        expect(_on('302', 'Bắt đầu dọn'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('D3, D8: gửi một việc chốt lúc mở hộp, tải lại mới đổi thẻ', (
      tester,
    ) async {
      final latest = task('301', version: 4, note: 'ghi chú mẫu');
      final repo = FakeHousekeepingRepository()
        ..onTasks = () => [
          task('301', scheduledAt: at(8)),
          latest,
          task('301', type: CleaningTaskType.other, taskId: 5, orderCode: null),
        ];
      await _open(tester, repo);
      await _openDialog(tester, '301', 'Bắt đầu dọn');
      expect(_inDialog('Xác nhận bắt đầu dọn'), findsOneWidget);
      expect(
        _inDialog(
          'Phòng 301 sẽ chuyển sang Đang dọn để cả nhóm biết đã có người làm.',
        ),
        findsOneWidget,
      );
      // Tải lại phía sau không đổi việc đã chốt
      final gate = Completer<List<CleaningTask>>();
      repo.onTasks = () => [task('301', version: 9)];
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      repo.onTasks = () => gate.future;
      await _press(tester, 'Bắt đầu dọn');
      expect(repo.started.single.task, same(latest));
      expect(repo.sent, isEmpty);
      expect(find.text('Đã bắt đầu dọn phòng 301'), findsOneWidget);
      expect(_on('301', 'Bẩn'), findsOneWidget);
      gate.complete([cleaning]);
      await tester.pumpAndSettle();
      expect(_on('301', 'Đang dọn'), findsOneWidget);
    });

    testWidgets('D5: mất câu trả lời thì gửi lại cùng khoá, cùng việc', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onTasks = (() => [task('301')])
        ..onStart = (_) => throw const ApiException.network();
      await _open(tester, repo);
      await _openDialog(tester, '301', 'Bắt đầu dọn');
      await _press(tester, 'Bắt đầu dọn');
      expect(_inDialog(uncertainWriteText), findsOneWidget);
      repo.onStart = (_) {};
      await _press(tester, 'Gửi lại');
      expect(_dialog, findsNothing);
      expect(repo.started, hasLength(2));
      expect(repo.started.toSet(), hasLength(1));
    });

    testWidgets('D6: việc của người khác hoặc đã đổi: chỉ còn Đóng, tải lại', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()..onTasks = () => [task('301')];
      await _open(tester, repo);
      var loads = 1;
      const gone =
          'Việc dọn phòng 301 không còn nữa. '
          'Đóng để xem danh sách mới.';
      for (final (error, text) in [
        (_error(403, 'CLEANING_TASK_NOT_YOURS'), 'Câu mẫu.'),
        (_error(409, 'STALE_VERSION'), 'Câu mẫu.'),
        // Câu của máy chủ cho hai lỗi này có mã đơn
        (_error(409, 'CLEANING_TASK_ORDER_CANCELLED'), gone),
        (_error(404, 'NOT_FOUND'), gone),
      ]) {
        repo.onStart = (_) => throw error;
        await _openDialog(tester, '301', 'Bắt đầu dọn');
        await _press(tester, 'Bắt đầu dọn');
        expect(_inDialog(text), findsOneWidget);
        expect(_inDialog('Gửi lại'), findsNothing);
        expect(repo.taskCalls, hasLength(loads));
        await _press(tester, 'Đóng');
        expect(repo.taskCalls, hasLength(++loads));
      }
    });

    testWidgets('D7: báo sạch phòng Đang dọn bằng một lệnh CLEAN; lượt sau '
        'trả phòng thì Bẩn', (tester) async {
      final repo = FakeHousekeepingRepository()..onTasks = () => [cleaning];
      await _open(tester, repo);
      await _openDialog(tester, '301');
      expect(
        _inDialog('Phòng 301 sẽ chuyển từ Bẩn sang Sạch.'),
        findsOneWidget,
      );
      repo.onRooms = (_) => [room('301')];
      await _press(tester, 'Đã dọn xong');
      expect(repo.sent.single.target, HousekeepingStatus.clean);
      expect(repo.started, isEmpty);
      expect(_on('301', 'Sạch'), findsOneWidget);
      repo
        ..onRooms = ((_) => [room('301', dirty: true)])
        ..onTasks = () => [cleaning, task('301', scheduledAt: at(13))];
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(_on('301', 'Bẩn'), findsOneWidget);
      expect(_on('301', 'Bắt đầu dọn'), findsOneWidget);
    });

    testWidgets('D10: việc dọn lỗi: có dải cảnh báo, vẫn báo sạch được', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onTasks = () => throw const ApiException.network();
      await _open(tester, repo);
      expect(find.text(_tasksWarning), findsOneWidget);
      expect(find.byType(RoomCard), findsNWidgets(2));
      expect(find.text('Bắt đầu dọn'), findsNothing);
      await _openDialog(tester, '301');
      repo.onTasks = () => [task('301')];
      await _press(tester, 'Đã dọn xong');
      expect(repo.sent, hasLength(1));
      expect(find.text(_tasksWarning), findsNothing);
      expect(_on('301', 'Bắt đầu dọn'), findsOneWidget);
    });

    testWidgets('D21: chạm hai lần chỉ một yêu cầu, Back không đóng; ghi xong '
        'khoá mọi nút của phòng', (tester) async {
      final gate = Completer<void>();
      final repo = FakeHousekeepingRepository()
        ..onRooms = ((_) => [
          room('301', dirty: true, food: 'Hoa quả'),
          room('302'),
        ])
        ..onTasks = (() => [task('301')])
        ..onStart = (_) => gate.future;
      await _open(tester, repo);
      await _openDialog(tester, '301', 'Bắt đầu dọn');
      await tester.tap(_inDialog('Bắt đầu dọn'));
      await tester.tap(_inDialog('Bắt đầu dọn'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_inDialog('Đang gửi…'), findsOneWidget);
      expect(repo.started, hasLength(1));
      repo.onTasks = () => Completer<List<CleaningTask>>().future;
      gate.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      List<bool> enabledOn(String code) => [
        for (final button in tester.widgetList<ButtonStyleButton>(
          find.descendant(
            of: _card(code),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        ))
          button.enabled,
      ];
      expect(enabledOn('301'), [false, false, false, false]);
      expect(enabledOn('302'), [true, true]);
      expect(find.text('Đang cập nhật…'), findsOneWidget);
    });
  });

  group('Đồ ăn', () {
    final input = find.descendant(
      of: _dialog,
      matching: find.byType(TextField),
    );
    Finder button(String label) => find.ancestor(
      of: find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == label),
      matching: find.byType(IconButton),
    );
    Future<void> tapButton(WidgetTester tester, String label) async {
      await tester.ensureVisible(button(label));
      await tester.pumpAndSettle();
      await tester.tap(button(label));
      await tester.pumpAndSettle();
    }

    testWidgets('D13: ghi tay, chọn món, cả hai: ghép đúng rồi gửi', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      for (final (typed, picks, note) in [
        ('  hộp cơm \n trên  bàn ', <String>[], 'hộp cơm trên bàn'),
        (
          '',
          ['Thêm Nước suối', 'Thêm Mì tôm', 'Thêm Mì tôm'],
          'Mì tôm × 2, Nước suối × 1',
        ),
        (
          'trên bàn',
          ['Thêm Mì tôm', 'Thêm Mì tôm', 'Bớt Mì tôm'],
          'Mì tôm × 1; trên bàn',
        ),
      ]) {
        await _openDialog(tester, '301', 'Báo có đồ ăn');
        expect(_inDialog('Khách có đồ ăn, phòng 301'), findsOneWidget);
        expect(_inDialog('Không tính tiền vào đơn.'), findsOneWidget);
        expect(_inDialog('Ghi chú sẽ lưu'), findsNothing);
        await tester.enterText(input, typed);
        await tester.pumpAndSettle();
        for (final pick in picks) {
          await tapButton(tester, pick);
        }
        expect(_inDialog('Ghi chú sẽ lưu'), findsOneWidget);
        expect(_inDialog(note), findsOneWidget);
        await _press(tester, 'Lưu');
        expect(repo.foodSent.last.note, note);
        expect(repo.foodSent.last.roomId, 301);
        expect(find.text('Đã ghi đồ ăn của khách ở phòng 301'), findsOneWidget);
      }
      expect(repo.foodSent.map((c) => c.key).toSet(), hasLength(3));
      repo.onRooms = (_) => [room('301', food: 'hộp cơm trên bàn')];
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(_on('301', 'hộp cơm trên bàn'), findsOneWidget);
    });

    testWidgets('D13: số lượng từ 0 tới 99', (tester) async {
      await _open(tester, FakeHousekeepingRepository());
      await _openDialog(tester, '301', 'Báo có đồ ăn');
      bool enabled(String label) =>
          tester.widget<IconButton>(button(label)).onPressed != null;
      expect(enabled('Bớt Mì tôm'), isFalse);
      await tester.ensureVisible(button('Thêm Mì tôm'));
      for (var i = 0; i < 99; i++) {
        await tester.tap(button('Thêm Mì tôm'));
        await tester.pump();
      }
      expect(_inDialog('Mì tôm × 99'), findsOneWidget);
      expect(enabled('Thêm Mì tôm'), isFalse);
      expect(enabled('Bớt Mì tôm'), isTrue);
    });

    testWidgets('D14: trống hoặc quá 300 ký tự: báo tại chỗ, không gửi', (
      tester,
    ) async {
      const empty = 'Chọn món hoặc nhập đồ ăn khách báo';
      final repo = FakeHousekeepingRepository();
      await _open(tester, repo);
      await _openDialog(tester, '301', 'Báo có đồ ăn');
      expect(_inDialog(empty), findsNothing);
      await tester.enterText(input, ' \n ');
      await _press(tester, 'Lưu');
      expect(_inDialog(empty), findsOneWidget);
      await tester.enterText(input, 'a' * 290);
      await tester.pumpAndSettle();
      expect(_inDialog(empty), findsNothing);
      await tapButton(tester, 'Thêm Nước suối');
      // 290 + "Nước suối × 1; " là 305
      const tooLong = 'Ghi chú dài 305 ký tự, tối đa 300.';
      expect(_inDialog(tooLong), findsOneWidget);
      await _press(tester, 'Lưu');
      expect(_inDialog(tooLong), findsOneWidget);
      expect(repo.foodSent, isEmpty);
      await tester.enterText(input, 'a' * 285);
      await _press(tester, 'Lưu');
      expect(repo.foodSent.single.note, hasLength(300));
    });

    testWidgets('D15: danh mục lỗi vẫn ghi tay được, thử lại được', (
      tester,
    ) async {
      const failed = 'Chưa tải được danh mục món. Bạn vẫn ghi tay được.';
      final repo = FakeHousekeepingRepository();
      final gate = Completer<List<FoodItem>>();
      repo.onFoodItems = () => gate.future;
      await _open(tester, repo);
      await _openDialog(tester, '301', 'Báo có đồ ăn');
      expect(_inDialog('Đang tải danh mục món…'), findsOneWidget);
      await tester.enterText(input, 'trên bàn');
      gate.completeError(const ApiException.network());
      await tester.pumpAndSettle();
      expect(_inDialog(failed), findsOneWidget);
      repo.onFoodItems = () => [foodItem(1, 'Mì tôm')];
      await _press(tester, 'Thử lại');
      expect(_inDialog(failed), findsNothing);
      expect(_inDialog('Mì tôm'), findsOneWidget);
      expect(repo.foodItemCalls, 2);
      await _press(tester, 'Lưu');
      expect(repo.foodSent.single.note, 'trên bàn');
    });

    testWidgets('D16: sửa thì có sẵn ghi chú cũ; gửi y cũ thì không đổi gì', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = ((_) => [room('301', food: 'Hoa quả')])
        ..onFood = (call) => FoodResult(
          roomId: call.roomId,
          foodNote: call.note,
          changed: false,
        );
      await _open(tester, repo);
      expect(find.text('Báo có đồ ăn'), findsNothing);
      await _openDialog(tester, '301', 'Sửa đồ ăn');
      expect(_inDialog('Sửa đồ ăn phòng 301'), findsOneWidget);
      expect(tester.widget<TextField>(input).controller!.text, 'Hoa quả');
      await _press(tester, 'Lưu');
      expect(repo.foodSent.single.note, 'Hoa quả');
      expect(
        find.text('Phòng 301 đã có đúng ghi chú này, không đổi gì'),
        findsOneWidget,
      );
    });

    testWidgets('D17: đã xử lý: nêu nguyên văn ghi chú, báo theo phản hồi', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [room('301', food: 'Hoa quả trong tủ')];
      await _open(tester, repo);
      for (final (changed, text) in [
        (true, 'Đã xử lý đồ ăn ở phòng 301'),
        (false, 'Phòng 301 không còn ghi chú đồ ăn'),
      ]) {
        repo.onFood = (call) =>
            FoodResult(roomId: call.roomId, changed: changed);
        await _openDialog(tester, '301', 'Đã xử lý đồ ăn');
        for (final expected in [
          'Xác nhận đã xử lý đồ ăn',
          'Hoa quả trong tủ',
          'Ghi chú sẽ được xoá khỏi thẻ phòng.',
        ]) {
          expect(_inDialog(expected), findsOneWidget);
        }
        await _press(tester, 'Đã xử lý');
        expect(repo.foodSent.last.note, isNull);
        expect(find.text(text), findsOneWidget);
      }
    });

    testWidgets('D18: đã gửi thì khoá ô nhập và món, gửi lại cùng khoá, nội '
        'dung', (tester) async {
      final repo = FakeHousekeepingRepository()
        ..onFood = (_) => throw const ApiException.network();
      await _open(tester, repo);
      await _openDialog(tester, '301', 'Báo có đồ ăn');
      await tester.enterText(input, 'trên bàn');
      await tapButton(tester, 'Thêm Mì tôm');
      await _press(tester, 'Lưu');
      expect(_inDialog(uncertainWriteText), findsOneWidget);
      expect(tester.widget<TextField>(input).enabled, isFalse);
      for (final label in ['Bớt Mì tôm', 'Thêm Mì tôm', 'Thêm Nước suối']) {
        expect(tester.widget<IconButton>(button(label)).onPressed, isNull);
      }
      await _press(tester, 'Gửi lại');
      expect(repo.foodSent, hasLength(2));
      expect(repo.foodSent.toSet(), hasLength(1));
      expect(repo.foodSent.first.note, 'Mì tôm × 1; trên bàn');
    });

    testWidgets('D21: nút đồ ăn báo đang cập nhật khi thẻ không có nút chính', (
      tester,
    ) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [room('302', food: 'Hoa quả')];
      await _open(tester, repo, permissions: [viewShort, markClean]);
      await _openDialog(tester, '302', 'Đã xử lý đồ ăn');
      repo.onRooms = (_) => Completer<List<HousekeepingRoom>>().future;
      await _press(tester, 'Đã xử lý');
      expect(_on('302', 'Đang cập nhật…'), findsOneWidget);
      expect(_on('302', 'Sửa đồ ăn'), findsNothing);
      expect(_on('302', 'Đã xử lý đồ ăn'), findsOneWidget);
    });
  });

  testWidgets(
    'D19: thiếu mark_clean: không có nút, vẫn thấy Đang dọn, ghi chú',
    (tester) async {
      final repo = FakeHousekeepingRepository()
        ..onRooms = ((_) => [
          room('301', dirty: true, food: 'Hoa quả'),
          room('302', dirty: true),
        ])
        ..onTasks = () => [
          task('301', status: CleaningTaskStatus.inProgress),
          task('302'),
        ];
      await _open(tester, repo, permissions: [viewShort, markDirty]);
      expect(_on('301', 'Đang dọn'), findsOneWidget);
      expect(_on('301', 'Hoa quả'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(RoomCard),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'D23: không hiện tên khách, mã đơn, ghi chú việc, người báo, giá',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final server = await _signIn(tester, _all);
      server.routes[_roomsPath] = (_) => jsonResponse({
        'items': [
          {
            'roomId': 301,
            'roomCode': '301',
            'facilityId': 1,
            'housekeepingStatus': 'DIRTY',
            'salesSuspended': false,
            'occupied': false,
            'guestName': 'BIMAT khách',
            'foodNote': 'Hoa quả',
            'foodReportedAt': '2026-12-23T02:00:00Z',
            'foodReportedBy': 'BIMAT người báo',
          },
        ],
      });
      server.routes['/api/cleaning-tasks'] = (_) => jsonResponse({
        'items': [
          {
            'taskId': null,
            'orderCode': 77881234,
            'roomId': 301,
            'type': 'CHECKOUT',
            'taskDate': '2026-12-23',
            'scheduledAt': '2026-12-23T05:00:00Z',
            'status': 'PENDING',
            'version': 0,
            'note': 'BIMAT ghi chú',
            'guestName': 'BIMAT khách',
            'orderStatus': 'COMPLETED',
          },
        ],
      });
      server.routes['/api/service-items'] = (_) => jsonResponse({
        'items': [
          {
            'id': 1,
            'name': 'Mì tôm',
            'category': 'FOOD',
            'active': true,
            'unitPrice': 77881234,
          },
        ],
      });
      await tester.pumpWidget(
        testApp(
          HousekeepingPage(
            session: server.session,
            repository: HttpHousekeepingRepository(server.api),
            schedules: _noOuts(),
            memory: RoomBoardFilterMemory(),
            now: () => afternoon,
          ),
        ),
      );
      await tester.pumpAndSettle();
      void expectHidden() {
        final secret = RegExp('BIMAT|77881234');
        expect(find.textContaining(secret, skipOffstage: false), findsNothing);
        expect(find.bySemanticsLabel(secret), findsNothing);
      }

      expectHidden();
      for (final name in ['Bắt đầu dọn', 'Sửa đồ ăn', 'Đã xử lý đồ ăn']) {
        await _openDialog(tester, '301', name);
        expectHidden();
        await _press(tester, 'Huỷ');
      }
      semantics.dispose();
    },
  );

  testWidgets('D24: nút đọc kèm số phòng, nút món đọc kèm tên món', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final repo = FakeHousekeepingRepository()
      ..onRooms = ((_) => [room('301', dirty: true, food: 'Hoa quả')])
      ..onTasks = () => [task('301')];
    await _open(tester, repo);
    Future<void> checkGuidelines() async {
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }

    for (final name in [
      'Bắt đầu dọn',
      'Đã dọn xong',
      'Sửa đồ ăn',
      'Đã xử lý đồ ăn',
    ]) {
      expect(
        tester.getSemantics(_on('301', name)),
        isSemantics(label: '$name, phòng 301', isButton: true, isEnabled: true),
      );
    }
    await checkGuidelines();
    await _openDialog(tester, '301', 'Sửa đồ ăn');
    for (final label in ['Bớt Mì tôm', 'Thêm Mì tôm']) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        isSemantics(label: label, isButton: true),
      );
    }
    await checkGuidelines();
    semantics.dispose();
  });

  group('C34: chữ 200% trên 360 dp,', () {
    void expectFits(WidgetTester tester) {
      expectNoClippedText(tester);
      final buttons = find.bySubtype<ButtonStyleButton>();
      for (final element in buttons.evaluate()) {
        final size = element.size!;
        expect(size.height, greaterThanOrEqualTo(48));
        expect(size.width, greaterThanOrEqualTo(48));
      }
    }

    Future<void> scrollThrough(WidgetTester tester) async {
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      while (true) {
        expectFits(tester);
        if (position.pixels >= position.maxScrollExtent) break;
        position.jumpTo(
          (position.pixels + 300).clamp(0, position.maxScrollExtent),
        );
        await tester.pump();
      }
    }

    FakeScheduleRepository longNames() =>
        FakeScheduleRepository()
          ..onFacilities = () => [
            for (final id in [1, 2])
              facility(id, name: 'Cơ sở Mẫu Có Tên Rất Dài Trên Đường Số $id'),
          ];

    testWidgets('danh sách, chip, hai dải cảnh báo', (tester) async {
      await tester.runAsync(loadRealFonts);
      useSmallScreenLargeText(tester);
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [
          for (var i = 0; i < 16; i++)
            room(
              'VIP-10$i-A',
              id: i,
              facilityId: 1 + i % 2,
              dirty: i % 4 == 0,
              occupied: i % 4 == 1,
              food: i.isEven ? 'ghi chú dài để thử xuống dòng ' * 4 : null,
              foodAt: at(9),
            ),
        ];
      final schedules = longNames()
        ..onGet = (_) => schedule([
          for (final i in [2, 6, 10])
            row(
              'VIP-10$i-A',
              facilityId: 1,
              checkOutAt: i == 2 ? at(12) : at(14, 20),
            ),
        ]);
      await _open(tester, repo, schedules: schedules);
      await tester.pumpAndSettle();
      await scrollThrough(tester);
      expect(find.text('Phòng VIP-1015-A'), findsOneWidget);

      schedules.onGet = (_) => throw const ApiException.network();
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      repo.onRooms = (_) => throw const ApiException.network();
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text(_outsWarning), findsOneWidget);
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expectFits(tester);
    });

    testWidgets('hộp xác nhận, câu lỗi, thanh báo', (tester) async {
      await tester.runAsync(loadRealFonts);
      useSmallScreenLargeText(tester);
      final repo = FakeHousekeepingRepository()
        ..onRooms = (_) => [room('VIP-1001-A', id: 301)];
      final schedules = longNames()
        ..onGet = (_) => schedule([row('VIP-1001-A', checkOutAt: at(12))]);
      await _open(tester, repo, schedules: schedules);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_on('VIP-1001-A', 'Đã dọn xong'));
      await tester.pumpAndSettle();
      await _openDialog(tester, 'VIP-1001-A');
      expectFits(tester);
      final gate = Completer<HousekeepingResult>();
      repo.onSet = (_) => gate.future;
      await _press(tester, 'Đã dọn xong');
      expect(_inDialog('Đang gửi…'), findsOneWidget);
      expectFits(tester);
      gate.completeError(const ApiException.network());
      await tester.pumpAndSettle();
      expect(_inDialog(uncertainWriteText), findsOneWidget);
      expectFits(tester);
      repo.onSet = (call) => HousekeepingResult(
        roomId: call.roomId,
        status: call.target,
        changed: false,
      );
      repo.onRooms = (_) => Completer<List<HousekeepingRoom>>().future;
      await _press(tester, 'Gửi lại');
      expect(find.byType(SnackBar), findsOneWidget);
      expect(_on('VIP-1001-A', 'Đang cập nhật…'), findsOneWidget);
      expectFits(tester);
    });

    testWidgets('D24: thẻ đủ nút, ba dải cảnh báo, ba hộp mới', (tester) async {
      await tester.runAsync(loadRealFonts);
      useSmallScreenLargeText(tester);
      const code = 'VIP-1001-A';
      final repo = FakeHousekeepingRepository()
        ..onRooms = ((_) => [
          room(
            code,
            id: 301,
            dirty: true,
            food: 'ghi chú dài để thử xuống dòng ' * 4,
            foodAt: at(9),
          ),
          room('VIP-1002-A', id: 302, dirty: true),
        ])
        ..onTasks = (() => [
          task('301'),
          task(
            '302',
            status: CleaningTaskStatus.inProgress,
            assigneeName: 'Nhân Viên Mẫu Có Tên Rất Dài',
          ),
        ])
        ..onStart = ((_) => throw const ApiException.network())
        ..onFood = ((_) => throw const ApiException.network())
        ..onFoodItems = () => [
          foodItem(1, 'Mì tôm trứng xúc xích phô mai cỡ lớn'),
          foodItem(2, 'Coca-Cola'),
        ];
      final schedules = longNames()..onGet = (_) => schedule([]);
      await _open(tester, repo, schedules: schedules);
      await tester.pumpAndSettle();
      await scrollThrough(tester);

      for (final (name, submit) in [
        ('Bắt đầu dọn', 'Bắt đầu dọn'),
        ('Sửa đồ ăn', 'Lưu'),
        ('Đã xử lý đồ ăn', 'Đã xử lý'),
      ]) {
        await _openDialog(tester, code, name);
        expectFits(tester);
        for (final icon in tester.widgetList<Icon>(
          find.descendant(of: _dialog, matching: find.byType(Icon)),
        )) {
          final size = tester.getSize(
            find.ancestor(
              of: find.byWidget(icon),
              matching: find.byType(IconButton),
            ),
          );
          expect(size.shortestSide, greaterThanOrEqualTo(48));
        }
        await _press(tester, submit);
        expect(_inDialog(uncertainWriteText), findsOneWidget);
        expectFits(tester);
        await _press(tester, 'Đóng');
      }

      // Bàn phím mở thì hộp vẫn không tràn
      await _openDialog(tester, code, 'Sửa đồ ăn');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expectFits(tester);
      tester.view.resetViewInsets();
      await _press(tester, 'Huỷ');

      schedules.onGet = (_) => throw const ApiException.network();
      repo.onTasks = () => throw const ApiException.network();
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      repo.onRooms = (_) => throw const ApiException.network();
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text(_outsWarning), findsOneWidget);
      expect(find.text(_tasksWarning), findsOneWidget);
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expectFits(tester);
    });

    testWidgets('khung chờ, rỗng, lỗi, thiếu quyền', (tester) async {
      await tester.runAsync(loadRealFonts);
      useSmallScreenLargeText(tester);
      final gate = Completer<List<HousekeepingRoom>>();
      final repo = FakeHousekeepingRepository()..onRooms = (_) => gate.future;
      await _open(tester, repo);
      await scrollThrough(tester);
      gate.complete([]);
      await tester.pumpAndSettle();
      await scrollThrough(tester);
      repo.onRooms = (_) => throw _error(403, 'FORBIDDEN');
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text('Thử lại'), findsOneWidget);
      await scrollThrough(tester);
      await tester.pumpWidget(const SizedBox());
      await _open(tester, repo, permissions: [markClean]);
      expect(find.text(_noAccess), findsOneWidget);
      await scrollThrough(tester);
    });
  });
}
