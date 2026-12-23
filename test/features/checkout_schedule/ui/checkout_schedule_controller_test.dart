import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/ui/checkout_schedule_controller.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/ui/checkout_schedule_filter.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/ui/checkout_schedule_rows.dart';

import 'schedule_test_support.dart';

final _d22 = DateTime.utc(2026, 12, 22);
final _d23 = DateTime.utc(2026, 12, 23);
final _d24 = DateTime.utc(2026, 12, 24);
final _d25 = DateTime.utc(2026, 12, 25);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeScheduleRepository repo;
  late CheckoutScheduleFilterMemory memory;
  late DateTime now;

  setUp(() {
    repo = FakeScheduleRepository();
    memory = CheckoutScheduleFilterMemory();
    now = morning;
  });

  CheckoutScheduleController create({
    Set<String> permissions = const {viewShort, viewFull},
    int userId = 1,
  }) {
    final controller = CheckoutScheduleController(
      repository: repo,
      user: userWith(permissions, id: userId),
      memory: memory,
      now: () => now,
    );
    return controller;
  }

  test('B1: mặc định gọi hôm nay, 06:00–16:59, bản đầy đủ', () async {
    final c = create()..loadNow();
    addTearDown(c.dispose);
    await _settle();
    expect(
      repo.queries.single,
      CheckoutScheduleQuery(
        date: _d23,
        fromTime: '06:00',
        toTime: '16:59',
        view: CheckoutScheduleView.full,
      ),
    );
  });

  test('B2: thiếu view_full thì luôn SHORT dù bộ nhớ ghi FULL', () async {
    memory.save(1, CheckoutScheduleFilter(view: CheckoutScheduleView.full));
    final c = create(permissions: {viewShort})..loadNow();
    addTearDown(c.dispose);
    c.setView(CheckoutScheduleView.full);
    await _settle();
    expect(repo.queries.single.view, CheckoutScheduleView.short);
    expect(c.canViewFull, isFalse);
  });

  test('B3: thiếu view_short thì không gọi gì, kể cả cơ sở', () async {
    final c = create(permissions: {viewFull})
      ..loadNow()
      ..setAutoRefresh(true)
      ..retry()
      ..stepDay(1);
    addTearDown(c.dispose);
    await c.refresh();
    expect(repo.queries, isEmpty);
    expect(repo.facilityCalls, 0);
  });

  test('B7: 17:00 UTC là đã sang ngày mới ở Việt Nam', () {
    now = DateTime.utc(2026, 12, 23, 16, 59, 59);
    expect(create().date, _d23);
    now = DateTime.utc(2026, 12, 23, 17);
    expect(create().date, _d24);
  });

  test('B8: kết quả và lỗi của lần gọi cũ về muộn bị bỏ', () async {
    final answers = <DateTime, Completer<CheckoutSchedule>>{};
    repo.onGet = (q) =>
        (answers[q.date] = Completer<CheckoutSchedule>()).future;
    final c = create()..loadNow();
    addTearDown(c.dispose);
    await _settle();
    answers[_d23]!.complete(schedule([row('ngày 23')]));
    await _settle();
    expect(c.schedule!.rows.single.roomCode, 'ngày 23');

    c.stepDay(1);
    expect(c.schedule, isNull, reason: 'đổi lọc thì xoá dữ liệu cũ');
    c.stepDay(1);
    await _settle();
    answers[_d25]!.complete(schedule([row('ngày 25')]));
    await _settle();
    answers[_d24]!.complete(schedule([row('ngày 24')]));
    await _settle();
    expect(c.schedule!.rows.single.roomCode, 'ngày 25');

    c.stepDay(-1);
    c.stepDay(-1);
    await _settle();
    answers[_d24]!.completeError(const ApiException.network());
    await _settle();
    expect(c.error, isNull);
    expect(c.schedule, isNull);
    answers[_d23]!.complete(schedule([row('ngày 23')]));
    await _settle();
    expect(c.schedule!.rows.single.roomCode, 'ngày 23');
    expect(c.staleSince, isNull);
  });

  group('Ngày "hôm nay"', () {
    test('Qua nửa đêm giờ Việt Nam thì tự sang ngày mới', () async {
      now = DateTime.utc(2026, 12, 23, 16, 59, 50);
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      now = DateTime.utc(2026, 12, 23, 17, 0, 20);
      final refreshed = c.refresh();
      expect(c.date, _d24);
      expect(c.schedule, isNull);
      await refreshed;
      expect(repo.queries.map((q) => q.date), [_d23, _d24]);
    });

    test('Qua nửa đêm khi lần gọi cũ còn treo: gọi ngày mới ngay', () async {
      now = DateTime.utc(2026, 12, 23, 16, 59, 50);
      final gates = <Completer<CheckoutSchedule>>[];
      repo.onGet = (_) {
        gates.add(Completer());
        return gates.last.future;
      };
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      now = DateTime.utc(2026, 12, 23, 17, 0, 20);
      unawaited(c.refresh());
      await _settle();
      expect(repo.queries.map((q) => q.date), [_d23, _d24]);
    });

    test('Chọn đúng hôm nay lưu null, ngày khác giữ nguyên', () async {
      final c = create()..loadNow();
      addTearDown(c.dispose);
      c.setDate(_d22);
      expect(memory.read(1)!.date, _d22);
      c.stepDay(1);
      expect(c.date, _d23);
      expect(memory.read(1)!.date, isNull);
      c.setDate(_d25);
      now = now.add(const Duration(days: 1));
      await c.refresh();
      expect(c.date, _d25);
    });

    test('Qua nửa đêm, màn còn hiện ngày cũ: chọn lại ngày cũ thì giữ', () {
      now = DateTime.utc(2026, 12, 23, 16, 59, 50);
      final c = create()..loadNow();
      addTearDown(c.dispose);
      now = DateTime.utc(2026, 12, 23, 17, 0, 5);
      c.setDate(_d23);
      expect(c.date, _d23);
      expect(memory.read(1)!.date, _d23);
    });

    test('Lùi, tới qua đầu tháng và đầu năm', () {
      final c = create();
      addTearDown(c.dispose);
      c.setDate(DateTime.utc(2026, 12, 31));
      c.stepDay(1);
      expect(c.date, DateTime.utc(2027));
      c.stepDay(-1);
      expect(c.date, DateTime.utc(2026, 12, 31));
    });
  });

  group('Ca đêm 22:30–00:59,', () {
    // Giờ Việt Nam ngày 23 hoặc 24/12
    DateTime at(int day, int hour, int minute, [int second = 0]) =>
        DateTime.utc(2026, 12, day, hour - 7, minute, second);

    CheckoutScheduleController night() {
      memory.save(1, CheckoutScheduleFilter(frame: checkoutFrames[2]));
      final c = create()..loadNow();
      addTearDown(c.dispose);
      return c;
    }

    test('B14: giữ đêm đang trực tới hết 00:59, 01:00 sang đêm mới', () async {
      now = at(23, 23, 59, 59);
      final c = night();
      await _settle();
      expect(c.isOngoingNight, isFalse);
      for (final (time, date, ongoing) in [
        (at(24, 0, 0), _d23, true),
        (at(24, 0, 30), _d23, true),
        (at(24, 0, 59, 59), _d23, true),
        (at(24, 1, 0), _d24, false),
        (at(24, 12, 0), _d24, false),
        (at(24, 22, 30), _d24, false),
      ]) {
        now = time;
        final before = c.schedule;
        final refreshed = c.refresh();
        // Còn cùng đêm thì không xoá danh sách đang hiện
        if (ongoing) expect(c.schedule, same(before));
        await refreshed;
        expect(repo.queries.last.date, date, reason: '$time');
        expect(c.date, date);
        expect(c.isOngoingNight, ongoing, reason: '$time');
      }
      expect(memory.read(1)!.date, isNull);
    });

    test('B15: đổi khung lúc 00:30, khung khác theo ngày lịch', () async {
      now = at(24, 0, 30);
      final c = create()..loadNow();
      addTearDown(c.dispose);
      expect(c.date, _d24);
      for (final (index, date) in [
        (2, _d23),
        (1, _d24),
        (2, _d23),
        (3, _d24),
      ]) {
        c.setFrame(checkoutFrames[index]);
        await _settle();
        expect(repo.queries.last.date, date);
        expect(repo.queries.last.fromTime, checkoutFrames[index].from);
      }
    });

    test('B16: ngày tự chọn không đổi khi qua 0 giờ và 01:00', () async {
      now = at(23, 23, 50);
      final c = night();
      for (final chosen in [_d22, _d24, _d25]) {
        now = at(23, 23, 50);
        c.setDate(chosen);
        for (final time in [at(24, 0, 30), at(24, 1, 30)]) {
          now = time;
          await c.refresh();
          expect(repo.queries.last.date, chosen, reason: '$time');
          expect(c.isOngoingNight, isFalse);
        }
      }
    });

    test('B16: lùi, tới ngày lúc 00:30 đi đúng một ngày và giữ', () async {
      now = at(24, 0, 30);
      final c = night();
      expect(c.date, _d23);
      c.stepDay(1);
      expect(c.date, _d24);
      await c.refresh();
      expect(c.date, _d24, reason: 'không bị kéo về đêm đang trực');
      c.setFrame(checkoutFrames[3]);
      c.setFrame(checkoutFrames[2]);
      expect(c.date, _d24);
      c.stepDay(-1);
      expect(c.date, _d23);
      now = at(24, 1, 0);
      await c.refresh();
      expect(c.date, _d23, reason: 'đã tự chọn thì 01:00 không nhảy');
      c.stepDay(1);
      expect(memory.read(1)!.date, isNull, reason: 'về lại theo hôm nay');
    });

    test('B17: khôi phục bộ lọc sau khi hết phiên', () async {
      now = at(23, 23, 50);
      create()
        ..setFrame(checkoutFrames[2])
        ..dispose();
      for (final (time, date) in [
        (at(24, 0, 40), _d23),
        (at(24, 1, 0), _d24),
      ]) {
        now = time;
        final c = create()..loadNow();
        await _settle();
        expect(repo.queries.last.date, date);
        c.dispose();
      }
      now = at(24, 0, 40);
      create()
        ..stepDay(1)
        ..dispose();
      final c = create();
      addTearDown(c.dispose);
      expect(c.date, _d24, reason: 'ngày tự chọn vẫn được nhớ');
    });

    test('B14: qua đầu năm vẫn là đêm 31/12', () {
      now = DateTime.utc(2026, 12, 31, 17, 30);
      expect(night().date, DateTime.utc(2026, 12, 31));
    });
  });

  group('Tải lại', () {
    test('B11: lỗi thì giữ danh sách và giờ của dữ liệu', () async {
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      now = now.add(const Duration(minutes: 5));
      repo.onGet = (_) => throw const ApiException.network();
      await c.refresh();
      expect(c.schedule, isNotNull);
      expect(c.error, isNull);
      expect(c.staleSince, morning);
      repo.onGet = (_) => schedule([row('302')]);
      await c.refresh();
      expect(c.staleSince, isNull);
      expect(c.schedule!.rows.single.roomCode, '302');
    });

    test('403 thì bỏ dữ liệu và hiện lỗi', () async {
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      repo.onGet = (_) => throw const ApiException(
        status: 403,
        code: 'FORBIDDEN',
        message: 'Bạn không có quyền.',
      );
      await c.refresh();
      expect(c.schedule, isNull);
      expect(c.staleSince, isNull);
      expect(c.error, 'Bạn không có quyền.');
    });

    test('SESSION_CHANGED không hiện thành lỗi', () async {
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      repo.onGet = (_) => throw const ApiException.sessionChanged();
      await c.refresh();
      expect(c.error, isNull);
      expect(c.staleSince, isNull);
    });

    test('Kéo xuống khi đang tải cùng bộ lọc thì không gọi chồng', () async {
      final gate = Completer<CheckoutSchedule>();
      repo.onGet = (_) => gate.future;
      final c = create()..loadNow();
      addTearDown(c.dispose);
      final refreshed = c.refresh();
      gate.complete(schedule([row('301')]));
      await refreshed;
      expect(c.schedule, isNotNull);
      expect(repo.queries, hasLength(1));
    });
  });

  group('Cơ sở', () {
    test('Tải lỗi không hỏng màn, thử lại ở lần tải sau', () async {
      repo.onFacilities = () => throw const ApiException.network();
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      expect(c.schedule, isNotNull);
      expect(c.showFacilityPicker, isFalse);
      expect(c.facilityName(7), 'Cơ sở 7');
      repo.onFacilities = () => [
        facility(1),
        facility(2),
        facility(7, name: 'Cơ sở Cũ', active: false),
      ];
      await c.refresh();
      await _settle();
      expect(c.showFacilityPicker, isTrue);
      expect(c.activeFacilities.map((f) => f.id), [1, 2]);
      expect(c.facilityName(7), 'Cơ sở Cũ');
      await c.refresh();
      expect(repo.facilityCalls, 2);
    });

    test('B18: tên trên thẻ là null khi chưa có, không lộ mã', () async {
      repo.onFacilities = () => [facility(1), facility(2)];
      final c = create()..loadNow();
      addTearDown(c.dispose);
      expect(c.knownFacilityName(1), isNull);
      await _settle();
      expect(c.knownFacilityName(1), 'Cơ sở Mẫu 1');
      expect(c.knownFacilityName(9), isNull);
    });

    test('Cơ sở đã nhớ không còn dùng thì về tất cả', () async {
      memory.save(1, CheckoutScheduleFilter(facilityId: 7));
      repo.onFacilities = () => [
        facility(1),
        facility(2),
        facility(7, active: false),
      ];
      final c = create()..loadNow();
      addTearDown(c.dispose);
      await _settle();
      expect(c.facilityId, isNull);
      expect(repo.queries.map((q) => q.facilityId), [7, null]);
      expect(memory.read(1)!.facilityId, isNull);
      expect(c.schedule, isNotNull);
    });

    test('Đang lọc theo cơ sở mà chưa tải được tên thì vẫn bỏ lọc được', () {
      memory.save(1, CheckoutScheduleFilter(facilityId: 2));
      final c = create();
      addTearDown(c.dispose);
      expect(c.showFacilityPicker, isTrue);
    });
  });

  test('A7: cùng người đăng nhập lại thì về đúng bộ lọc', () async {
    create()
      ..setFrame(checkoutFrames[2])
      ..setView(CheckoutScheduleView.short)
      ..dispose();
    final c = create()..loadNow();
    addTearDown(c.dispose);
    await _settle();
    expect(repo.queries.last.fromTime, '22:30');
    expect(repo.queries.last.view, CheckoutScheduleView.short);
  });

  test('A10: người khác không thấy bộ lọc của người trước', () {
    create()
      ..setFrame(checkoutFrames[2])
      ..dispose();
    final other = create(userId: 2);
    addTearDown(other.dispose);
    expect(other.frame, checkoutFrames.first);
    expect(memory.read(1), isNull, reason: 'đã xoá hẳn');
  });

  test('Dispose khi đang gọi: không báo, không ném, không gọi thêm', () async {
    final gate = Completer<CheckoutSchedule>();
    final facilities = Completer<List<Facility>>();
    repo
      ..onGet = ((_) => gate.future)
      ..onFacilities = () => facilities.future;
    var notified = 0;
    final c = create()
      ..loadNow()
      ..addListener(() => notified++);
    final refreshed = c.refresh();
    c.dispose();
    gate.complete(schedule([row('301')]));
    facilities.complete([facility(1), facility(2)]);
    await refreshed;
    await _settle();
    expect(notified, 0);
    expect(repo.queries, hasLength(1));
  });

  test('B5: câu tiền', () {
    expect(moneyShort(0), 'đã TT');
    expect(moneyShort(350000), 'còn 350 k');
    expect(moneyShort(-50000), 'phải hoàn 50 k');
    expect(moneyShort(1250999), 'còn 1.250 k');
    expect(moneyShort(-1234567000), 'phải hoàn 1.234.567 k');
  });

  test('B4: nhãn khách sau theo giờ Việt Nam', () {
    final next = DateTime.utc(2026, 12, 23, 7, 30);
    expect(
      nextGuestLabel(row('301', urgent: true, nextCheckInAt: next)),
      'DỌN GẤP, khách sau vào 14:30',
    );
    expect(nextGuestLabel(row('301', urgent: true)), 'DỌN GẤP');
    expect(
      nextGuestLabel(row('301', nextCheckInAt: next)),
      'khách sau vào 14:30',
    );
    expect(nextGuestLabel(row('301')), isNull);
  });
}
