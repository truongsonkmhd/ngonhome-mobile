import 'dart:async';

import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/cleaning_task.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/food.dart';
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

/// Việc dọn lúc [scheduledAt], mặc định là Dọn trả của đơn đã hoàn thành.
CleaningTask task(
  String roomCode, {
  CleaningTaskType type = CleaningTaskType.checkout,
  CleaningTaskStatus status = CleaningTaskStatus.pending,
  DateTime? scheduledAt,
  int? taskId,
  int? orderCode = 9001,
  String? orderStatus = 'COMPLETED',
  int? assigneeId,
  String? assigneeName,
  String? note,
  int version = 0,
  DateTime? checkOutAt,
}) {
  final instant = scheduledAt ?? at(12);
  return CleaningTask(
    taskId: taskId,
    orderCode: orderCode,
    roomId: int.parse(roomCode),
    type: type,
    taskDate: isoDate(vietnamToday(instant)),
    scheduledAt: instant,
    scheduledAtText: instant.toIso8601String(),
    status: status,
    assigneeId: assigneeId,
    assigneeName: assigneeName,
    note: note,
    version: version,
    orderStatus: orderStatus,
    checkOutAt: checkOutAt,
  );
}

FoodItem foodItem(int id, String name) =>
    FoodItem(id: id, name: name, category: 'FOOD', active: true);

typedef StartCall = ({CleaningTask task, String key});

/// [note] null là lệnh đã xử lý.
typedef FoodCall = ({int roomId, String? note, String key});

typedef StatusCall = ({int roomId, HousekeepingStatus target, String key});

/// Repo giả: ghi lại mọi lần gọi, trả lời theo các hàm `on...`.
class FakeHousekeepingRepository implements HousekeepingRepository {
  final List<int?> roomCalls = [];
  final List<StatusCall> sent = [];
  final List<({DateTime date, int? facilityId})> taskCalls = [];
  final List<StartCall> started = [];
  final List<FoodCall> foodSent = [];
  int foodItemCalls = 0;

  FutureOr<List<CleaningTask>> Function() onTasks = () => [];
  FutureOr<void> Function(StartCall call) onStart = (_) {};
  FutureOr<FoodResult> Function(FoodCall call) onFood = (call) =>
      FoodResult(roomId: call.roomId, foodNote: call.note, changed: true);
  FutureOr<List<FoodItem>> Function() onFoodItems = () => [
    foodItem(1, 'Mì tôm'),
    foodItem(2, 'Nước suối'),
  ];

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

  @override
  Future<List<CleaningTask>> cleaningTasks({
    required DateTime date,
    int? facilityId,
  }) async {
    taskCalls.add((date: date, facilityId: facilityId));
    return onTasks();
  }

  @override
  Future<void> startCleaning(
    CleaningTask task, {
    required String idempotencyKey,
  }) async {
    final call = (task: task, key: idempotencyKey);
    started.add(call);
    await onStart(call);
  }

  @override
  Future<FoodResult> reportFood({
    required int roomId,
    required String note,
    required String idempotencyKey,
  }) => _food((roomId: roomId, note: note, key: idempotencyKey));

  @override
  Future<FoodResult> clearFood({
    required int roomId,
    required String idempotencyKey,
  }) => _food((roomId: roomId, note: null, key: idempotencyKey));

  Future<FoodResult> _food(FoodCall call) async {
    foodSent.add(call);
    return onFood(call);
  }

  @override
  Future<List<FoodItem>> foodItems() async {
    foodItemCalls++;
    return onFoodItems();
  }
}
