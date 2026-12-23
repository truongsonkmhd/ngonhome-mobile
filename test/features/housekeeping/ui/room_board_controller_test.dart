import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/cleaning_task.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/room_state.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_board_controller.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_board_filter.dart';

import '../../checkout_schedule/ui/schedule_test_support.dart';
import 'housekeeping_test_support.dart';

const _forbidden = ApiException(
  status: 403,
  code: 'FORBIDDEN',
  message: 'Bạn không có quyền.',
);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeHousekeepingRepository repo;
  late FakeScheduleRepository schedules;
  late RoomBoardFilterMemory memory;
  late DateTime now;

  setUp(() {
    repo = FakeHousekeepingRepository();
    schedules = FakeScheduleRepository()..onGet = (_) => schedule([]);
    memory = RoomBoardFilterMemory();
    now = afternoon;
  });

  RoomBoardController create({
    Set<String> permissions = const {viewShort, markClean, markDirty},
    int userId = 1,
  }) {
    final c = RoomBoardController(
      repository: repo,
      schedules: schedules,
      user: userWith(permissions, id: userId),
      memory: memory,
      now: () => now,
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<RoomBoardController> loaded() async {
    final c = create()..loadNow();
    await _settle();
    expect(c.board, isNotNull);
    return c;
  }

  List<RoomEntry> entries(RoomBoardController c) => [
    for (final group in c.board!.groups) ...group.entries,
  ];
  List<String> codes(RoomBoardController c) => [
    for (final e in entries(c)) e.room.roomCode,
  ];
  RoomEntry only(RoomBoardController c) => entries(c).single;

  test('C1: gọi phòng và lịch out hôm nay, SHORT, 00:00–23:59', () async {
    await loaded();
    expect(repo.roomCalls, [null]);
    expect(
      schedules.queries.single,
      CheckoutScheduleQuery(
        date: DateTime.utc(2026, 12, 23),
        fromTime: '00:00',
        toTime: '23:59',
        view: CheckoutScheduleView.short,
      ),
    );
  });

  test('C2: xếp Bẩn, Sắp bẩn, Có khách, Sạch; cùng loại giữ thứ tự', () async {
    // Đủ dài để lộ cách xếp không ổn định
    repo.onRooms = (_) => [
      for (var i = 0; i < 60; i++)
        room(
          '${100 + i}',
          dirty: i % 4 == 3,
          occupied: i % 4 == 1,
          changedAt: at(6),
        ),
    ];
    schedules.onGet = (_) => schedule([
      for (var i = 2; i < 60; i += 4) row('${100 + i}', checkOutAt: at(14, 10)),
    ]);
    expect(codes(await loaded()), [
      for (final rest in [3, 2, 1, 0])
        for (var i = rest; i < 60; i += 4) '${100 + i}',
    ]);
  });

  test('C3: tới giờ trả thì Bẩn, đã báo sạch từ giờ đó thì thôi', () async {
    schedules.onGet = (_) => schedule([row('301', checkOutAt: at(12))]);
    for (final (changedAt, dirty) in [
      (null, true),
      (at(11, 59), true),
      (at(12), false),
      (at(12, 1), false),
    ]) {
      repo.onRooms = (_) => [room('301', changedAt: changedAt)];
      final entry = only(await loaded());
      expect(entry.state, dirty ? RoomState.dirty : RoomState.clean);
      expect(
        entry.reason,
        dirty ? 'Đã tới giờ out 12:00, chờ dọn' : 'Sẵn sàng đón khách',
        reason: '$changedAt',
      );
    }
  });

  test('C36: phòng trả tối qua chưa dọn vẫn Bẩn sau 0 giờ', () async {
    // Tới giờ trả, máy chủ tự ghi DIRTY; lịch out hôm nay không còn dòng đó
    now = at(23, 50);
    repo.onRooms = (_) => [room('301', dirty: true, changedAt: at(22, 1))];
    schedules.onGet = (query) => schedule([
      if (query.date == DateTime.utc(2026, 12, 23))
        row('301', checkOutAt: at(22)),
    ]);
    final c = await loaded();
    expect(only(c).reason, 'Đã tới giờ out 22:00, chờ dọn');
    now = at(24, 1);
    await c.refresh();
    expect(schedules.queries.last.date, DateTime.utc(2026, 12, 24));
    expect(only(c).state, RoomState.dirty);
    expect(only(c).reason, 'Chờ dọn');
  });

  test('C4: còn 3, 7, 15, 20, 21 phút', () async {
    repo.onRooms = (_) => [room('301', occupied: true)];
    for (final (left, reason) in [
      (3, 'Khách out sau 5 phút (14:03)'),
      (7, 'Khách out sau 10 phút (14:07)'),
      (15, 'Khách out sau 15 phút (14:15)'),
      (20, 'Khách out sau 20 phút (14:20)'),
      (21, 'Khách đang ở'),
    ]) {
      schedules.onGet = (_) => schedule([row('301', checkOutAt: at(14, left))]);
      expect(only(await loaded()).reason, reason);
    }
  });

  test('C5: khách trả sớm: Bẩn, lý do chỉ là "Chờ dọn"', () async {
    repo.onRooms = (_) => [room('301', dirty: true)];
    schedules.onGet = (_) => schedule([row('301', checkOutAt: at(14, 10))]);
    final c = await loaded();
    expect(only(c).state, RoomState.dirty);
    expect(only(c).reason, 'Chờ dọn');
    now = at(14, 10);
    expect(only(c).reason, 'Đã tới giờ out 14:10, chờ dọn');
  });

  test('C6: giờ trả của cơ sở này không đổi phòng trùng số bên kia', () async {
    repo.onRooms = (_) => [room('301', facilityId: 2), room('301')];
    schedules.onGet = (_) => schedule([row('301', checkOutAt: at(12))]);
    final c = await loaded();
    expect(
      [for (final g in c.board!.groups) (g.facilityId, g.total, g.dirty)],
      [(2, 1, 0), (1, 1, 1)],
    );
  });

  test(
    'C7, C9: bỏ phòng khoá; số trên chip bằng số phòng sau khi lọc',
    () async {
      repo.onRooms = (_) => [
        room('301', dirty: true),
        room('302', dirty: true, suspended: true, food: 'nước ngọt'),
        room('303', food: ' \n '),
        room('304', occupied: true, food: 'hoa quả'),
        room('305'),
        room('401', facilityId: 2),
      ];
      schedules.onGet = (_) => schedule([row('305', checkOutAt: at(14, 5))]);
      final c = await loaded();
      for (final (chip, expected) in [
        (RoomChip.all, ['301', '305', '304', '303', '401']),
        (RoomChip.dirty, ['301']),
        (RoomChip.soon, ['305']),
        (RoomChip.clean, ['303', '401']),
        (RoomChip.food, ['304']),
      ]) {
        c.setChip(chip);
        expect(codes(c), expected);
        expect(c.board!.countOf(chip), expected.length);
      }
      expect(repo.roomCalls, hasLength(1), reason: 'đổi chip không tải lại');
      final group = c.board!.groups.single;
      expect((group.total, group.dirty), (4, 1), reason: 'tính cả cơ sở');
    },
  );

  test('C10: đổi cơ sở nhanh, kết quả và lỗi cũ về muộn bị bỏ', () async {
    final gates = <int?, Completer<List<HousekeepingRoom>>>{};
    repo.onRooms = (id) => (gates[id] = Completer()).future;
    schedules.onFacilities = () => [facility(1), facility(2), facility(3)];
    final c = create()..loadNow();
    await _settle();
    c
      ..setFacility(2)
      ..setFacility(3);
    await _settle();
    expect(repo.roomCalls, [null, 2, 3]);
    expect(schedules.queries.map((q) => q.facilityId), [null, 2, 3]);
    gates[3]!.complete([room('701', facilityId: 3)]);
    await _settle();
    gates[2]!.complete([room('501', facilityId: 2)]);
    gates[null]!.completeError(const ApiException.network());
    await _settle();
    expect(codes(c), ['701']);
    expect(c.staleSince, isNull);
  });

  test('C10: đổi cơ sở thì xoá ngay phòng của cơ sở cũ', () async {
    schedules.onFacilities = () => [facility(1), facility(2)];
    final c = await loaded();
    repo.onRooms = (_) => Completer<List<HousekeepingRoom>>().future;
    c.setFacility(2);
    expect(c.board, isNull);
  });

  test('Phòng và giờ trả áp cùng lúc', () async {
    final gate = Completer<CheckoutSchedule>();
    schedules.onGet = (_) => gate.future;
    final c = create()..loadNow();
    await _settle();
    expect(repo.roomCalls, hasLength(1));
    expect(c.board, isNull);
    gate.complete(schedule([row('302', checkOutAt: at(12))]));
    await _settle();
    expect(c.board!.countOf(RoomChip.dirty), 2);
    expect(c.outsMissing, isFalse);
  });

  group('C11: giờ trả lỗi,', () {
    setUp(() {
      repo.onRooms = (_) => [room('301')];
      schedules.onGet = (_) => schedule([row('301', checkOutAt: at(14, 10))]);
    });
    void breakSchedules() =>
        schedules.onGet = (_) => throw const ApiException.network();

    test('lần đầu: vẫn hiện phòng và cảnh báo', () async {
      breakSchedules();
      final c = await loaded();
      expect(only(c).state, RoomState.clean);
      expect(c.outsMissing, isTrue);
      expect(c.staleSince, isNull);
    });

    test(
      'dùng tạm giờ trả cùng ngày, vẫn cảnh báo, tải được thì hết',
      () async {
        final c = await loaded();
        breakSchedules();
        now = at(14, 11);
        await c.refresh();
        expect(only(c).state, RoomState.dirty);
        expect(c.outsMissing, isTrue);
        schedules.onGet = (_) => schedule([]);
        await c.refresh();
        expect(only(c).state, RoomState.clean);
        expect(c.outsMissing, isFalse);
      },
    );

    test('sang ngày thì không dùng giờ trả cũ, kể cả chưa tải lại', () async {
      now = at(23, 50);
      final c = await loaded();
      expect(only(c).state, RoomState.dirty);
      breakSchedules();
      now = at(24, 0);
      expect(only(c).state, RoomState.clean);
      expect(c.outsMissing, isTrue);
      await c.refresh();
      expect(schedules.queries.last.date, DateTime.utc(2026, 12, 24));
      expect(only(c).state, RoomState.clean);
      expect(c.outsMissing, isTrue);
    });

    test('sang ngày mà đang tải thì chưa cảnh báo, tải lỗi mới báo', () async {
      now = at(23, 50);
      final c = await loaded();
      now = at(24, 0);
      final reply = Completer<CheckoutSchedule>();
      schedules.onGet = (_) => reply.future;
      final done = c.refresh();
      await _settle();
      expect(only(c).state, RoomState.clean);
      expect(c.outsMissing, isFalse);
      reply.completeError(const ApiException.network());
      await done;
      expect(c.outsMissing, isTrue);
    });

    test('đổi cơ sở thì không dùng giờ trả của cơ sở cũ', () async {
      now = at(14, 15);
      schedules.onFacilities = () => [facility(1), facility(2)];
      final c = await loaded();
      expect(only(c).state, RoomState.dirty);
      breakSchedules();
      c.setFacility(1);
      await _settle();
      expect(only(c).state, RoomState.clean);
      expect(c.outsMissing, isTrue);
    });

    test('phòng lỗi thì không áp riêng giờ trả mới', () async {
      final c = await loaded();
      repo.onRooms = (_) => throw const ApiException.network();
      schedules.onGet = (_) => schedule([row('301', checkOutAt: at(12))]);
      await c.refresh();
      expect(only(c).state, RoomState.soon);
      expect(c.staleSince, afternoon);
      expect(c.outsMissing, isFalse);
    });
  });

  test('C12: tải lại lỗi giữ danh sách; lần đầu lỗi thì có câu lỗi', () async {
    repo.onRooms = (_) => throw const ApiException.network();
    final c = create()..loadNow();
    await _settle();
    expect(c.board, isNull);
    expect(c.error, networkErrorMessage);
    repo.onRooms = (_) => [room('301')];
    c.retry();
    expect(c.error, isNull);
    await _settle();
    expect(codes(c), ['301']);
    now = at(14, 5);
    repo.onRooms = (_) => throw const ApiException.network();
    await c.refresh();
    expect(codes(c), ['301']);
    expect(c.error, isNull);
    expect(c.staleSince, afternoon);
  });

  test('403 khi tải lại thì xoá dữ liệu, SESSION_CHANGED thì im', () async {
    final c = await loaded();
    repo.onRooms = (_) => throw const ApiException.sessionChanged();
    await c.refresh();
    expect(c.board, isNotNull);
    expect(c.error, isNull);
    expect(c.staleSince, isNull);
    repo.onRooms = (_) => throw _forbidden;
    await c.refresh();
    expect(c.board, isNull);
    expect(c.outsMissing, isFalse);
    expect(c.error, 'Bạn không có quyền.');
  });

  test('C13: "hôm nay" và giờ hiện ra theo giờ Việt Nam', () async {
    // 17:05 UTC ngày 23 là 00:05 ngày 24 ở Việt Nam
    now = DateTime.utc(2026, 12, 23, 17, 5).toLocal();
    repo.onRooms = (_) => [room('301')];
    schedules.onGet = (_) =>
        schedule([row('301', checkOutAt: DateTime.utc(2026, 12, 23, 17, 15))]);
    final c = await loaded();
    expect(schedules.queries.single.date, DateTime.utc(2026, 12, 24));
    expect(only(c).reason, 'Khách out sau 10 phút (00:15)');
  });

  test('Kéo xuống khi đang tải thì chờ chung', () async {
    final gate = Completer<List<HousekeepingRoom>>();
    repo.onRooms = (_) => gate.future;
    final c = create()..loadNow();
    final refreshed = c.refresh();
    gate.complete([room('301')]);
    await refreshed;
    expect(codes(c), ['301']);
    expect(repo.roomCalls, hasLength(1));
  });

  group('Sau lệnh ghi,', () {
    test('C26: lần tải bắt đầu trước lệnh ghi bị bỏ, không mở nút', () async {
      final c = await loaded();
      final gates = <Completer<List<HousekeepingRoom>>>[];
      repo.onRooms = (_) {
        gates.add(Completer());
        return gates.last.future;
      };
      unawaited(c.refresh());
      await _settle();
      c.onStatusSent(301);
      await _settle();
      expect(gates, hasLength(2), reason: 'không chờ chung lần tải cũ');
      gates[0].complete([room('999')]);
      await _settle();
      expect(c.isUpdating(301), isTrue);
      expect(codes(c), ['301', '302']);
      gates[1].complete([room('301'), room('302')]);
      await _settle();
      expect(c.isUpdating(301), isFalse);
      expect(c.board!.countOf(RoomChip.dirty), 0);
    });

    test('C25: tải lỗi thì vẫn khoá đúng phòng đó tới khi tải được', () async {
      final c = await loaded();
      repo.onRooms = (_) => throw const ApiException.network();
      c.onStatusSent(301);
      await _settle();
      await c.refresh();
      expect(c.isUpdating(301), isTrue);
      expect(c.isUpdating(302), isFalse);
      // Giờ trả lỗi không cản mở khoá
      repo.onRooms = (_) => [room('301')];
      schedules.onGet = (_) => throw const ApiException.network();
      await c.refresh();
      expect(c.isUpdating(301), isFalse);
    });

    test('C25: hai phòng gửi liền, chỉ lần tải sau cùng mở cả hai', () async {
      final c = await loaded();
      final gates = <Completer<List<HousekeepingRoom>>>[];
      repo.onRooms = (_) {
        gates.add(Completer());
        return gates.last.future;
      };
      c.onStatusSent(301);
      await _settle();
      c.onStatusSent(302);
      await _settle();
      gates[0].complete([]);
      await _settle();
      expect([c.isUpdating(301), c.isUpdating(302)], [true, true]);
      gates[1].complete([room('301'), room('302')]);
      await _settle();
      expect([c.isUpdating(301), c.isUpdating(302)], [false, false]);
    });
  });

  group('Việc dọn,', () {
    final pending = task('301', version: 2);
    final cleaning = task(
      '301',
      status: CleaningTaskStatus.inProgress,
      assigneeName: 'Lan',
    );

    test('D1: xếp sau Bẩn, có chip riêng, không tính vào số bẩn', () async {
      repo.onRooms = (_) => [
        room('301', dirty: true),
        room('302', dirty: true),
        room('303', occupied: true),
        room('304', changedAt: at(6)),
      ];
      repo.onTasks = () => [
        cleaning,
        task('304', status: CleaningTaskStatus.inProgress),
      ];
      schedules.onGet = (_) => schedule([row('303', checkOutAt: at(14, 5))]);
      final c = await loaded();
      expect(codes(c), ['302', '301', '303', '304']);
      expect(
        [for (final e in entries(c)) e.state],
        [RoomState.dirty, RoomState.cleaning, RoomState.soon, RoomState.clean],
      );
      expect(c.board!.groups.single.dirty, 1);
      expect(c.board!.countOf(RoomChip.dirty), 1);
      c.setChip(RoomChip.cleaning);
      expect(codes(c), ['301']);
      expect(c.board!.countOf(RoomChip.cleaning), 1);
      expect(only(c).reason, 'Lan đang dọn');
    });

    test('D1: hỏi việc hôm nay của đúng cơ sở', () async {
      memory.save(1, const RoomBoardFilter(facilityId: 2));
      schedules.onFacilities = () => [facility(1), facility(2)];
      await loaded();
      expect(repo.taskCalls, [
        (date: DateTime.utc(2026, 12, 23), facilityId: 2),
      ]);
    });

    test('D2: việc bắt đầu được chỉ có ở phòng Bẩn', () async {
      repo.onTasks = () => [pending, task('302')];
      final c = await loaded();
      final [dirty, clean] = entries(c);
      expect(dirty.startable, same(pending));
      expect(clean.startable, isNull);
    });

    test('D10: lỗi thì giữ "Đang dọn" cũ, ẩn bắt đầu, có cảnh báo', () async {
      repo.onRooms = (_) => [
        room('301', dirty: true),
        room('302', dirty: true),
      ];
      repo.onTasks = () => [cleaning, task('302')];
      final c = await loaded();
      expect(c.tasksMissing, isFalse);
      expect(entries(c).first.startable, isNotNull);
      repo.onTasks = () => throw const ApiException.network();
      await c.refresh();
      expect(c.tasksMissing, isTrue);
      expect(c.outsMissing, isFalse);
      expect(c.staleSince, isNull);
      final [dirty, busy] = entries(c);
      expect(dirty.startable, isNull);
      expect(busy.state, RoomState.cleaning);
      repo.onTasks = () => [task('302')];
      await c.refresh();
      expect(c.tasksMissing, isFalse);
      expect(entries(c).map((e) => e.state).toSet(), {RoomState.dirty});
      expect(entries(c).last.startable, isNotNull);
    });

    test('D10: đang lỗi mà phòng đã đổi trạng thái thì bỏ việc cũ', () async {
      repo.onRooms = (_) => [room('301', dirty: true, changedAt: at(8))];
      repo.onTasks = () => [cleaning];
      final c = await loaded();
      repo.onTasks = () => throw const ApiException.network();
      await c.refresh();
      expect(only(c).state, RoomState.cleaning);
      // Đã có người báo sạch, rồi khách sau trả phòng
      repo.onRooms = (_) => [room('301', dirty: true, changedAt: at(11))];
      await c.refresh();
      expect(only(c).state, RoomState.dirty);
      expect(c.tasksMissing, isTrue);
    });
    test('D10: lần đầu lỗi vẫn đủ phòng', () async {
      repo.onTasks = () => throw const ApiException.badResponse();
      final c = await loaded();
      expect(codes(c), ['301', '302']);
      expect(only(c..setChip(RoomChip.dirty)).startable, isNull);
      expect(c.tasksMissing, isTrue);
    });

    test('D11: qua 0 giờ thì việc hôm qua không còn tính', () async {
      now = at(23, 59);
      repo.onRooms = (_) => [room('301', dirty: true)];
      repo.onTasks = () => [cleaning];
      final c = await loaded();
      expect(only(c).state, RoomState.cleaning);
      now = at(24, 0);
      expect(only(c).state, RoomState.dirty);
      expect(only(c).reason, 'Chờ dọn');
      repo.onTasks = () => throw const ApiException.network();
      await c.refresh();
      expect(repo.taskCalls.last.date, DateTime.utc(2026, 12, 24));
      expect(only(c).state, RoomState.dirty);
      expect(c.tasksMissing, isTrue);
    });

    test('D12: đổi cơ sở thì bỏ việc của lần tải cũ', () async {
      schedules.onFacilities = () => [facility(1), facility(2)];
      repo.onRooms = (_) => [room('301', dirty: true)];
      repo.onTasks = () => [cleaning];
      final c = await loaded();
      final gate = Completer<List<CleaningTask>>();
      repo.onTasks = () => gate.future;
      unawaited(c.refresh());
      await _settle();
      repo.onTasks = () => throw const ApiException.network();
      c.setFacility(1);
      await _settle();
      gate.complete([cleaning]);
      await _settle();
      expect(only(c).state, RoomState.dirty);
      expect(c.tasksMissing, isTrue);
    });

    test('D12: ghi xong thì việc của lần tải trước đó bị bỏ', () async {
      repo.onRooms = (_) => [room('301', dirty: true)];
      repo.onTasks = () => [pending];
      final c = await loaded();
      final gates = <Completer<List<CleaningTask>>>[];
      repo.onTasks = () {
        gates.add(Completer());
        return gates.last.future;
      };
      unawaited(c.refresh());
      await _settle();
      c.onStatusSent(301);
      await _settle();
      gates[0].complete([pending]);
      await _settle();
      expect(c.isUpdating(301), isTrue, reason: 'phải chờ cả việc dọn');
      gates[1].complete([cleaning]);
      await _settle();
      expect(c.isUpdating(301), isFalse);
      expect(only(c).state, RoomState.cleaning);
    });

    test('D22: SESSION_CHANGED ở việc dọn thì im, không áp gì', () async {
      final c = await loaded();
      repo.onRooms = (_) => [room('999')];
      repo.onTasks = () => throw const ApiException.sessionChanged();
      await c.refresh();
      expect(codes(c), ['301', '302']);
      expect(c.tasksMissing, isFalse);
    });
  });

  test('C27: quyền báo sạch và báo bẩn', () {
    for (final (permissions, clean, dirty) in [
      ({viewShort, markClean, markDirty}, true, true),
      ({viewShort, markClean}, true, false),
      ({viewShort, markDirty}, false, false),
    ]) {
      final c = create(permissions: permissions);
      expect((c.canMarkClean, c.canMarkDirty), (clean, dirty));
    }
  });

  test('C28: thiếu view_short thì không gọi gì, kể cả cơ sở', () async {
    final c = create(permissions: {markClean, markDirty})
      ..loadNow()
      ..setAutoRefresh(true)
      ..setFacility(2)
      ..retry()
      ..onStatusSent(301);
    await c.refresh();
    expect(repo.roomCalls, isEmpty);
    expect(schedules.queries, isEmpty);
    expect(schedules.facilityCalls, 0);
  });

  group('Bộ lọc', () {
    test('C33: cùng người thì nhớ, người khác thì không thấy', () {
      schedules.onFacilities = () => Completer<List<Facility>>().future;
      create()
        ..setChip(RoomChip.dirty)
        ..setFacility(2);
      final again = create();
      expect((again.chip, again.facilityId), (RoomChip.dirty, 2));
      final other = create(userId: 2);
      expect((other.chip, other.facilityId), (RoomChip.all, null));
      expect(memory.read(1), isNull, reason: 'đã xoá hẳn');
    });

    test('Cơ sở đã nhớ không còn dùng thì về tất cả, giữ chip', () async {
      memory.save(
        1,
        const RoomBoardFilter(chip: RoomChip.dirty, facilityId: 7),
      );
      schedules.onFacilities = () => [
        facility(1),
        facility(2),
        facility(7, active: false),
      ];
      final c = await loaded();
      expect(c.facilityId, isNull);
      expect(repo.roomCalls, [7, null]);
      expect(memory.read(1)!.chip, RoomChip.dirty);
      expect(memory.read(1)!.facilityId, isNull);
    });
  });

  test('Tên cơ sở tải lỗi thì thử lại ở lần sau', () async {
    schedules.onFacilities = () => throw const ApiException.network();
    repo.onRooms = (_) => [room('301'), room('401', facilityId: 2)];
    final c = await loaded();
    expect(c.facilityName(2), 'Cơ sở 2');
    expect(c.showFacilityPicker, isFalse);
    expect(c.hasManyFacilities, isTrue);
    schedules.onFacilities = () => [facility(1), facility(2)];
    await c.refresh();
    await _settle();
    expect(c.facilityName(2), 'Cơ sở Mẫu 2');
    expect(c.showFacilityPicker, isTrue);
    await c.refresh();
    expect(schedules.facilityCalls, 2);
  });

  test('Dispose khi đang gọi: không báo, không gọi thêm', () async {
    final gate = Completer<List<HousekeepingRoom>>();
    repo.onRooms = (_) => gate.future;
    var notified = 0;
    final c = RoomBoardController(
      repository: repo,
      schedules: schedules,
      user: userWith({viewShort}),
      memory: memory,
      now: () => now,
    )..loadNow();
    c.addListener(() => notified++);
    final refreshed = c.refresh();
    c.dispose();
    gate.complete([room('301')]);
    await refreshed;
    await _settle();
    c.onStatusSent(301);
    await _settle();
    expect(notified, 0);
    expect(repo.roomCalls, hasLength(1));
  });
}
