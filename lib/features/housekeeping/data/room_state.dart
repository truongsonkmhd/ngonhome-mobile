import '../../checkout_schedule/data/checkout_schedule.dart';
import 'housekeeping_room.dart';

// Chép quy tắc của web (outStateOf, roomStateOf trong cleaning-calendar.ts).

enum RoomOutKind {
  /// Giờ trả trong 20 phút tới.
  soon,

  /// Đã tới giờ trả mà chưa báo sạch sau giờ đó, hoặc khách trả sớm.
  gone,
}

/// [minutes]: với `soon` là số phút còn lại làm tròn lên 5, 10, 15, 20; với
/// `gone` là số phút đã qua giờ trả, 0 khi khách trả sớm.
typedef RoomOut = ({RoomOutKind kind, DateTime at, int minutes});

/// Thứ tự khai báo là thứ tự xếp thẻ trong một cơ sở.
enum RoomState { dirty, cleaning, soon, occupied, clean }

const _soonStep = Duration(minutes: 5);
const _soonWindow = Duration(minutes: 20);

/// Giờ trả của phòng tính tới [now]. [rows] là lịch out hôm nay, của mọi cơ sở
/// cũng được: ghép theo cơ sở và số phòng vì bản rút gọn không có mã phòng.
RoomOut? roomOutOf(
  HousekeepingRoom room,
  List<CheckoutScheduleRow> rows,
  DateTime now,
) {
  if (room.salesSuspended) return null;
  final times = [
    for (final row in rows)
      if (row.facilityId == room.facilityId && row.roomCode == room.roomCode)
        row.checkOutAt,
  ]..sort();
  if (times.isEmpty) return null;

  final past = times.where((at) => !at.isAfter(now));
  if (past.isNotEmpty) {
    final at = past.last;
    final changedAt = room.changedAt;
    final cleaned =
        room.status == HousekeepingStatus.clean &&
        changedAt != null &&
        !changedAt.isBefore(at);
    if (!cleaned) {
      return (
        kind: RoomOutKind.gone,
        at: at,
        minutes: now.difference(at).inMinutes,
      );
    }
  } else if (room.status == HousekeepingStatus.dirty) {
    return (kind: RoomOutKind.gone, at: times.first, minutes: 0);
  }

  for (final at in times) {
    final left = at.difference(now);
    if (left > Duration.zero && left <= _soonWindow) {
      final steps = (left.inMicroseconds / _soonStep.inMicroseconds).ceil();
      return (
        kind: RoomOutKind.soon,
        at: at,
        minutes: steps * _soonStep.inMinutes,
      );
    }
  }
  return null;
}

/// Trạng thái hiện trên thẻ. Bỏ phòng khoá trước khi gọi. [cleaning]: có việc
/// dọn hôm nay đang làm, chỉ xét khi phòng bẩn.
RoomState roomStateOf(
  HousekeepingRoom room,
  RoomOut? out, {
  bool cleaning = false,
}) {
  if (room.status == HousekeepingStatus.dirty ||
      out?.kind == RoomOutKind.gone) {
    return cleaning ? RoomState.cleaning : RoomState.dirty;
  }
  if (out?.kind == RoomOutKind.soon) return RoomState.soon;
  return room.occupied ? RoomState.occupied : RoomState.clean;
}
