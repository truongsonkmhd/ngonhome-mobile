import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/cleaning_task.dart';

import '../ui/housekeeping_test_support.dart';

const _done = CleaningTaskStatus.done;
const _inProgress = CleaningTaskStatus.inProgress;
const _cancelled = CleaningTaskStatus.cancelled;

CleaningTask _checkout(
  int hour, {
  CleaningTaskStatus status = CleaningTaskStatus.pending,
  String? orderStatus = 'COMPLETED',
  int? orderCode = 9001,
  String? name,
  DateTime? checkOutAt,
}) => task(
  '301',
  scheduledAt: at(hour),
  checkOutAt: checkOutAt,
  status: status,
  orderCode: orderCode,
  orderStatus: orderStatus,
  assigneeName: name,
);

CleaningTask _arrival(
  int hour, {
  CleaningTaskStatus status = CleaningTaskStatus.pending,
  String? orderStatus = 'NEW',
  int orderCode = 9002,
  String? name,
}) => task(
  '301',
  type: CleaningTaskType.arrival,
  scheduledAt: at(hour),
  status: status,
  orderCode: orderCode,
  orderStatus: orderStatus,
  assigneeName: name,
);

CleaningTask _of(
  CleaningTaskType type, {
  int hour = 9,
  CleaningTaskStatus status = CleaningTaskStatus.pending,
  String? name,
}) => task(
  '301',
  type: type,
  scheduledAt: at(hour),
  status: status,
  taskId: 5,
  orderCode: type == CleaningTaskType.stayover ? 9003 : null,
  orderStatus: type == CleaningTaskType.stayover ? 'IN_STAY' : null,
  assigneeName: name,
);

/// Trước mọi giờ trả trong file này.
final _early = at(6);

