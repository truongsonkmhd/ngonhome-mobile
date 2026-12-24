import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/api/api_error.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/date_stepper.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/room_calendar.dart';
import '../data/room_calendar_repository.dart';
import 'day_plan.dart';
import 'room_calendar_controller.dart';
import 'room_day_card.dart';
import 'room_lock_dialogs.dart';

const _permissionsChangedText =
    'Quyền của bạn vừa thay đổi. Xem lại lịch rồi bấm lại.';

/// Màn Lịch phòng một ngày, tự tải lại mỗi 30 giây.
class RoomCalendarPage extends StatelessWidget {
  const RoomCalendarPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.now = DateTime.now,
    required this.onOpenOrder,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final RoomCalendarRepository repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final RoomCalendarMemory memory;
  final DateTime Function() now;

  /// Null khi người xem không được mở chi tiết đơn.
  final void Function(BuildContext context, int code)? onOpenOrder;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Lịch phòng',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => _CalendarPanel(
      session: session,
      repository: repository,
      schedules: schedules,
      user: user,
      memory: memory,
      now: now,
      onOpenOrder: onOpenOrder,
    ),
  );
}

class _CalendarPanel extends StatefulWidget {
  const _CalendarPanel({
    required this.session,
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    required this.now,
    required this.onOpenOrder,
  });

  final SessionController session;
  final RoomCalendarRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final RoomCalendarMemory memory;
  final DateTime Function() now;
  final void Function(BuildContext context, int code)? onOpenOrder;

  @override
  State<_CalendarPanel> createState() => _CalendarPanelState();
}

