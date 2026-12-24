import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/day_plan.dart';

import 'calendar_test_support.dart';

/// `đơn 1 00:00-12:00`, `trống ...`: đọc được cả ngày của một phòng.
String _describe(DaySlot slot) {
  final what = switch (slot) {
    OrderSlot(:final order) => 'đơn ${order.code}',
    OverrunSlot(:final order) => 'chưa trả ${order.code}',
    LockSlot(:final lock) => 'khoá ${lock.id}',
    FreeSlot() => 'trống',
  };
  return '$what ${formatVietnamTime(slot.start)}-${formatVietnamTime(slot.end)}';
}

void main() {
  RoomDay dayOf(
    List<Map<String, Object?>> orders, {
    List<Map<String, Object?>> locks = const [],
    bool suspended = false,
    DateTime? now,
  }) => buildDayPlan(
    calendarOf(
      calendarJson(
        rooms: [roomJson(301, suspended: suspended)],
        orders: orders,
        locks: locks,
      ),
    ),
    now ?? at(23, 10),
  ).single.rooms.single;

  List<String> slotsOf(RoomDay day) => [
    for (final s in day.slots) _describe(s),
  ];

  test('L3: phòng không có gì thì trống cả ngày', () {
    final day = dayOf([]);
    expect(slotsOf(day), ['trống 00:00-00:00']);
    expect(day.freeAllDay, isTrue);
    expect(day.occupied, isFalse);
  });

  test('L3: đơn trong ngày và hai khoảng trống', () {
    final day = dayOf([orderJson(1, 301, at(23, 14), at(23, 18))]);
    expect(slotsOf(day), [
      'trống 00:00-14:00',
      'đơn 1 14:00-18:00',
      'trống 18:00-00:00',
    ]);
    expect(day.freeAllDay, isFalse);
    expect(day.occupied, isTrue);
  });

  test('L4: đơn vắt qua nửa đêm bị cắt ở mép ngày, quay vòng', () {
    final day = dayOf([
      orderJson(2, 301, at(23, 14), at(24, 12)),
      orderJson(1, 301, at(22, 14), at(23, 12), status: 'IN_STAY'),
    ]);
    expect(slotsOf(day), [
      'đơn 1 00:00-12:00',
      'trống 12:00-14:00',
      'đơn 2 14:00-00:00',
    ]);
    expect(day.issue, isNull);
  });

  test('L4: khách ở qua nhiều ngày chiếm cả ngày', () {
    expect(
      slotsOf(
        dayOf([orderJson(1, 301, at(21, 14), at(25, 12), status: 'IN_STAY')]),
      ),
      ['đơn 1 00:00-00:00'],
    );
  });

  test('L5: đơn trả 23:45 hôm trước, máy chủ trả về vì giờ dọn lấn sang: '
      'không tính là khách trong ngày', () {
    final day = dayOf([
      orderJson(1, 301, at(22, 14), at(22, 23, 45), status: 'COMPLETED'),
    ]);
    expect(slotsOf(day), ['trống 00:00-00:00']);
    expect(day.previous.single.code, 1);
    expect(day.occupied, isFalse);
  });

  test('L5: trả đúng 0 giờ thì thuộc hôm trước, nhận đúng 0 giờ hôm sau thì '
      'không có trong ngày', () {
    final day = dayOf([
      orderJson(1, 301, at(22, 14), at(23, 0), status: 'COMPLETED'),
    ]);
    expect(day.previous, hasLength(1));
    expect(day.freeAllDay, isTrue);
    expect(slotsOf(dayOf([orderJson(2, 301, at(24, 0), at(24, 12))])), [
      'trống 00:00-00:00',
    ]);
  });

  test(
    'L6: quá giờ trả mà chưa trả: từ giờ trả tới lúc này không phải trống',
    () {
      final day = dayOf([
        orderJson(1, 301, at(22, 14), at(23, 8), status: 'IN_STAY'),
      ]);
      expect(slotsOf(day), [
        'đơn 1 00:00-08:00',
        'chưa trả 1 08:00-10:00',
        'trống 10:00-00:00',
      ]);
      expect(day.issue, 'Quá giờ trả, chưa trả phòng');
    },
  );

  test(
    'L6: hết giờ từ 23:45 hôm trước mà chưa trả: vẫn báo, vẫn chiếm phòng',
    () {
      final day = dayOf([
        orderJson(1, 301, at(22, 14), at(22, 23, 45), status: 'IN_STAY'),
      ]);
      expect(slotsOf(day), ['chưa trả 1 00:00-10:00', 'trống 10:00-00:00']);
      expect(day.issue, 'Quá giờ trả, chưa trả phòng');
      expect(day.occupied, isTrue);
    },
  );

  test(
    'L6: đã trả, còn Mới, hoặc đơn GoHost cũ thì không tính là chưa trả',
    () {
      for (final (status, past) in [
        ('COMPLETED', false),
        ('NEW', false),
        ('IN_STAY', true),
      ]) {
        final day = dayOf([
          orderJson(
            1,
            301,
            at(22, 14),
            at(23, 8),
            status: status,
            pastCheckout: past,
          ),
        ]);
        expect(slotsOf(day), ['đơn 1 00:00-08:00', 'trống 08:00-00:00']);
        expect(
          day.issue,
          past ? 'Quá ngày trả: đơn GoHost chưa trả phòng' : isNull,
        );
      }
    },
  );

  test(
    'L6: khách trước chưa trả thì mọi khoảng sau đều chỉ trống khi khách trả',
    () {
      final day = dayOf([
        orderJson(1, 301, at(22, 14), at(23, 8), status: 'IN_STAY'),
        orderJson(2, 301, at(23, 14), at(23, 18)),
      ]);
      expect(
        [
          for (final s in day.slots)
            if (s is FreeSlot) s.guestStillIn,
        ],
        [true, true],
      );
    },
  );

  test('L6: khoảng sau đơn GoHost cũ chỉ trống khi khách trả, khoảng trước '
      'thì trống', () {
    final day = dayOf([
      orderJson(
        1,
        301,
        at(23, 6),
        at(23, 8),
        status: 'IN_STAY',
        pastCheckout: true,
      ),
      orderJson(2, 301, at(23, 14), at(23, 18)),
    ]);
    expect(
      [
        for (final s in day.slots)
          if (s is FreeSlot) s.guestStillIn,
      ],
      [false, true, true],
    );
  });

  test('L6: khách sau đã vào ở thì khoảng sau đó trống thật; mới đặt thì '
      'chưa', () {
    for (final past in [true, false]) {
      for (final (status, after) in [
        ('COMPLETED', false),
        ('IN_STAY', false),
        ('NEW', true),
      ]) {
        final day = dayOf([
          orderJson(
            1,
            301,
            at(23, 2),
            at(23, 4),
            status: 'IN_STAY',
            pastCheckout: past,
          ),
          orderJson(2, 301, at(23, 11), at(23, 12), status: status),
        ]);
        expect(
          [
            for (final s in day.slots)
              if (s is FreeSlot) s.guestStillIn,
          ],
          [false, true, after],
          reason: '$status, cờ $past',
        );
      }
    }
  });

  test(
    'L6: đơn GoHost cũ được gia hạn quá lúc này thì khoảng sau là trống',
    () {
      final day = dayOf([
        orderJson(
          1,
          301,
          at(23, 0),
          at(23, 12),
          status: 'IN_STAY',
          pastCheckout: true,
        ),
      ]);
      expect((day.slots.last as FreeSlot).guestStillIn, isFalse);
    },
  );

  test('L6: đơn GoHost cũ hết giờ trước 0 giờ vẫn cần xử lý', () {
    final day = dayOf([
      orderJson(
        1,
        301,
        at(22, 14),
        at(22, 23, 45),
        status: 'IN_STAY',
        pastCheckout: true,
      ),
    ]);
    expect(day.issue, 'Quá ngày trả: đơn GoHost chưa trả phòng');
    expect((day.slots.single as FreeSlot).guestStillIn, isTrue);
    expect(day.freeAllDay, isFalse);
  });

  test('L7: việc cần xử lý: mốc 30 phút của giờ nhận, chồng giờ đứng đầu', () {
    final late = orderJson(1, 301, at(23, 9), at(23, 12));
    expect(dayOf([late], now: at(23, 9, 30)).issue, isNull);
    expect(
      dayOf([late], now: at(23, 9, 31)).issue,
      'Quá giờ nhận, chưa nhận phòng',
    );
    expect(dayOf([late], now: at(23, 12)).issue, isNull);
    expect(
      dayOf([
        orderJson(1, 301, at(23, 9), at(23, 12), overlapping: true),
        orderJson(2, 301, at(23, 11), at(23, 15), overlapping: true),
      ]).issue,
      'Chồng giờ với đơn khác',
    );
  });

  test('L7: hai đơn chồng giờ đều hiện, không có khoảng trống giả ở giữa', () {
    expect(
      slotsOf(
        dayOf([
          orderJson(1, 301, at(23, 8), at(23, 20), overlapping: true),
          orderJson(2, 301, at(23, 10), at(23, 12), overlapping: true),
        ]),
      ),
      [
        'trống 00:00-08:00',
        'đơn 1 08:00-20:00',
        'đơn 2 10:00-12:00',
        'trống 20:00-00:00',
      ],
    );
  });

  test('L8: khoá phòng không phải trống, vắt ngày thì cắt; khoá phòng khác '
      'không lẫn vào', () {
    final day = dayOf(
      [],
      locks: [
        lockJson(5, 301, at(22, 8), at(23, 9)),
        lockJson(6, 999, at(23, 10), at(23, 12)),
      ],
    );
    expect(slotsOf(day), ['khoá 5 00:00-09:00', 'trống 09:00-00:00']);
    expect(day.freeAllDay, isFalse);
    expect(day.occupied, isFalse);
  });

  test('L8: phòng ngừng bán không có khoảng trống, vẫn hiện đơn', () {
    expect(slotsOf(dayOf([], suspended: true)), isEmpty);
    expect(dayOf([], suspended: true).freeAllDay, isFalse);
    expect(
      slotsOf(
        dayOf([orderJson(1, 301, at(23, 8), at(23, 9))], suspended: true),
      ),
      ['đơn 1 08:00-09:00'],
    );
  });

  test('L9: khách không đến không giữ phòng, vẫn liệt kê', () {
    final day = dayOf([
      orderJson(1, 301, at(23, 8), at(23, 12), status: 'NO_SHOW'),
    ]);
    expect(day.freeAllDay, isTrue);
    expect(day.noShows.single.code, 1);
    expect(day.issue, isNull);
  });

  test('L9: đơn chưa xếp phòng và đơn ở phòng không có trên lịch tách riêng '
      'theo cơ sở, không chiếm phòng', () {
    final plan = buildDayPlan(
      calendarOf(
        calendarJson(
          rooms: [roomJson(301), roomJson(501, facilityId: 2)],
          orders: [
            orderJson(1, 301, at(23, 8), at(23, 12), unassigned: true),
            orderJson(2, 888, at(23, 8), at(23, 12), facilityId: 3),
          ],
        ),
      ),
      at(23, 10),
    );
    expect([for (final f in plan) f.facilityId], [1, 2, 3]);
    expect(plan[0].unassigned.single.code, 1);
    expect(plan[0].rooms.single.freeAllDay, isTrue);
    expect(plan[1].unassigned, isEmpty);
    expect(plan[2].elsewhere.single.code, 2);
    expect(plan[2].rooms, isEmpty);
  });

  test('L6: xem ngày mai thì khách đang quá giờ hôm nay không lấn sang', () {
    final plan = buildDayPlan(
      calendarOf(
        calendarJson(
          day: 24,
          orders: [
            orderJson(1, 301, at(23, 14), at(23, 23, 45), status: 'IN_STAY'),
          ],
        ),
      ),
      at(23, 23, 50),
    );
    expect(slotsOf(plan.single.rooms.single), ['trống 00:00-00:00']);
  });
}
