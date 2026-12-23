import 'dart:async';

import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_repository.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';

const markClean = 'housekeeping.mark_clean';
const markDirty = 'housekeeping.mark_dirty';

/// 14:00 ngày 23/12/2026 giờ Việt Nam.
final afternoon = DateTime.utc(2026, 12, 23, 7);

/// Giờ Việt Nam ngày 23/12/2026.
DateTime at(int hour, [int minute = 0]) =>
    DateTime.utc(2026, 12, 23, hour - 7, minute);

/// Mã phòng nội bộ là số phòng, thêm 1000 cho mỗi cơ sở sau cơ sở 1.
HousekeepingRoom room(
  String code, {
  int facilityId = 1,
  int? id,
  bool dirty = false,
  bool suspended = false,
  bool occupied = false,
  DateTime? changedAt,
  String? food,
  DateTime? foodAt,
}) => HousekeepingRoom(
  roomId: id ?? int.parse(code) + 1000 * (facilityId - 1),
  roomCode: code,
  facilityId: facilityId,
  status: dirty ? HousekeepingStatus.dirty : HousekeepingStatus.clean,
  salesSuspended: suspended,
  occupied: occupied,
  changedAt: changedAt,
  foodNote: food,
  foodReportedAt: foodAt,
);

typedef StatusCall = ({int roomId, HousekeepingStatus target, String key});

/// Repo giả: ghi lại mọi lần gọi, trả lời theo [onRooms] và [onSet].
class FakeHousekeepingRepository implements HousekeepingRepository {
  final List<int?> roomCalls = [];
  final List<StatusCall> sent = [];

  FutureOr<List<HousekeepingRoom>> Function(int? facilityId) onRooms = (_) => [
    room('301', dirty: true),
    room('302'),
  ];
  FutureOr<HousekeepingResult> Function(StatusCall call) onSet = (call) =>
      HousekeepingResult(
        roomId: call.roomId,
        status: call.target,
        changed: true,
      );

  @override
  Future<List<HousekeepingRoom>> rooms({int? facilityId}) async {
    roomCalls.add(facilityId);
    return onRooms(facilityId);
  }

  @override
  Future<HousekeepingResult> setStatus({
    required int roomId,
    required HousekeepingStatus target,
    required String idempotencyKey,
  }) async {
    final call = (roomId: roomId, target: target, key: idempotencyKey);
    sent.add(call);
    return onSet(call);
  }
}
