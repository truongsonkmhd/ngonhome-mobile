import 'package:flutter/foundation.dart' show mergeSort;

import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';

enum CleaningTaskType {
  /// Dọn trả.
  checkout('CHECKOUT'),

  /// Dọn nhận.
  arrival('ARRIVAL'),

  /// Dọn lưu.
  stayover('STAYOVER'),

  /// Phát sinh.
  other('OTHER'),

  /// Kiểm tra định kỳ.
  inspect('INSPECT');

  const CleaningTaskType(this.wire);

  final String wire;

  static CleaningTaskType fromWire(String wire) => values.firstWhere(
    (type) => type.wire == wire,
    orElse: () => throw const ApiException.badResponse(),
  );
}

enum CleaningTaskStatus {
  pending('PENDING'),
  inProgress('IN_PROGRESS'),
  done('DONE'),
  cancelled('CANCELLED');

  const CleaningTaskStatus(this.wire);

  final String wire;

  static CleaningTaskStatus fromWire(String wire) => values.firstWhere(
    (status) => status.wire == wire,
    orElse: () => throw const ApiException.badResponse(),
  );
}

/// Một việc dọn. Phản hồi có tên khách, app không đọc. [orderCode] và [note]
/// chỉ để gửi lại cho máy chủ, không hiện ở đâu.
class CleaningTask {
  const CleaningTask({
    this.taskId,
    this.orderCode,
    required this.roomId,
    required this.type,
    required this.taskDate,
    required this.scheduledAt,
    required this.scheduledAtText,
    required this.status,
    this.assigneeId,
    this.assigneeName,
    this.note,
    required this.version,
    this.orderStatus,
    this.checkOutAt,
  });

  factory CleaningTask.fromJson(JsonObject o) {
    final taskId = o.optional<int>('taskId');
    final orderCode = o.optional<int>('orderCode');
    // Thiếu cả hai thì không có địa chỉ để sửa việc
    if (taskId == null && orderCode == null) {
      throw const ApiException.badResponse();
    }
    return CleaningTask(
      taskId: taskId,
      orderCode: orderCode,
      roomId: o.required<int>('roomId'),
      type: CleaningTaskType.fromWire(o.required<String>('type')),
      taskDate: o.required<String>('taskDate'),
      scheduledAt: o.requiredInstant('scheduledAt'),
      scheduledAtText: o.required<String>('scheduledAt'),
      status: CleaningTaskStatus.fromWire(o.required<String>('status')),
      assigneeId: o.optional<int>('assigneeId'),
      assigneeName: o.optional<String>('assigneeName'),
      note: o.optional<String>('note'),
      version: o.required<int>('version'),
      orderStatus: o.optional<String>('orderStatus'),
      checkOutAt: o.optionalInstant('checkOutAt'),
    );
  }

  /// Null khi việc theo đơn chưa ai sửa.
  final int? taskId;

  /// Null khi việc tạo tay.
  final int? orderCode;
  final int roomId;
  final CleaningTaskType type;

  /// `yyyy-MM-dd` theo giờ Việt Nam.
  final String taskDate;
  final DateTime scheduledAt;

  /// Đúng chuỗi máy chủ trả, để gửi lại nguyên vẹn.
  final String scheduledAtText;
  final CleaningTaskStatus status;

  /// Người được giao, không phải người bấm bắt đầu.
  final int? assigneeId;
  final String? assigneeName;
  final String? note;
  final int version;
  final String? orderStatus;

  /// Giờ trả hẹn trên đơn, null khi việc tạo tay.
  final DateTime? checkOutAt;
}

/// [startable] là việc duy nhất để gửi khi bấm "Bắt đầu dọn"; null khi không có
/// việc nào hoặc phòng đang có người dọn.
typedef RoomWork = ({
  bool cleaning,
  String? cleanerName,
  CleaningTask? startable,
});

