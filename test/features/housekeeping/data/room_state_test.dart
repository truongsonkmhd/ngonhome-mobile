import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/room_state.dart';

final _now = DateTime.utc(2026, 1, 2, 7); // 14:00 giờ Việt Nam

DateTime _at(int hour, [int minute = 0, int second = 0]) =>
    DateTime.utc(2026, 1, 2, hour, minute, second);

final _yesterday = DateTime.utc(2026, 1, 1, 5);

HousekeepingRoom _room({
  HousekeepingStatus status = HousekeepingStatus.clean,
  DateTime? changedAt,
  bool neverChanged = false,
  bool salesSuspended = false,
  bool occupied = false,
}) => HousekeepingRoom(
  roomId: 11,
  roomCode: '301',
  facilityId: 1,
  status: status,
  salesSuspended: salesSuspended,
  occupied: occupied,
  changedAt: neverChanged ? null : changedAt ?? _yesterday,
);

final _dirty = _room(status: HousekeepingStatus.dirty);

CheckoutScheduleRow _row(
  DateTime at, {
  String roomCode = '301',
  int facilityId = 1,
}) => CheckoutScheduleRow(
  checkOutAt: at,
  roomCode: roomCode,
  facilityId: facilityId,
  urgent: false,
);

RoomOut _soon(DateTime at, int minutes) =>
    (kind: RoomOutKind.soon, at: at, minutes: minutes);

RoomOut _gone(DateTime at, int minutes) =>
    (kind: RoomOutKind.gone, at: at, minutes: minutes);

void main() {
  group('roomOutOf', () {
    test('C4: còn 3, 7, 15, 20, 21 phút', () {
      for (final (left, shown) in [(3, 5), (7, 10), (15, 15), (20, 20)]) {
        final at = _at(7, left);
        expect(roomOutOf(_room(), [_row(at)], _now), _soon(at, shown));
      }
      expect(roomOutOf(_room(), [_row(_at(7, 21))], _now), isNull);
    });

    test('C4: lẻ giây vẫn làm tròn lên, quá 20 phút một giây thì không', () {
      for (final (at, shown) in [
        (_at(7, 0, 1), 5),
        (_at(7, 5), 5),
        (_at(7, 5, 1), 10),
        (_at(7, 19, 59), 20),
      ]) {
        expect(roomOutOf(_room(), [_row(at)], _now), _soon(at, shown));
      }
      expect(roomOutOf(_room(), [_row(_at(7, 20, 1))], _now), isNull);
    });

    test('C3: tới giờ trả mà chưa báo sạch sau giờ đó thì đã trả', () {
      expect(
        roomOutOf(_room(), [_row(_at(6, 48))], _now),
        _gone(_at(6, 48), 12),
      );
      expect(
        roomOutOf(_room(neverChanged: true), [_row(_now)], _now),
        _gone(_now, 0),
      );
      expect(roomOutOf(_dirty, [_row(_at(5))], _now), _gone(_at(5), 120));
    });

    test('C3: báo sạch đúng bằng hoặc sau giờ trả thì thôi', () {
      final rows = [_row(_at(6, 48))];
      for (final changedAt in [_at(6, 48), _at(6, 55)]) {
        expect(roomOutOf(_room(changedAt: changedAt), rows, _now), isNull);
      }
      expect(
        roomOutOf(_room(changedAt: _at(6, 47, 59)), rows, _now),
        _gone(_at(6, 48), 12),
      );
    });

    test('C3: phòng Bẩn thì giờ đổi sau giờ trả không làm sạch', () {
      final room = _room(
        status: HousekeepingStatus.dirty,
        changedAt: _at(6, 55),
      );
      expect(roomOutOf(room, [_row(_at(6, 48))], _now), _gone(_at(6, 48), 12));
    });

    test('C5: phòng Bẩn, giờ trả còn phía trước: đã trả, dòng sớm nhất', () {
      expect(
        roomOutOf(_dirty, [_row(_at(10)), _row(_at(7, 10))], _now),
        _gone(_at(7, 10), 0),
      );
    });

    test('Nhiều lượt trong ngày: xét lượt muộn nhất đã tới giờ', () {
      final rows = [_row(_at(7, 10)), _row(_at(6)), _row(_at(2))];
      expect(roomOutOf(_room(), rows, _now), _gone(_at(6), 60));
      // Đã dọn lượt trước thì chuyển sang lượt sắp tới
      expect(
        roomOutOf(_room(changedAt: _at(6, 30)), rows, _now),
        _soon(_at(7, 10), 10),
      );
      // Mới dọn lượt đầu, lượt sau đã tới giờ
      expect(
        roomOutOf(_room(changedAt: _at(3)), rows, _now),
        _gone(_at(6), 60),
      );
    });

    test('Không có giờ trả hôm nay thì không có gì', () {
      expect(roomOutOf(_dirty, [], _now), isNull);
      expect(roomOutOf(_room(), [], _now), isNull);
    });

    test('C6: giờ trả của cơ sở khác hoặc phòng khác không ảnh hưởng', () {
      final rows = [
        for (final at in [_at(6), _at(7, 5)]) ...[
          _row(at, facilityId: 2),
          _row(at, roomCode: '302'),
        ],
      ];
      expect(roomOutOf(_room(), rows, _now), isNull);
      expect(roomOutOf(_dirty, rows, _now), isNull);
    });

    test('C7: phòng khoá thì không có gì', () {
      final room = _room(salesSuspended: true);
      expect(roomOutOf(room, [_row(_at(7, 5))], _now), isNull);
      expect(roomOutOf(room, [_row(_at(6))], _now), isNull);
    });

    test('C13: so theo thời điểm, không theo múi giờ của now', () {
      final rows = [_row(_at(7, 3))];
      expect(roomOutOf(_room(), rows, _now.toLocal()), _soon(_at(7, 3), 5));
    });
  });

  group('roomStateOf', () {
    final soon = _soon(_at(7, 10), 10);
    final gone = _gone(_at(6), 60);

    test('Xét theo thứ tự Bẩn, Sắp bẩn, Có khách, Sạch', () {
      final occupied = _room(occupied: true);
      expect(roomStateOf(_dirty, null), RoomState.dirty);
      expect(roomStateOf(occupied, soon), RoomState.soon);
      expect(roomStateOf(_room(), soon), RoomState.soon);
      expect(roomStateOf(occupied, null), RoomState.occupied);
      expect(roomStateOf(_room(), null), RoomState.clean);
    });

    test('C3: tới giờ trả mà chưa báo sạch là Bẩn dù còn ghi Sạch', () {
      expect(roomStateOf(_room(occupied: true), gone), RoomState.dirty);
      expect(roomStateOf(_room(), gone), RoomState.dirty);
    });

    test('C5: phòng DIRTY luôn là Bẩn, không phải Sắp bẩn', () {
      expect(roomStateOf(_dirty, soon), RoomState.dirty);
      final out = roomOutOf(_dirty, [_row(_at(7, 10))], _now);
      expect(roomStateOf(_dirty, out), RoomState.dirty);
    });

    test('D1: có người dọn thì Đang dọn, chỉ khi phòng bẩn', () {
      expect(roomStateOf(_dirty, null, cleaning: true), RoomState.cleaning);
      expect(roomStateOf(_room(), gone, cleaning: true), RoomState.cleaning);
      expect(roomStateOf(_room(), soon, cleaning: true), RoomState.soon);
      expect(roomStateOf(_room(), null, cleaning: true), RoomState.clean);
      expect(
        roomStateOf(_room(occupied: true), null, cleaning: true),
        RoomState.occupied,
      );
    });
  });
}
