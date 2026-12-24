import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search.dart';
import 'package:ngonhome_mobile/features/room_search/ui/room_search_controller.dart';
import 'package:ngonhome_mobile/features/room_search/ui/room_search_form.dart';

import '../../../core/support/fake_server.dart';
import '../../checkout_schedule/ui/schedule_test_support.dart'
    show FakeScheduleRepository, facility, morning, userWith;
import 'room_search_test_support.dart';

const _network = ApiException.network();
const _forbidden = ApiException(
  status: 403,
  code: 'FORBIDDEN',
  message: 'Bạn không có quyền.',
);

void main() {
  late FakeRoomSearchRepository repo;
  late FakeScheduleRepository schedules;
  late RoomSearchMemory memory;

  setUp(() {
    repo = FakeRoomSearchRepository();
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    memory = RoomSearchMemory();
  });

  RoomSearchController create({
    Set<String> permissions = const {viewBooking, viewMoney},
    int userId = 1,
  }) {
    final controller = RoomSearchController(
      repository: repo,
      schedules: schedules,
      user: userWith(permissions, id: userId),
      memory: memory,
      now: () => morning,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  /// Đã nhập đủ, bấm Tìm và có kết quả.
  Future<RoomSearchController> searched() async {
    memory.save(1, filledForm, showingResults: false);
    final c = create()
      ..open()
      ..search();
    await settle();
    return c;
  }

  List<String> codes(RoomSearchController c) => [
    for (final g in c.groups!)
      for (final r in g.rooms) r.roomCode,
  ];

  test('G17: mở màn chỉ lấy cơ sở, chưa tìm', () async {
    final c = create()..open();
    await settle();
    expect(schedules.facilityCalls, 1);
    expect(repo.queries, isEmpty);
    expect(c.showingResults, isFalse);
    expect(c.showFacilityPicker, isTrue);
  });

  test('G10: thiếu booking.view thì không gọi gì', () async {
    memory.save(1, filledForm, showingResults: true);
    final c = create(permissions: {viewMoney})
      ..open()
      ..search()
      ..loadNow();
    await c.refresh();
    await settle();
    expect(c.allowed, isFalse);
    expect(repo.queries, isEmpty);
    expect(schedules.facilityCalls, 0);
  });

  test('G4: thiếu giờ thì báo từng ô khi bấm Tìm, không gọi', () async {
    final c = create()..open();
    expect((c.checkInError, c.checkOutError), (null, null));
    c.search();
    expect(c.checkInError, 'Hãy chọn giờ nhận');
    expect(c.checkOutError, 'Hãy chọn giờ trả');
    c.setCheckIn(checkIn);
    expect(c.checkInError, isNull);
    // Giờ sai báo ngay, không đợi bấm
    c.setCheckOut(checkIn);
    expect(c.checkOutError, 'Giờ trả phải sau giờ nhận');
    c.search();
    await settle();
    expect(c.showingResults, isFalse);
    expect(repo.queries, isEmpty);
  });

  test('số khách chỉ trong 1 đến 50', () {
    final c = create();
    for (final (value, expected) in [(0, 2), (51, 2), (1, 1), (50, 50)]) {
      c.setGuests(value);
      expect(c.form.guests, expected);
    }
  });

  test('G1: tìm đúng điều kiện đã nhập', () async {
    final c = create()
      ..open()
      ..setCheckIn(checkIn)
      ..setCheckOut(checkOut)
      ..setGuests(3)
      ..setFacility(2)
      ..search();
    await settle();
    final q = repo.queries.single;
    expect((q.checkInAt, q.checkOutAt), (checkIn, checkOut));
    expect((q.guestCount, q.facilityId), (3, 2));
    expect(c.loadedAt, morning);
    expect(codes(c), ['301']);
  });

  test('G5: nhóm theo cơ sở, chưa dọn xếp sau, giữ thứ tự máy chủ', () async {
    schedules.onFacilities = () => [
      facility(1),
      facility(2),
      facility(3),
      facility(4, active: false),
    ];
    repo.onSearch = (_) => [
      room('B1', facilityId: 2, dirty: true),
      room('B2', facilityId: 2),
      room('B3', facilityId: 2, dirty: true),
      room('B4', facilityId: 2),
      room('A1'),
    ];
    final c = await searched();
    expect([for (final g in c.groups!) g.facilityId], [2, 1]);
    expect(codes(c), ['B2', 'B4', 'B1', 'B3', 'A1']);
    expect(c.fullFacilities, ['Cơ sở Mẫu 3']);
  });

  test('G5: đang lọc một cơ sở thì không kể cơ sở khác là hết phòng', () async {
    final c = create()
      ..open()
      ..setCheckIn(checkIn)
      ..setCheckOut(checkOut)
      ..setFacility(1)
      ..search();
    await settle();
    expect(c.fullFacilities, isEmpty);
  });

  test('G7: sửa điều kiện thì bỏ kết quả, giữ phần đã nhập', () async {
    final c = await searched();
    c.edit();
    expect(c.showingResults, isFalse);
    expect(c.groups, isNull);
    expect(c.loadedAt, isNull);
    expect(c.form.checkIn, checkIn);
    c
      ..setGuests(5)
      ..search();
    await settle();
    expect([for (final q in repo.queries) q.guestCount], [2, 5]);
  });

  test('G7: đang xem kết quả thì không đổi được điều kiện', () async {
    final c = await searched();
    c
      ..setGuests(9)
      ..setCheckIn(checkOut)
      ..search();
    expect(c.form.guests, 2);
    expect(c.form.checkIn, checkIn);
    expect(repo.queries, hasLength(1));
  });

  test('G7: kết quả và lỗi về muộn đều bị bỏ', () async {
    final replies = <Completer<List<AvailableRoom>>>[];
    repo.onSearch = (_) {
      replies.add(Completer());
      return replies.last.future;
    };
    final c = await searched();
    c.edit();
    replies[0].complete([room('CU')]);
    await settle();
    expect(c.groups, isNull);
    expect(c.showingResults, isFalse);

    c.search();
    await settle();
    c.loadNow();
    await settle();
    replies[2].complete([room('MOI')]);
    await settle();
    replies[1].completeError(_network);
    await settle();
    expect(codes(c), ['MOI']);
    expect(c.staleSince, isNull);
  });

  test('G8: lỗi lần đầu, thử lại được', () async {
    repo.onSearch = (_) => throw _network;
    final c = await searched();
    expect(c.error, networkErrorMessage);
    expect(c.groups, isNull);
    repo.onSearch = (_) => [room('302')];
    c.retry();
    expect(c.error, isNull);
    await settle();
    expect(codes(c), ['302']);
  });

  test('G8: tải lại lỗi thì giữ kết quả và báo dữ liệu cũ', () async {
    final c = await searched();
    repo.onSearch = (_) => throw _network;
    await c.refresh();
    expect(codes(c), ['301']);
    expect(c.staleSince, morning);
    expect(c.error, isNull);
    repo.onSearch = (_) => [];
    await c.refresh();
    expect(c.groups, isEmpty);
    expect(c.staleSince, isNull);
  });

  test('G8: 403 khi tải lại thì xoá kết quả', () async {
    final c = await searched();
    repo.onSearch = (_) => throw _forbidden;
    await c.refresh();
    expect(c.groups, isNull);
    expect(c.error, 'Bạn không có quyền.');
  });

  test('G8: phiên đã đổi thì không báo lỗi', () async {
    repo.onSearch = (_) => throw const ApiException.sessionChanged();
    final c = await searched();
    expect(c.error, isNull);
  });

  test('G12: kéo khi đang tìm thì chờ chung; mở lại app thì gọi mới', () async {
    final gate = Completer<List<AvailableRoom>>();
    repo.onSearch = (_) => gate.future;
    final c = await searched();
    var done = 0;
    unawaited(c.refresh().then((_) => done++));
    await settle();
    expect(repo.queries, hasLength(1));
    expect(done, 0);
    c.loadNow();
    await settle();
    expect(repo.queries, hasLength(2));
    gate.complete([room('301')]);
    await settle();
    expect(done, 1);
  });

  test('G11: mở lại thẻ đang xem kết quả thì tìm lại', () async {
    await searched();
    final again = create()..open();
    expect(again.showingResults, isTrue);
    expect(again.groups, isNull);
    await settle();
    expect(repo.queries, hasLength(2));
    expect(codes(again), ['301']);

    final other = create(userId: 2)..open();
    await settle();
    expect(other.showingResults, isFalse);
    expect(other.form.checkIn, isNull);
    expect(repo.queries, hasLength(2));
  });

  for (final (name, facilities) in [
    ('đã ngừng dùng', [facility(1), facility(2, active: false), facility(3)]),
    ('là cơ sở duy nhất', [facility(2)]),
  ]) {
    test('G16: cơ sở đang lọc $name thì bỏ lọc và tìm lại', () async {
      schedules.onFacilities = () => facilities;
      memory.save(
        1,
        filledForm.copyWith(facilityId: () => 2),
        showingResults: true,
      );
      final c = create()..open();
      await settle();
      expect([for (final q in repo.queries) q.facilityId], [2, null]);
      expect(c.form.facilityId, isNull);
      expect(memory.read(1).form.facilityId, isNull);
      expect(codes(c), ['301']);
    });
  }

  test('G16: lấy cơ sở lỗi thì vẫn tìm được, lần tìm sau lấy lại', () async {
    schedules.onFacilities = () => throw _network;
    final c = await searched();
    expect(codes(c), ['301']);
    expect(c.showFacilityPicker, isFalse);
    expect(c.fullFacilities, isEmpty);
    schedules.onFacilities = () => [facility(1), facility(2)];
    await c.refresh();
    await settle();
    expect(c.fullFacilities, ['Cơ sở Mẫu 2']);
  });

  test('gỡ màn khi đang tìm thì không báo nữa', () async {
    final gate = Completer<List<AvailableRoom>>();
    repo.onSearch = (_) => gate.future;
    memory.save(1, filledForm, showingResults: true);
    final c = RoomSearchController(
      repository: repo,
      schedules: schedules,
      user: userWith({viewBooking}),
      memory: memory,
    )..open();
    await settle();
    c.dispose();
    gate.complete([room('301')]);
    await settle();
  });
}
