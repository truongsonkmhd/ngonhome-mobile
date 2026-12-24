import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/overview/ui/live_controller.dart';

import '../../core/support/fake_server.dart' show settle;
import '../checkout_schedule/ui/schedule_test_support.dart' show facility;

void main() {
  late List<int?> calls;
  late FutureOr<String> Function(int? facilityId) onFetch;
  late FutureOr<List<Facility>> Function() onFacilities;
  late OverviewFacilityMemory memory;
  late DateTime now;

  setUp(() {
    calls = [];
    onFetch = (id) => 'dữ liệu $id';
    onFacilities = () => [facility(1), facility(2)];
    memory = OverviewFacilityMemory();
    now = DateTime.utc(2026, 12, 23, 3);
  });

  LiveController<String> create({int userId = 1}) {
    final controller = LiveController<String>(
      fetchData: (id) async {
        calls.add(id);
        return onFetch(id);
      },
      fetchFacilities: () async => onFacilities(),
      userId: userId,
      memory: memory,
      now: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  const down = ApiException(
    code: 'INTERNAL_ERROR',
    status: 503,
    message: 'Bận',
  );

  test('T5: đổi cơ sở bỏ dữ liệu cũ ngay, phản hồi về muộn bị bỏ', () async {
    final first = Completer<String>();
    final second = Completer<String>();
    onFetch = (id) => id == null ? first.future : second.future;
    final c = create()..loadNow();
    c.setFacility(2);
    expect(c.data, isNull);
    second.complete('cơ sở 2');
    await settle();
    first.complete('mọi cơ sở');
    await settle();
    expect(c.data, 'cơ sở 2');
    expect(calls, [null, 2]);

    final late = Completer<String>();
    onFetch = (_) => late.future;
    c.setFacility(1);
    expect(c.data, isNull);
    expect(c.loadedAt, isNull);
    late.complete('x');
    await settle();
  });

  test(
    'T6: tải lại lỗi thì giữ dữ liệu và ghi giờ cũ; được lại thì bỏ',
    () async {
      final c = create()..loadNow();
      await settle();
      final loadedAt = now;
      now = now.add(const Duration(minutes: 1));
      onFetch = (_) => throw down;
      await c.refresh();
      expect(c.data, 'dữ liệu null');
      expect(c.staleSince, loadedAt);
      expect(c.error, isNull);
      onFetch = (_) => 'mới';
      await c.refresh();
      expect(c.data, 'mới');
      expect(c.staleSince, isNull);
    },
  );

  test('T6: lỗi lần đầu thì báo, thử lại được; 403 thì xoá dữ liệu', () async {
    onFetch = (_) => throw down;
    final c = create()..loadNow();
    await settle();
    expect(c.error, isNotNull);
    onFetch = (_) => 'được';
    c.retry();
    expect(c.error, isNull);
    await settle();
    expect(c.data, 'được');
    onFetch = (_) => throw const ApiException(
      code: 'FORBIDDEN',
      status: 403,
      message: 'Không có quyền',
    );
    await c.refresh();
    expect(c.data, isNull);
    expect(c.staleSince, isNull);
    expect(c.error, 'Không có quyền');
  });

  test('T6: phiên đổi thì không báo lỗi', () async {
    onFetch = (_) => throw const ApiException(
      code: 'SESSION_CHANGED',
      status: 0,
      message: 'x',
    );
    final c = create()..loadNow();
    await settle();
    expect(c.error, isNull);
    expect(c.data, isNull);
  });

  test('T7: đang tải thì làm mới chờ chung, không gọi chồng', () async {
    final gate = Completer<String>();
    onFetch = (_) => gate.future;
    final c = create()..loadNow();
    final waiting = [c.refresh(), c.refresh()];
    expect(calls, hasLength(1));
    gate.complete('xong');
    await Future.wait(waiting);
    expect(c.data, 'xong');
  });

  test('T8: nhớ cơ sở theo người, người khác thì quên', () async {
    create().setFacility(2);
    expect(create().facilityId, 2);
    expect(create(userId: 2).facilityId, isNull);
    expect(create().facilityId, isNull);
  });

  test('T8: cơ sở đang lọc đã ngừng thì về mọi cơ sở và tải lại', () async {
    memory.save(1, 2);
    onFacilities = () => [facility(1), facility(2, active: false), facility(3)];
    final c = create()..loadNow();
    await settle();
    expect(c.facilityId, isNull);
    expect(memory.read(1), isNull);
    expect(calls, [2, null]);
    expect(c.data, 'dữ liệu null');
    expect([for (final f in c.activeFacilities) f.id], [1, 3]);
  });

  test('T8: không tải được cơ sở thì vẫn có số, lần sau thử lại', () async {
    onFacilities = () => throw down;
    final c = create()..loadNow();
    await settle();
    expect(c.data, isNotNull);
    expect(c.showFacilityPicker, isFalse);
    onFacilities = () => [facility(1), facility(2)];
    await c.refresh();
    await settle();
    expect(c.showFacilityPicker, isTrue);
  });

  test('Đóng màn giữa lúc tải thì không báo gì nữa', () async {
    final gate = Completer<String>();
    onFetch = (_) => gate.future;
    var notified = 0;
    final c = LiveController<String>(
      fetchData: (_) async => onFetch(null),
      fetchFacilities: () async => onFacilities(),
      userId: 1,
      memory: memory,
    )..loadNow();
    c.addListener(() => notified++);
    c.dispose();
    gate.complete('muộn');
    await settle();
    expect(notified, 0);
  });
}
