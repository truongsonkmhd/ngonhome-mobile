import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/cleaning_task.dart';
import '../data/food.dart';
import '../data/housekeeping_repository.dart';
import '../data/housekeeping_room.dart';
import 'food_dialog.dart';
import 'room_board_controller.dart';
import 'room_board_filter.dart';
import 'room_card.dart';
import 'status_dialog.dart';

/// Nội dung màn Dọn phòng, không có Scaffold. Cần một [ScaffoldMessenger] ở
/// trên để báo kết quả.
class RoomBoardPanel extends StatefulWidget {
  const RoomBoardPanel({
    super.key,
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    this.now = DateTime.now,
  });

  final HousekeepingRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final RoomBoardFilterMemory memory;
  final DateTime Function() now;

  @override
  State<RoomBoardPanel> createState() => _RoomBoardPanelState();
}

class _RoomBoardPanelState extends State<RoomBoardPanel>
    with WidgetsBindingObserver {
  late RoomBoardController _controller;

  /// App đã bị che hẳn, trở lại thì phải tải ngay.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didUpdateWidget(RoomBoardPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.schedules != oldWidget.schedules ||
        widget.memory != oldWidget.memory) {
      _controller.dispose();
      _open();
    }
  }

  void _open() {
    _controller = RoomBoardController(
      repository: widget.repository,
      schedules: widget.schedules,
      user: widget.user,
      memory: widget.memory,
      now: widget.now,
    );
    final state = WidgetsBinding.instance.lifecycleState;
    _wasHidden = _isHidden(state);
    if (!_wasHidden) _controller.loadNow();
    _controller.setAutoRefresh(
      state == null || state == AppLifecycleState.resumed,
    );
  }

  static bool _isHidden(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    AppLifecycleState.inactive || AppLifecycleState.resumed || null => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isHidden(state)) _wasHidden = true;
    final resumed = state == AppLifecycleState.resumed;
    _controller.setAutoRefresh(resumed);
    if (!resumed) return;
    if (_wasHidden) {
      _wasHidden = false;
      _controller.loadNow();
    } else if (_controller.isDue) {
      _controller.refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  /// Mở một hộp ghi cho [room] rồi báo kết quả. Mọi lần gửi trong hộp phải đi
  /// qua `write`.
  Future<void> _openDialog<T extends Object>(
    HousekeepingRoom room, {
    required Widget Function(
      String? facilityName,
      Future<T> Function(Future<T> Function() call) write,
    )
    builder,
    required String Function(T result) resultText,
  }) async {
    final facilityName = _controller.hasManyFacilities
        ? _controller.facilityName(room.facilityId)
        : null;
    var sent = false;
    Future<T> write(Future<T> Function() call) async {
      sent = true;
      try {
        return await call();
      } on ApiException catch (e) {
        // Màn sắp bị gỡ, không tải lại bằng phiên đã đổi
        if (e.code == 'SESSION_CHANGED') sent = false;
        rethrow;
      }
    }

    final result = await showDialog<T>(
      context: context,
      // Phiên kết thúc thì hộp mất theo Navigator của các màn sau đăng nhập
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) => builder(facilityName, write),
    );
    if (!mounted) return;
    if (sent) _controller.onStatusSent(room.roomId);
    if (result == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(resultText(result))));
  }

  Future<void> _report(RoomEntry entry) {
    final room = entry.room;
    final target = entry.needsCleaning
        ? HousekeepingStatus.clean
        : HousekeepingStatus.dirty;
    final repository = widget.repository;
    return _openDialog<HousekeepingResult>(
      room,
      builder: (facilityName, write) => StatusDialog(
        room: room,
        target: target,
        facilityName: facilityName,
        send: (idempotencyKey) => write(
          () => repository.setStatus(
            roomId: room.roomId,
            target: target,
            idempotencyKey: idempotencyKey,
          ),
        ),
      ),
      resultText: (result) => statusResultText(room.roomCode, result),
    );
  }

  Future<void> _start(HousekeepingRoom room, CleaningTask task) {
    final repository = widget.repository;
    return _openDialog<bool>(
      room,
      builder: (facilityName, write) => StartCleaningDialog(
        roomCode: room.roomCode,
        facilityName: facilityName,
        send: (idempotencyKey) => write(() async {
          await repository.startCleaning(task, idempotencyKey: idempotencyKey);
          return true;
        }),
      ),
      resultText: (_) => 'Đã bắt đầu dọn phòng ${room.roomCode}',
    );
  }

  Future<void> _reportFood(HousekeepingRoom room, String? current) {
    final repository = widget.repository;
    return _openDialog<FoodResult>(
      room,
      builder: (facilityName, write) => FoodDialog(
        roomCode: room.roomCode,
        facilityName: facilityName,
        current: current,
        loadItems: repository.foodItems,
        send: (note, idempotencyKey) => write(
          () => repository.reportFood(
            roomId: room.roomId,
            note: note,
            idempotencyKey: idempotencyKey,
          ),
        ),
      ),
      resultText: (result) => result.changed
          ? 'Đã ghi đồ ăn của khách ở phòng ${room.roomCode}'
          : 'Phòng ${room.roomCode} đã có đúng ghi chú này, không đổi gì',
    );
  }

  Future<void> _clearFood(HousekeepingRoom room, String note) {
    final repository = widget.repository;
    return _openDialog<FoodResult>(
      room,
      builder: (facilityName, write) => ClearFoodDialog(
        roomCode: room.roomCode,
        facilityName: facilityName,
        note: note,
        send: (idempotencyKey) => write(
          () => repository.clearFood(
            roomId: room.roomId,
            idempotencyKey: idempotencyKey,
          ),
        ),
      ),
      resultText: (result) => result.changed
          ? 'Đã xử lý đồ ăn ở phòng ${room.roomCode}'
          : 'Phòng ${room.roomCode} không còn ghi chú đồ ăn',
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final c = _controller;
      if (!c.allowed) {
        return const Center(
          child: SingleChildScrollView(
            child: StateMessage(
              icon: Icons.lock_outline,
              title:
                  'Tài khoản của bạn chưa được xem danh sách phòng. '
                  'Nhờ quản lý bật quyền Xem lịch out rút gọn.',
            ),
          ),
        );
      }
      final board = c.board;
      final staleSince = c.staleSince;
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) StaleBanner(since: staleSince),
            if (c.outsMissing)
              const WarningBanner(
                text:
                    'Chưa tải được giờ trả phòng. '
                    'Phòng khách vừa trả có thể chưa hiện Bẩn.',
              ),
            if (c.tasksMissing)
              const WarningBanner(
                text:
                    'Chưa tải được việc dọn. '
                    'Phòng đang có người dọn có thể vẫn hiện Bẩn.',
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: c.refresh,
                child: CustomScrollView(
                  // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: _FilterBar(controller: c, board: board),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: _content(c, board),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _content(RoomBoardController c, RoomBoard? board) {
    final error = c.error;
    if (error != null) {
      return SliverToBoxAdapter(
        child: StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: c.retry,
            child: const Text('Thử lại'),
          ),
        ),
      );
    }
    if (board == null) {
      return const SliverToBoxAdapter(
        child: ListSkeleton(label: 'Đang tải danh sách phòng'),
      );
    }
    // Trải thành một dãy: tiêu đề cơ sở rồi các phòng
    final items = <({RoomGroup group, RoomEntry? entry})>[
      for (final group in board.groups) ...[
        (group: group, entry: null),
        for (final entry in group.entries) (group: group, entry: entry),
      ],
    ];
    if (items.isEmpty) {
      return SliverToBoxAdapter(
        child: StateMessage(
          icon: Icons.meeting_room_outlined,
          title: c.chip.emptyText,
        ),
      );
    }
    return SliverList.builder(
      itemCount: items.length,
      itemBuilder: (context, i) {
        final (:group, :entry) = items[i];
        if (entry == null) {
          return Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: 8),
            child: _GroupHeader(
              name: c.facilityName(group.facilityId),
              group: group,
            ),
          );
        }
        final startable = entry.startable;
        final food = entry.food;
        return RoomCard(
          // Đổi thứ tự giữa lúc chạm thì lần chạm không rơi vào phòng khác
          key: ValueKey(entry.room.roomId),
          entry: entry,
          updating: c.isUpdating(entry.room.roomId),
          onStart: c.canMarkClean && startable != null
              ? () => _start(entry.room, startable)
              : null,
          onReport: (entry.needsCleaning ? c.canMarkClean : c.canMarkDirty)
              ? () => _report(entry)
              : null,
          onFood: c.canMarkClean ? () => _reportFood(entry.room, food) : null,
          onClearFood: c.canMarkClean && food != null
              ? () => _clearFood(entry.room, food)
              : null,
        );
      },
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.name, required this.group});

  final String name;
  final RoomGroup group;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Semantics(
        header: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: text.titleMedium),
            Text(
              '${group.total} phòng, ${group.dirty} bẩn',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.controller, required this.board});

  final RoomBoardController controller;
  final RoomBoard? board;

  @override
  Widget build(BuildContext context) {
    final board = this.board;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (controller.showFacilityPicker)
            FacilityButton(
              selectedId: controller.facilityId,
              nameOf: controller.facilityName,
              activeFacilities: () => controller.activeFacilities,
              onSelected: controller.setFacility,
            ),
          ChipGroup(
            label: 'Lọc phòng',
            children: [
              for (final chip in RoomChip.values)
                ChoiceChip(
                  label: Text(
                    board == null
                        ? chip.label
                        : '${chip.label} (${board.countOf(chip)})',
                  ),
                  selected: chip == controller.chip,
                  onSelected: (_) => controller.setChip(chip),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