void main() {
  void expectIdle(
    List<CleaningTask> tasks,
    CleaningTask? startable, [
    DateTime? now,
  ]) {
    final work = roomWorkOf(tasks, now ?? _early);
    expect(work.cleaning, isFalse);
    expect(work.cleanerName, isNull);
    expect(work.startable, same(startable));
  }

  test('D2: không có việc, việc đã xong, đã huỷ: không bắt đầu được', () {
    expectIdle([], null);
    expectIdle([_checkout(12, status: _done)], null);
    expectIdle([_checkout(12, status: _cancelled)], null);
  });

  test('D2: chưa tới giờ trả mà đơn chưa trả phòng thì cả mục gộp không bắt đầu được', () {
    for (final orderStatus in ['NEW', 'IN_STAY', null]) {
      final waiting = _checkout(12, orderStatus: orderStatus);
      expectIdle([waiting], null);
      expectIdle([waiting, _arrival(14)], null);
    }
    // Dọn nhận trước giờ trả thì không gộp
    final early = _arrival(8);
    expectIdle([_checkout(12, orderStatus: 'IN_STAY'), early], early);
  });

  test('D2: qua giờ trả mà chưa bấm trả phòng thì bắt đầu Dọn trả được', () {
    for (final orderStatus in ['NEW', 'IN_STAY']) {
      final overdue = _checkout(12, orderStatus: orderStatus);
      expectIdle([overdue], null, at(11, 59));
      expectIdle([overdue], overdue, at(12));
      // Đã xếp khách kế tiếp: vẫn dọn cho lượt vừa đi
      expectIdle([overdue, _arrival(14)], overdue, at(13));
    }
    for (final orderStatus in ['CANCELLED', null]) {
      expectIdle([_checkout(12, orderStatus: orderStatus)], null, at(13));
    }
    final started = _checkout(12, orderStatus: 'IN_STAY', status: _inProgress);
    expect(roomWorkOf([started], at(13)).cleaning, isTrue);
  });

  test('D2: so với giờ trả trên đơn, không theo giờ của việc', () {
    // Đơn đã thêm giờ, giờ của việc còn ghim giờ cũ
    final extended = _checkout(12, orderStatus: 'IN_STAY', checkOutAt: at(15));
    expectIdle([extended], null, at(13));
    expectIdle([extended], extended, at(15));
    // Việc hẹn dọn muộn hơn giờ khách đi
    final later = _checkout(16, orderStatus: 'IN_STAY', checkOutAt: at(12));
    expectIdle([later], later, at(13));
  });

  test('D8: đơn trong ngày chưa nhận phòng vẫn đi bằng Dọn nhận', () {
    final arrival = _arrival(9, orderCode: 9001);
    final overdue = _checkout(12, orderStatus: 'NEW');
    expectIdle([arrival, overdue], arrival, at(13));
    // Dọn nhận đã xong rồi bẩn lại
    expectIdle(
      [_arrival(9, orderCode: 9001, status: _done), overdue],
      overdue,
      at(13),
    );
  });

  test('D2: việc Dọn trả tạo tay không chờ đơn nào', () {
    final manual = _checkout(12, orderCode: null, orderStatus: null);
    expectIdle([manual], manual);
  });

  test('D2: Dọn trả xong, còn Dọn nhận thì bắt đầu Dọn nhận', () {
    final arrival = _arrival(14);
    expectIdle([_checkout(12, status: _done), arrival], arrival);
  });

  test('D8: thứ tự Dọn trả, Dọn nhận, Phát sinh, Kiểm tra, Dọn lưu', () {
    final ordered = [
      _checkout(12),
      _arrival(14),
      _of(CleaningTaskType.other),
      _of(CleaningTaskType.inspect, hour: 8),
      _of(CleaningTaskType.stayover, hour: 7),
    ];
    for (var i = 0; i < ordered.length; i++) {
      final rest = ordered.sublist(i);
      expectIdle(rest, ordered[i]);
      expectIdle(rest.reversed.toList(), ordered[i]);
    }
    expectIdle([ordered[1], _arrival(16)], ordered[1]);
  });

  test('D7, D8: Dọn trả cũ không tính ở mọi trạng thái', () {
    final latest = _checkout(12);
    for (final status in CleaningTaskStatus.values) {
      expectIdle([_checkout(8, status: status), latest], latest);
    }
    // Lượt sau dù việc đã xong hay huỷ thì lượt trước vẫn là cũ
    for (final status in [_done, _cancelled]) {
      expectIdle([
        _checkout(8, status: _inProgress),
        _checkout(12, status: status),
      ], null);
    }
    // Lượt sau chưa trả phòng thì lượt trước vẫn là lượt mới nhất
    final current = _checkout(8);
    expectIdle([current, _checkout(12, orderStatus: 'IN_STAY')], current);
  });

  test('D8: Dọn nhận mà khách đã nhận phòng thì không tính', () {
    for (final orderStatus in ['IN_STAY', 'COMPLETED']) {
      expectIdle([_arrival(9, orderStatus: orderStatus)], null);
      expectIdle([
        _arrival(9, orderStatus: orderStatus, status: _inProgress),
      ], null);
    }
  });

  test('D1: có việc đang làm thì đang dọn, không còn việc để bắt đầu', () {
    final work = roomWorkOf([
      _of(CleaningTaskType.other, status: _inProgress),
      _checkout(12),
    ], _early);
    expect(work.cleaning, isTrue);
    expect(work.startable, isNull);
  });

  test('D1: mục gộp theo việc chưa xong đầu tiên', () {
    final checkout = _checkout(12);
    expectIdle([checkout, _arrival(14, status: _inProgress)], checkout);
    for (final status in [_inProgress, _done]) {
      final tasks = [
        _checkout(12, status: status),
        _arrival(14, status: _inProgress),
      ];
      expect(roomWorkOf(tasks, _early).cleaning, isTrue);
    }
  });

  test('D1: mỗi Dọn nhận chỉ gộp một lần, lấy lượt gần nhất', () {
    // 8h gộp 10h; 9h gộp 11h nên việc 11h đang làm không lộ ra
    final tasks = [
      _checkout(8, orderCode: null, orderStatus: null),
      _checkout(9, orderCode: null, orderStatus: null),
      _arrival(10, status: _inProgress),
      _arrival(11, status: _inProgress),
    ];
    expect(roomWorkOf(tasks, _early).cleaning, isFalse);
    expect(roomWorkOf(tasks.sublist(1), _early).cleaning, isTrue);
  });

  test('D9: tên người được giao của việc đang làm', () {
    String? nameOf(List<CleaningTask> tasks) =>
        roomWorkOf(tasks, _early).cleanerName;
    expect(nameOf([_checkout(12, status: _inProgress)]), isNull);
    expect(nameOf([_checkout(12, status: _inProgress, name: ' ')]), isNull);
    expect(
      nameOf([
        _checkout(12, status: _inProgress),
        _arrival(14, name: 'Hoa'),
        _of(CleaningTaskType.other, hour: 15, status: _inProgress, name: 'Mai'),
      ]),
      'Hoa',
    );
    expect(
      nameOf([
        _checkout(12, status: _inProgress, name: 'Lan'),
        _arrival(14, name: 'Hoa'),
      ]),
      'Lan',
    );
    // Tên ở việc chưa làm thì không lấy
    expect(
      nameOf([
        _of(CleaningTaskType.other, status: _inProgress),
        _of(CleaningTaskType.inspect, name: 'Mai'),
      ]),
      isNull,
    );
  });
}
