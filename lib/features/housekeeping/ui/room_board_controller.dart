import '../../../core/api/api_error.dart';
import '../../../core/auto_refresh_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/cleaning_task.dart';
import '../data/housekeeping_repository.dart';
import '../data/housekeeping_room.dart';
import '../data/room_state.dart';
import 'room_board_filter.dart';

/// Một phòng cùng trạng thái đã tính.
class RoomEntry {
  const RoomEntry({
    required this.room,
    required this.state,
    required this.reason,
    this.startable,
  });

  factory RoomEntry.of(
    HousekeepingRoom room,
    List<CheckoutScheduleRow> rows,
    Iterable<CleaningTask> tasks,
    DateTime now, {
    bool canStart = true,
  }) {
    final out = roomOutOf(room, rows, now);
    final work = roomWorkOf(tasks, now);
    final state = roomStateOf(room, out, cleaning: work.cleaning);
    final cleanerName = work.cleanerName;
    return RoomEntry(
      room: room,
      state: state,
      startable: canStart && state == RoomState.dirty ? work.startable : null,
      reason: switch (state) {
        // Khách trả sớm thì giờ trả còn phía trước, không ghi là đã tới giờ
        RoomState.dirty when out != null && !out.at.isAfter(now) =>
          'Đã tới giờ out ${formatVietnamTime(out.at)}, chờ dọn',
        RoomState.dirty => 'Chờ dọn',
        RoomState.cleaning =>
          cleanerName == null ? 'Đang dọn phòng' : '$cleanerName đang dọn',
        RoomState.soon =>
          'Khách out sau ${out!.minutes} phút (${formatVietnamTime(out.at)})',
        RoomState.occupied => 'Khách đang ở',
        RoomState.clean => 'Sẵn sàng đón khách',
      },
    );
  }

  final HousekeepingRoom room;
  final RoomState state;

  /// Dòng lý do trên thẻ.
  final String reason;

  /// Việc để gửi khi bấm "Bắt đầu dọn", null thì không có nút.
  final CleaningTask? startable;

  /// Bẩn, kể cả khi đang có người dọn: báo sạch được, không báo bẩn.
  bool get needsCleaning =>
      state == RoomState.dirty || state == RoomState.cleaning;

  /// Ghi chú đồ ăn, null khi không có.
  String? get food {
    final note = room.foodNote?.trim();
    return note == null || note.isEmpty ? null : note;
  }

  bool matches(RoomChip chip) => switch (chip) {
    RoomChip.all => true,
    RoomChip.dirty => state == RoomState.dirty,
    RoomChip.soon => state == RoomState.soon,
    RoomChip.cleaning => state == RoomState.cleaning,
    RoomChip.clean => state == RoomState.clean,
    RoomChip.food => food != null,
  };
}

/// Các phòng của một cơ sở. [total] và [dirty] tính cả cơ sở, không theo chip;
/// [dirty] không tính phòng đang dọn.
typedef RoomGroup = ({
  int facilityId,
  int total,
  int dirty,
  List<RoomEntry> entries,
});

/// Số đếm và danh sách, cùng tính từ một danh sách phòng tại một thời điểm.
class RoomBoard {
  RoomBoard._(this._all, this._chip);

  final List<RoomEntry> _all;
  final RoomChip _chip;

  int countOf(RoomChip chip) => _all.where((e) => e.matches(chip)).length;

  /// Theo thứ tự cơ sở của máy chủ, bỏ cơ sở không có phòng khớp chip.
  List<RoomGroup> get groups {
    final byFacility = <int, List<RoomEntry>>{};
    for (final entry in _all) {
      byFacility.putIfAbsent(entry.room.facilityId, () => []).add(entry);
    }
    return [
      for (final MapEntry(key: id, value: list) in byFacility.entries)
        if (list.any((e) => e.matches(_chip)))
          (
            facilityId: id,
            total: list.length,
            dirty: list.where((e) => e.state == RoomState.dirty).length,
            // List.sort không giữ thứ tự máy chủ khi bằng nhau
            entries: [
              for (final state in RoomState.values)
                for (final entry in list)
                  if (entry.state == state && entry.matches(_chip)) entry,
            ],
          ),
    ];
  }
}