/// Gộp các việc hôm nay của một phòng, theo toWorkItems của web. Khác web: qua
/// giờ trả mà đơn chưa được bấm trả phòng vẫn bắt đầu dọn được.
RoomWork roomWorkOf(Iterable<CleaningTask> tasksOfRoom, DateTime now) {
  final items = _workItems(tasksOfRoom.toList());
  final active = [
    for (final item in items)
      if (_combined(item) == CleaningTaskStatus.inProgress) item,
  ];
  if (active.isNotEmpty) {
    final names = [
      for (final item in active)
        for (final task in item) task.assigneeName?.trim() ?? '',
    ];
    return (
      cleaning: true,
      cleanerName: names.where((name) => name.isNotEmpty).firstOrNull,
      startable: null,
    );
  }
  final candidates = [
    for (final item in items)
      if (_combined(item) == CleaningTaskStatus.pending &&
          !_waitingCheckout(item.first, now))
        for (final task in item)
          if (task.status == CleaningTaskStatus.pending) task,
  ];
  return (cleaning: false, cleanerName: null, startable: _pick(candidates));
}

/// Mỗi mục là một việc, hoặc Dọn trả kèm Dọn nhận kế tiếp. Xếp theo giờ.
List<List<CleaningTask>> _workItems(List<CleaningTask> all) {
  final tasks = [
    for (final task in all)
      if (task.status != CleaningTaskStatus.cancelled &&
          !_isOutdated(task, all))
        task,
  ];
  // List.sort không giữ thứ tự máy chủ khi bằng giờ
  mergeSort(tasks, compare: (a, b) => a.scheduledAt.compareTo(b.scheduledAt));
  final paired = <CleaningTask>{};
  final items = <List<CleaningTask>>[];
  for (final task in tasks) {
    if (task.type != CleaningTaskType.checkout) continue;
    final arrival = tasks
        .where(
          (other) =>
              other.type == CleaningTaskType.arrival &&
              !paired.contains(other) &&
              !other.scheduledAt.isBefore(task.scheduledAt),
        )
        .firstOrNull;
    if (arrival == null) continue;
    paired.addAll([task, arrival]);
    items.add([task, arrival]);
  }
  for (final task in tasks) {
    if (!paired.contains(task)) items.add([task]);
  }
  mergeSort(
    items,
    compare: (a, b) => a.first.scheduledAt.compareTo(b.first.scheduledAt),
  );
  return items;
}

/// Việc mà báo sạch không đóng: giữ lại thì lượt khách sau trả phòng, thẻ tự
/// hiện "Đang dọn" dù chưa ai tới.
bool _isOutdated(CleaningTask task, List<CleaningTask> all) =>
    switch (task.type) {
      CleaningTaskType.checkout => all.any(
        (other) =>
            other.type == CleaningTaskType.checkout &&
            other.orderStatus == 'COMPLETED' &&
            other.scheduledAt.isAfter(task.scheduledAt),
      ),
      CleaningTaskType.arrival => task.orderStatus != 'NEW',
      _ => false,
    };

/// Trạng thái chung của mục: theo việc chưa xong đầu tiên.
CleaningTaskStatus _combined(List<CleaningTask> item) => item
    .map((task) => task.status)
    .firstWhere(
      (status) => status != CleaningTaskStatus.done,
      orElse: () => CleaningTaskStatus.done,
    );

/// Khách của đơn còn ở. Qua giờ trả thì coi như đã đi, dù lễ tân chưa bấm.
bool _waitingCheckout(CleaningTask task, DateTime now) =>
    task.type == CleaningTaskType.checkout &&
    task.orderCode != null &&
    switch (task.orderStatus) {
      'COMPLETED' => false,
      // Giờ của việc có thể đã bị ghim, giờ trên đơn mới là giờ khách đi
      'NEW' || 'IN_STAY' => now.isBefore(task.checkOutAt ?? task.scheduledAt),
      _ => true,
    };

/// Ưu tiên việc mà báo sạch thường đóng. [tasks] xếp theo giờ.
CleaningTask? _pick(List<CleaningTask> tasks) {
  Iterable<CleaningTask> of(CleaningTaskType type) =>
      tasks.where((task) => task.type == type);
  // Đơn trong ngày chưa ai bấm nhận phòng: Dọn nhận đóng được khi báo sạch,
  // Dọn trả thì chưa
  bool hasArrival(CleaningTask checkout) =>
      checkout.orderStatus == 'NEW' &&
      of(CleaningTaskType.arrival)
          .any((arrival) => arrival.orderCode == checkout.orderCode);
  return of(CleaningTaskType.checkout)
          .where((task) => !hasArrival(task))
          .lastOrNull ??
      of(CleaningTaskType.arrival).firstOrNull ??
      of(CleaningTaskType.other).firstOrNull ??
      of(CleaningTaskType.inspect).firstOrNull ??
      of(CleaningTaskType.stayover).firstOrNull;
}
