import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';
import 'cleaning_task.dart';
import 'food.dart';
import 'housekeeping_room.dart';

abstract interface class HousekeepingRepository {
  /// Mọi phòng, kể cả phòng khoá ([HousekeepingRoom.salesSuspended]).
  Future<List<HousekeepingRoom>> rooms({int? facilityId});

  /// Gửi lại cùng một lệnh thì phải dùng lại đúng [idempotencyKey].
  Future<HousekeepingResult> setStatus({
    required int roomId,
    required HousekeepingStatus target,
    required String idempotencyKey,
  });

  /// Việc dọn của ngày [date]. Máy chủ giấu việc đã giao cho người khác.
  Future<List<CleaningTask>> cleaningTasks({
    required DateTime date,
    int? facilityId,
  });

  /// Chuyển [task] sang đang làm. Người khác vừa sửa việc thì 409.
  Future<void> startCleaning(
    CleaningTask task, {
    required String idempotencyKey,
  });

  Future<FoodResult> reportFood({
    required int roomId,
    required String note,
    required String idempotencyKey,
  });

  /// Xoá ghi chú đồ ăn đang có, kể cả ghi chú người khác vừa đổi.
  Future<FoodResult> clearFood({
    required int roomId,
    required String idempotencyKey,
  });

  /// Đồ ăn, đồ uống đang bán, theo thứ tự danh mục.
  Future<List<FoodItem>> foodItems();
}

class HttpHousekeepingRepository implements HousekeepingRepository {
  const HttpHousekeepingRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<HousekeepingRoom>> rooms({int? facilityId}) async {
    final body = JsonObject.of(
      await _api.get(
        '/api/housekeeping/rooms',
        query: facilityId == null ? null : {'facilityId': '$facilityId'},
      ),
    );
    return readJsonList(
      body.required<Object>('items'),
      HousekeepingRoom.fromJson,
    );
  }

  @override
  Future<HousekeepingResult> setStatus({
    required int roomId,
    required HousekeepingStatus target,
    required String idempotencyKey,
  }) async {
    final result = HousekeepingResult.fromJson(
      await _api.put(
        '/api/rooms/$roomId/housekeeping-status',
        body: {'status': target.wire},
        idempotencyKey: idempotencyKey,
      ),
    );
    // Trả lời cho phòng khác hoặc đích khác: không chắc lệnh đã ghi đúng
    if (result.roomId != roomId || result.status != target) {
      throw const ApiException.badResponse();
    }
    return result;
  }

  @override
  Future<List<CleaningTask>> cleaningTasks({
    required DateTime date,
    int? facilityId,
  }) async {
    final day = isoDate(date);
    final body = JsonObject.of(
      await _api.get(
        '/api/cleaning-tasks',
        query: {
          'from': day,
          'to': day,
          if (facilityId != null) 'facilityId': '$facilityId',
        },
      ),
    );
    final tasks = readJsonList(
      body.required<Object>('items'),
      CleaningTask.fromJson,
    );
    // Máy chủ lọc theo giờ dự kiến: Dọn lưu đã đổi giờ có thể thuộc ngày khác
    return [
      for (final task in tasks)
        if (task.taskDate == day) task,
    ];
  }

  @override
  Future<void> startCleaning(
    CleaningTask task, {
    required String idempotencyKey,
  }) async {
    final orderCode = task.orderCode;
    final reply = CleaningTask.fromJson(
      JsonObject.of(
        await _api.put(
          orderCode == null
              ? '/api/cleaning-tasks/${task.taskId}'
              : '/api/orders/$orderCode/cleaning-task',
          query: orderCode == null
              ? null
              : {
                  'type': task.type.wire,
                  if (task.type == CleaningTaskType.stayover)
                    'date': task.taskDate,
                },
          // Máy chủ thay cả bộ: thiếu ô nào là xoá ô đó của người khác
          body: {
            'version': task.version,
            'scheduledAt': task.scheduledAtText,
            'status': CleaningTaskStatus.inProgress.wire,
            'assigneeId': task.assigneeId,
            'note': task.note,
          },
          idempotencyKey: idempotencyKey,
        ),
      ),
    );
    if (reply.roomId != task.roomId ||
        reply.status != CleaningTaskStatus.inProgress) {
      throw const ApiException.badResponse();
    }
  }

  @override
  Future<FoodResult> reportFood({
    required int roomId,
    required String note,
    required String idempotencyKey,
  }) async {
    final result = FoodResult.fromJson(
      await _api.put(
        '/api/rooms/$roomId/food-note',
        body: {'note': note},
        idempotencyKey: idempotencyKey,
      ),
    );
    if (result.roomId != roomId) throw const ApiException.badResponse();
    return result;
  }

  @override
  Future<FoodResult> clearFood({
    required int roomId,
    required String idempotencyKey,
  }) async {
    final result = FoodResult.fromJson(
      await _api.delete(
        '/api/rooms/$roomId/food-note',
        idempotencyKey: idempotencyKey,
      ),
    );
    if (result.roomId != roomId || result.foodNote != null) {
      throw const ApiException.badResponse();
    }
    return result;
  }

  @override
  Future<List<FoodItem>> foodItems() async {
    final body = JsonObject.of(await _api.get('/api/service-items'));
    final items = readJsonList(
      body.required<Object>('items'),
      FoodItem.fromJson,
    );
    return [
      for (final item in items)
        if (item.active && item.isFood) item,
    ];
  }
}