class _CalendarPanelState extends State<_CalendarPanel>
    with WidgetsBindingObserver, AutoRefreshBinding, WriteDialogHost {
  late RoomCalendarController _controller;

  /// Từ lúc bấm nút khoá, mở khoá tới khi xong hẳn.
  bool _busy = false;

  /// Nội dung khoá đang sửa dở mà chưa mở lại được hộp.
  ({int roomId, DateTime date, LockDraft draft})? _unfinished;

  @override
  RoomCalendarController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_CalendarPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.memory != oldWidget.memory) {
      _controller.dispose();
      _open();
      closeWriteDialogAfterFrame();
    }
  }

  void _open() {
    _controller = RoomCalendarController(
      repository: widget.repository,
      fetchFacilities: widget.schedules.facilities,
      user: widget.user,
      memory: widget.memory,
      now: widget.now,
    );
    startLive();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void onLateWrite() => _controller.loadNow();

  /// Lệnh của chính màn này thì đã tự tải lại rồi mới báo.
  @override
  void onOrderWritten() {
    if (!_busy) super.onOrderWritten();
  }

  /// [important] là câu người dùng phải làm gì đó, để lâu hơn.
  void _say(String text, {bool important = false}) =>
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            duration: Duration(seconds: important ? 10 : 4),
          ),
        );

  Future<void> _start(Future<void> Function() run) async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    setState(() => _busy = true);
    try {
      await run();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Đọc lại quyền và lịch ngay trước khi mở hộp. False thì đã nói lý do.
  Future<bool> _refreshFor(RoomCalendarController c) async {
    final (date, facilityId) = (c.date, c.facilityId);
    final Set<String> permissions;
    try {
      permissions = await widget.session.reloadPermissions();
    } catch (e) {
      if (mounted) _sayNotLoaded(errorMessage(e));
      return false;
    }
    if (!mounted) return false;
    if (c != _controller || !setEquals(permissions, widget.user.permissions)) {
      _say(_permissionsChangedText);
      return false;
    }
    final fresh = await c.loadFresh();
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return false;
    if (c != _controller) {
      _say(_permissionsChangedText);
      return false;
    }
    // Bấm đổi lúc đang tải, hoặc vừa qua nửa đêm
    if (c.date != date || c.facilityId != facilityId) {
      _say('Lịch vừa chuyển sang ngày hoặc cơ sở khác. Xem lại rồi bấm lại.');
      return false;
    }
    if (!fresh) _sayNotLoaded(c.lastError);
    return fresh;
  }

  void _sayNotLoaded(String? reason) =>
      _say('Chưa tải lại được lịch. ${reason ?? ''}'.trimRight());

  Future<void> _lock(int roomId) async {
    final c = _controller;
    final unfinished = _unfinished;
    var draft = unfinished?.roomId == roomId ? unfinished?.draft : null;
    var draftDate = unfinished?.date;
    while (true) {
      if (!await _refreshFor(c)) return;
      final day = [
        for (final f in c.plan ?? const <FacilityDay>[])
          for (final r in f.rooms)
            if (r.room.id == roomId && !r.room.salesSuspended) r,
      ].firstOrNull;
      if (day == null) return _say('Phòng vừa thay đổi. Xem lại lịch.');
      if (draft == null || draftDate != c.date) {
        // Sang ngày khác thì gợi ý lại giờ, chỉ giữ loại và ghi chú
        draft = LockDraft.suggest(day, widget.now())
          ..kind = draft?.kind ?? RoomLockKind.maintenance
          ..note = draft?.note ?? '';
      }
      draftDate = c.date;
      final form = draft;
      _unfinished = null;
      final room = day.room;
      var again = false;
      final (:reply, :sent, :uncertain) = await openWriteDialog<RoomLock>(
        (write) => LockRoomDialog(
          room: room,
          facilityName: c.facilityName(room.facilityId),
          guestStillIn: day.slots.whereType<FreeSlot>().any(
            (s) => s.guestStillIn,
          ),
          checkOuts: [
            for (final s in day.slots.whereType<OrderSlot>())
              s.order.checkOutAt,
            for (final o in day.previous) o.checkOutAt,
          ],
          draft: form,
          now: widget.now,
          onEditAgain: () => again = true,
          send: (key) => write(
            () => widget.repository.lock(
              roomId: room.id,
              startsAt: form.start!,
              endsAt: form.end!,
              kind: form.kind,
              note: form.note.trim(),
              idempotencyKey: key,
            ),
          ),
        ),
      );
      if (again && mounted && c == _controller) {
        draftDate = c.date;
        _unfinished = (roomId: roomId, date: c.date, draft: form);
        continue;
      }
      return _finish(
        c,
        action: 'khoá phòng ${room.code}',
        sent: sent,
        uncertain: uncertain,
        done: reply == null
            ? null
            : (calendar) {
                // Gửi lại cùng khoá thì máy chủ trả kết quả cũ, trong lúc đó
                // người khác có thể đã mở khoá
                final gone =
                    calendar.rooms.any((r) => r.id == reply.roomId) &&
                    reply.startsAt.isBefore(calendar.to) &&
                    reply.endsAt.isAfter(calendar.from) &&
                    !calendar.locks.any((l) => l.id == reply.id);
                return (
                  text: gone
                      ? 'Máy chủ đã nhận lệnh khoá phòng ${room.code}, nhưng '
                            'khoá vừa được người khác mở.'
                      : 'Đã khoá phòng ${room.code} từ '
                            '${formatVietnamDateTime(reply.startsAt)} đến '
                            '${formatVietnamDateTime(reply.endsAt)}',
                  important: gone,
                );
              },
      );
    }
  }

  Future<void> _unlock(CalendarRoom room, int lockId) async {
    final c = _controller;
    if (!await _refreshFor(c)) return;
    final lock = c.calendar?.locks.where((l) => l.id == lockId).firstOrNull;
    if (lock == null) return _say('Khoá này vừa được mở. Xem lại lịch.');
    final (:reply, :sent, :uncertain) = await openWriteDialog<bool>(
      (write) => UnlockRoomDialog(
        lock: lock,
        roomCode: room.code,
        facilityName: c.facilityName(room.facilityId),
        send: (key) => write(() async {
          await widget.repository.unlock(lockId, idempotencyKey: key);
          return true;
        }),
      ),
    );
    await _finish(
      c,
      action: 'mở khoá phòng ${room.code}',
      sent: sent,
      uncertain: uncertain,
      done: reply == null
          ? null
          : (_) => (text: 'Đã mở khoá phòng ${room.code}', important: false),
    );
  }

  /// Tải lại rồi mới báo. [done] null khi máy chủ chưa nhận.
  Future<void> _finish(
    RoomCalendarController c, {
    required String action,
    required bool sent,
    required bool uncertain,
    required ({String text, bool important}) Function(RoomCalendar calendar)?
    done,
  }) async {
    if (!mounted) return;
    if (c != _controller) {
      return _say(
        uncertain || done != null
            ? 'Quyền của bạn vừa thay đổi. Lệnh $action có thể đã được ghi, '
                  'xem lại lịch.'
            : _permissionsChangedText,
        important: true,
      );
    }
    if (!sent) return;
    orderWrites.changed();
    final fresh = await c.loadFresh();
    if (!mounted) return;
    final calendar = fresh ? c.calendar : null;
    if (done != null) {
      if (calendar == null) {
        _say(
          'Máy chủ đã nhận lệnh $action. Chưa tải lại được lịch, kéo '
          'xuống để tải lại.',
          important: true,
        );
      } else {
        final (:text, :important) = done(calendar);
        _say(text, important: important);
      }
    } else if (uncertain) {
      _say(
        'Lệnh $action có thể đã được ghi. Xem lại lịch trước khi làm lại.',
        important: true,
      );
    }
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
              title: 'Tài khoản của bạn chưa được xem lịch phòng',
            ),
          ),
        );
      }
      final plan = c.plan;
      final rows = plan == null ? const <Widget>[] : _rows(context, c, plan);
      final staleSince = c.staleSince;
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) StaleBanner(since: staleSince),
            // Ghim trên cùng: lọc này là để tìm phòng bán ngay
            if (c.show == RoomDayFilter.freeAllDay && c.date == c.today)
              const WarningBanner(
                text:
                    'Có thể còn khách ở quá giờ từ hôm trước mà lịch không '
                    'hiện. Hỏi lại trước khi giao phòng.',
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: c.refresh,
                child: CustomScrollView(
                  // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(16),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            _filters(c, plan),
                            ..._state(c, plan, rows),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) => rows[i],
                      ),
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

  static Widget _filters(RoomCalendarController c, List<FacilityDay>? plan) {
    int countOf(RoomDayFilter filter) => [
      for (final f in plan ?? const <FacilityDay>[])
        ...f.rooms.where(filter.matches),
    ].length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        DateStepper(
          date: c.date,
          today: c.today,
          firstDate: RoomCalendarController.firstDate,
          lastDate: RoomCalendarController.lastDate,
          onChanged: c.setDate,
        ),
        if (c.showFacilityPicker)
          FacilityButton(
            selectedId: c.facilityId,
            nameOf: c.facilityName,
            activeFacilities: () => c.activeFacilities,
            onSelected: c.setFacility,
          ),
        ChipGroup(
          label: 'Hiện phòng',
          children: [
            for (final filter in RoomDayFilter.values)
              ChoiceChip(
                label: Text(
                  plan == null
                      ? filter.label
                      : '${filter.label} (${countOf(filter)})',
                ),
                selected: filter == c.show,
                onSelected: (_) => c.setShow(filter),
              ),
          ],
        ),
      ],
    );
  }

  /// Phần giữa bộ lọc và danh sách phòng.
  static List<Widget> _state(
    RoomCalendarController c,
    List<FacilityDay>? plan,
    List<Widget> rows,
  ) {
    final error = c.error;
    if (error != null) {
      return [
        StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: c.retry,
            child: const Text('Thử lại'),
          ),
        ),
      ];
    }
    final loadedAt = c.loadedAt;
    if (plan == null || loadedAt == null) {
      return const [ListSkeleton(label: 'Đang tải lịch phòng')];
    }
    if (rows.isEmpty) {
      return [
        StateMessage(
          icon: Icons.meeting_room_outlined,
          title: plan.isEmpty ? 'Chưa có phòng nào' : 'Không có phòng khớp',
          detail: plan.isEmpty ? null : 'Chọn "Tất cả" để xem mọi phòng.',
        ),
      ];
    }
    return [
      MutedText(
        'Cập nhật lúc ${formatVietnamTime(loadedAt)}, tự tải lại mỗi 30 giây',
      ),
      const MutedText(
        'Khoảng trống chưa trừ giờ dọn sau khách. Khách ở quá giờ trả từ hôm '
        'trước không hiện ở đây.',
      ),
    ];
  }

  List<Widget> _rows(
    BuildContext context,
    RoomCalendarController c,
    List<FacilityDay> plan,
  ) {
    final (:from, :to) = c.period!;
    final open = widget.onOpenOrder;
    final canLock = widget.user.permissions.contains('booking.create');
    final now = widget.now();
    final onOpen = open == null ? null : (int code) => open(context, code);
    final codes = {
      for (final f in plan)
        for (final r in f.rooms) r.room.id: r.room.code,
    };
    final rows = <Widget>[];
    for (final facility in plan) {
      final all = c.show == RoomDayFilter.all;
      final rooms = facility.rooms.where(c.show.matches).toList();
      final loose = <(String, List<CalendarOrder>)>[
        if (all && facility.unassigned.isNotEmpty)
          ('Phòng chưa xếp', facility.unassigned),
        if (all && facility.elsewhere.isNotEmpty)
          ('Đơn ở phòng không có trên lịch', facility.elsewhere),
      ];
      if (rooms.isEmpty && loose.isEmpty) continue;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              c.facilityName(facility.facilityId),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      );
      for (final (title, orders) in loose) {
        rows.add(
          LooseOrdersCard(
            title: title,
            orders: orders,
            from: from,
            to: to,
            lastRoomOf: (o) => o.unassigned ? codes[o.roomId] : null,
            onOpen: onOpen,
          ),
        );
      }
      for (final day in rooms) {
        rows.add(
          RoomDayCard(
            key: ValueKey(day.room.id),
            day: day,
            from: from,
            to: to,
            onOpen: onOpen,
            busy: _busy,
            // Ngày đã qua thì chỉ xem
            onLock: canLock && !day.room.salesSuspended && to.isAfter(now)
                ? () => _start(() => _lock(day.room.id))
                : null,
            onUnlock: canLock && to.isAfter(now)
                ? (lock) => lock.endsAt.isAfter(now)
                      ? () => _start(() => _unlock(day.room, lock.id))
                      : null
                : null,
          ),
        );
      }
    }
    return rows;
  }
}