/// Điều kiện của một lần tải.
typedef RoomBoardQuery = ({DateTime date, int? facilityId});

/// Kết quả một lần tải. Thiếu giờ trả hay việc dọn vẫn dùng được.
typedef RoomBoardData = ({
  List<HousekeepingRoom> rooms,
  CheckoutSchedule? schedule,
  List<CleaningTask>? tasks,
});

/// Tải và giữ danh sách phòng cùng giờ trả, việc dọn hôm nay.
class RoomBoardController
    extends AutoRefreshController<RoomBoardQuery, RoomBoardData> {
  RoomBoardController({
    required this._repository,
    required this._schedules,
    required this._user,
    required this._memory,
    super.now = DateTime.now,
  }) {
    _filter = _memory.read(_user.id) ?? const RoomBoardFilter();
  }

  static const refreshInterval = AutoRefreshController.refreshInterval;

  final HousekeepingRepository _repository;
  final CheckoutScheduleRepository _schedules;
  final CurrentUser _user;
  final RoomBoardFilterMemory _memory;

  late RoomBoardFilter _filter;

  /// Đã bỏ phòng khoá.
  List<HousekeepingRoom>? _rooms;
  ({DateTime date, List<CheckoutScheduleRow> rows})? _outs;
  bool _outsFailed = false;
  ({DateTime date, List<CleaningTask> items})? _tasks;
  bool _tasksFailed = false;

  /// Phòng đã gửi lệnh ghi, chờ một lần tải bắt đầu sau đó.
  final Set<int> _updating = {};

  @override
  bool get allowed =>
      _user.permissions.contains('checkout_schedule.view_short');

  bool get canMarkClean =>
      _user.permissions.contains('housekeeping.mark_clean');

  /// Máy chủ đòi cả hai quyền.
  bool get canMarkDirty =>
      canMarkClean && _user.permissions.contains('housekeeping.mark_dirty');

  RoomChip get chip => _filter.chip;
  @override
  int? get facilityId => _filter.facilityId;

  /// Tính lại theo giờ ở mỗi lần gọi; null khi chưa có dữ liệu.
  RoomBoard? get board {
    final rooms = _rooms;
    if (rooms == null) return null;
    final now = this.now();
    final rows = _outsOn(now) ?? const <CheckoutScheduleRow>[];
    final tasks = <int, List<CleaningTask>>{};
    for (final task in _tasksOn(now) ?? const <CleaningTask>[]) {
      tasks.putIfAbsent(task.roomId, () => []).add(task);
    }
    return RoomBoard._([
      for (final room in rooms)
        RoomEntry.of(
          room,
          rows,
          tasks[room.roomId] ?? const [],
          now,
          // Việc của lần tải trước có thể mang phiên bản cũ
          canStart: !_tasksFailed,
        ),
    ], _filter.chip);
  }

  /// Giờ trả của ngày khác thì không dùng.
  List<CheckoutScheduleRow>? _outsOn(DateTime now) {
    final outs = _outs;
    return outs != null && outs.date == vietnamToday(now) ? outs.rows : null;
  }

  /// Đang hiện phòng mà thiếu giờ trả mới. Vừa sang ngày, lần tải đầu chưa xong
  /// thì chưa tính là thiếu.
  bool get outsMissing =>
      _rooms != null && (_outsFailed || (!loading && _outsOn(now()) == null));

  /// Việc dọn của ngày khác thì không dùng.
  List<CleaningTask>? _tasksOn(DateTime now) {
    final tasks = _tasks;
    return tasks != null && tasks.date == vietnamToday(now)
        ? tasks.items
        : null;
  }

  /// Như [outsMissing], với việc dọn.
  bool get tasksMissing =>
      _rooms != null && (_tasksFailed || (!loading && _tasksOn(now()) == null));

  bool isUpdating(int roomId) => _updating.contains(roomId);

  /// Đúng cả khi chưa tải được tên cơ sở.
  bool get hasManyFacilities =>
      showFacilityPicker ||
      {...?_rooms?.map((room) => room.facilityId)}.length > 1;

  void setChip(RoomChip chip) {
    if (chip == _filter.chip) return;
    _saveFilter(RoomBoardFilter(chip: chip, facilityId: _filter.facilityId));
    notifyListeners();
  }

  @override
  void setFacility(int? id) {
    if (id == _filter.facilityId) return;
    _saveFilter(RoomBoardFilter(chip: _filter.chip, facilityId: id));
    reset();
    load();
  }

  void _saveFilter(RoomBoardFilter filter) {
    _filter = filter;
    _memory.save(_user.id, filter);
  }

  /// Đã gửi lệnh ghi cho phòng này, dù kết quả ra sao: khoá nút của phòng và
  /// tải mới. Lần tải đang chạy có thể đã đọc trước khi ghi nên bị bỏ.
  void onStatusSent(int roomId) {
    if (disposed) return;
    _updating.add(roomId);
    load();
  }

  /// Lần tải trước còn treo thì trạng thái vẫn phải theo giờ.
  @override
  void onTick() => notifyListeners();

  @override
  RoomBoardQuery resolveQuery() =>
      (date: vietnamToday(now()), facilityId: _filter.facilityId);

  static Future<({T? value, Object? error})> _attempt<T extends Object>(
    Future<T> call,
  ) async {
    try {
      return (value: await call, error: null);
    } catch (e) {
      return (value: null, error: e);
    }
  }

  static bool _isSessionChanged(Object? error) =>
      error is ApiException && error.code == 'SESSION_CHANGED';

  /// Việc của lần tải trước, giữ tạm khi lần này lỗi. Phòng đã đổi trạng thái
  /// thì bỏ: có thể đã có người báo sạch, giữ lại là "Đang dọn" giả.
  List<CleaningTask> _stillValid(
    List<CleaningTask> tasks,
    List<HousekeepingRoom> loaded,
  ) {
    final before = {for (final r in _rooms ?? loaded) r.roomId: r.changedAt};
    final same = {
      for (final r in loaded)
        if (before[r.roomId] == r.changedAt) r.roomId,
    };
    return [
      for (final task in tasks)
        if (same.contains(task.roomId)) task,
    ];
  }

  @override
  Future<RoomBoardData> fetch(RoomBoardQuery query) async {
    final (rooms, outs, tasks) = await (
      _attempt(_repository.rooms(facilityId: query.facilityId)),
      _attempt(
        _schedules.get(
          CheckoutScheduleQuery(
            date: query.date,
            fromTime: '00:00',
            toTime: '23:59',
            view: CheckoutScheduleView.short,
            facilityId: query.facilityId,
          ),
        ),
      ),
      _attempt(
        _repository.cleaningTasks(
          date: query.date,
          facilityId: query.facilityId,
        ),
      ),
    ).wait;

    for (final error in [rooms.error, outs.error, tasks.error]) {
      if (_isSessionChanged(error)) throw error!;
    }
    final loaded = rooms.value;
    if (loaded == null) throw rooms.error!;
    return (rooms: loaded, schedule: outs.value, tasks: tasks.value);
  }

  @override
  Future<List<Facility>> fetchFacilities() => _schedules.facilities();

  @override
  bool get hasData => _rooms != null;

  @override
  void setData(RoomBoardQuery query, RoomBoardData result) {
    final (:rooms, :schedule, :tasks) = result;
    final previous = _tasks;
    if (tasks == null && previous != null) {
      _tasks = (date: previous.date, items: _stillValid(previous.items, rooms));
    }
    _rooms = [
      for (final room in rooms)
        if (!room.salesSuspended) room,
    ];
    _outsFailed = schedule == null;
    if (schedule != null) _outs = (date: query.date, rows: schedule.rows);
    _tasksFailed = tasks == null;
    if (tasks != null) _tasks = (date: query.date, items: tasks);
    _updating.clear();
  }

  @override
  void clearData() {
    _rooms = null;
    _outs = null;
    _outsFailed = false;
    _tasks = null;
    _tasksFailed = false;
  }
}
