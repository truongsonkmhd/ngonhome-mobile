import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/housekeeping_repository.dart';
import '../data/housekeeping_room.dart';
import '../data/room_state.dart';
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

  Future<void> _report(RoomEntry entry) async {
    final room = entry.room;
    final target = entry.state == RoomState.dirty
        ? HousekeepingStatus.clean
        : HousekeepingStatus.dirty;
    final facilityName = _controller.hasManyFacilities
        ? _controller.facilityName(room.facilityId)
        : null;
    final repository = widget.repository;
    var sent = false;
    final result = await showDialog<HousekeepingResult>(
      context: context,
      // Phiên kết thúc thì hộp mất theo Navigator của các màn sau đăng nhập
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) => StatusDialog(
        room: room,
        target: target,
        facilityName: facilityName,
        send: (idempotencyKey) async {
          sent = true;
          try {
            return await repository.setStatus(
              roomId: room.roomId,
              target: target,
              idempotencyKey: idempotencyKey,
            );
          } on ApiException catch (e) {
            // Màn sắp bị gỡ, không tải lại bằng phiên đã đổi
            if (e.code == 'SESSION_CHANGED') sent = false;
            rethrow;
          }
        },
      ),
    );
    if (!mounted) return;
    if (sent) _controller.onStatusSent(room.roomId);
    if (result == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(statusResultText(room.roomCode, result))),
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
        return RoomCard(
          // Đổi thứ tự giữa lúc chạm thì lần chạm không rơi vào phòng khác
          key: ValueKey(entry.room.roomId),
          entry: entry,
          showButton: entry.state == RoomState.dirty
              ? c.canMarkClean
              : c.canMarkDirty,
          updating: c.isUpdating(entry.room.roomId),
          onReport: () => _report(entry),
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
