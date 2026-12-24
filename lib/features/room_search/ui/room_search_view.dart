import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/room_search_repository.dart';
import 'quote_sheet.dart';
import 'room_search_controller.dart';
import 'room_search_form.dart';
import 'room_search_results.dart';
import 'room_suggestions.dart';

/// Nội dung màn Tìm phòng, không có Scaffold.
class RoomSearchPanel extends StatefulWidget {
  const RoomSearchPanel({
    super.key,
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    this.now = DateTime.now,
  });

  final RoomSearchRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final RoomSearchMemory memory;
  final DateTime Function() now;

  @override
  State<RoomSearchPanel> createState() => _RoomSearchPanelState();
}

class _RoomSearchPanelState extends State<RoomSearchPanel>
    with WidgetsBindingObserver {
  late RoomSearchController _controller;

  /// App đã bị che hẳn, trở lại thì phòng có thể đã có người đặt.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didUpdateWidget(RoomSearchPanel oldWidget) {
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

  void _open() => _controller = RoomSearchController(
    repository: widget.repository,
    schedules: widget.schedules,
    user: widget.user,
    memory: widget.memory,
    now: widget.now,
  )..open();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasHidden = true;
    } else if (state == AppLifecycleState.resumed && _wasHidden) {
      _wasHidden = false;
      _controller.loadNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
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
              title: 'Tài khoản của bạn chưa được tìm phòng',
            ),
          ),
        );
      }
      if (!c.showingResults) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _SearchForm(controller: c),
          ),
        );
      }
      final staleSince = c.staleSince;
      // Back của Android về phần nhập, không thoát app
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (_, _) => c.edit(),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (staleSince != null) StaleBanner(since: staleSince),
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
                          child: _Summary(controller: c),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        sliver: _results(c),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _results(RoomSearchController c) {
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
    final groups = c.groups;
    if (groups == null) {
      return const SliverToBoxAdapter(
        child: ListSkeleton(label: 'Đang tìm phòng trống'),
      );
    }
    if (groups.isEmpty) {
      return const SliverToBoxAdapter(
        child: StateMessage(
          icon: Icons.event_busy_outlined,
          title: 'Hết phòng trong khung giờ này',
          detail: 'Thử khung giờ khác hoặc cơ sở khác.',
        ),
      );
    }
    // Đang xem kết quả thì điều kiện luôn đủ
    final query = c.form.query!;
    final stayLength = formatStayLength(query.checkInAt, query.checkOutAt);
    // Tin báo giá có số tiền và tài khoản nhận
    final onQuote = c.canSeeMoney
        ? (int roomId, String roomCode) => unawaited(
            showQuoteSheet(
              context,
              repository: widget.repository,
              query: query,
              roomId: roomId,
              roomCode: roomCode,
            ),
          )
        : null;
    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 16),
          sliver: SliverToBoxAdapter(
            child: RoomSuggestions(
              repository: widget.repository,
              query: query,
              results: groups,
              showPrice: c.canSeeMoney,
              stayLength: stayLength,
              onQuote: onQuote,
            ),
          ),
        ),
        RoomResultsSliver(
          groups: groups,
          stayLength: stayLength,
          fullFacilities: c.fullFacilities,
          showPrice: c.canSeeMoney,
          onQuote: onQuote,
        ),
      ],
    );
  }
}

class _SearchForm extends StatelessWidget {
  const _SearchForm({required this.controller});

  final RoomSearchController controller;

  @override
  Widget build(BuildContext context) {
    final form = controller.form;
    final RoomSearchForm(:checkIn, :checkOut, :guests) = form;
    final day = checkIn == null ? controller.today : vietnamDateOf(checkIn);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StampField(
          label: 'Giờ nhận',
          value: checkIn,
          suggested: vietnamInstant(day, 14, 0),
          today: controller.today,
          error: controller.checkInError,
          onPicked: controller.setCheckIn,
        ),
        const SizedBox(height: 16),
        _StampField(
          label: 'Giờ trả',
          value: checkOut,
          suggested: vietnamInstant(day.add(const Duration(days: 1)), 12, 0),
          today: controller.today,
          error: controller.checkOutError,
          onPicked: controller.setCheckOut,
        ),
        if (checkIn != null && checkOut != null && form.rangeError == null) ...[
          const SizedBox(height: 8),
          Text(
            'Thời lượng: ${formatStayLength(checkIn, checkOut)}',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Text('Số khách', style: text.titleSmall)),
            IconButton(
              tooltip: 'Bớt khách',
              onPressed: guests <= RoomSearchForm.minGuests
                  ? null
                  : () => controller.setGuests(guests - 1),
              icon: const Icon(Icons.remove),
            ),
            Semantics(
              liveRegion: true,
              child: Text(
                '$guests',
                semanticsLabel: '$guests khách',
                style: text.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Thêm khách',
              onPressed: guests >= RoomSearchForm.maxGuests
                  ? null
                  : () => controller.setGuests(guests + 1),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (controller.showFacilityPicker) ...[
          const SizedBox(height: 8),
          FacilityButton(
            selectedId: form.facilityId,
            nameOf: controller.facilityName,
            activeFacilities: () => controller.activeFacilities,
            onSelected: controller.setFacility,
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: controller.search,
          icon: const Icon(Icons.search),
          label: const Text('Tìm phòng trống'),
        ),
      ],
    );
  }
}

/// Nút ngày giờ: bấm thì chọn ngày rồi chọn giờ. Bỏ dở bước nào cũng giữ
/// nguyên giá trị cũ.
class _StampField extends StatelessWidget {
  const _StampField({
    required this.label,
    required this.value,
    required this.suggested,
    required this.today,
    required this.error,
    required this.onPicked,
  });

  static final _firstDate = DateTime(2020);
  static final _lastDate = DateTime(2100, 12, 31);

  final String label;
  final DateTime? value;

  /// Giá trị mở sẵn trong bảng chọn khi chưa có [value].
  final DateTime suggested;
  final DateTime today;
  final String? error;
  final ValueChanged<DateTime> onPicked;

  Future<void> _pick(BuildContext context) async {
    // Hộp chọn ngày làm việc với ngày không có múi giờ
    DateTime plain(DateTime d) => DateTime(d.year, d.month, d.day);
    final initial = value ?? suggested;
    final date = await showDatePicker(
      context: context,
      helpText: '$label: chọn ngày',
      initialDate: plain(vietnamDateOf(initial)),
      currentDate: plain(today),
      firstDate: _firstDate,
      lastDate: _lastDate,
    );
    if (date == null || !context.mounted) return;
    final [hour, minute] = [
      for (final part in formatVietnamTime(initial).split(':')) int.parse(part),
    ];
    final time = await showTimePicker(
      context: context,
      helpText: '$label: chọn giờ',
      initialTime: TimeOfDay(hour: hour, minute: minute),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (time == null || !context.mounted) return;
    onPicked(vietnamInstant(date, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    final error = this.error;
    final stamp = value == null ? 'Chọn ngày và giờ' : formatStamp(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => _pick(context),
          style: error == null
              ? null
              : OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.error),
                ),
          icon: const Icon(Icons.schedule),
          label: Text(stamp, semanticsLabel: '$label: $stamp'),
        ),
        if (error != null) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(error, style: const TextStyle(color: AppColors.error)),
          ),
        ],
      ],
    );
  }
}

/// Điều kiện của kết quả đang hiện, và nút sửa.
class _Summary extends StatelessWidget {
  const _Summary({required this.controller});

  final RoomSearchController controller;

  @override
  Widget build(BuildContext context) {
    final form = controller.form;
    final query = form.query;
    if (query == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted);
    final facilityId = form.facilityId;
    final loadedAt = controller.loadedAt;
    final roomCount = [
      for (final g in controller.groups ?? const <RoomGroup>[]) ...g.rooms,
    ].length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(
              'Nhận ${formatStamp(query.checkInAt)}',
              style: text.titleSmall,
            ),
            Text(
              'Trả ${formatStamp(query.checkOutAt)}',
              style: text.titleSmall,
            ),
            Text(
              [
                formatStayLength(query.checkInAt, query.checkOutAt),
                '${query.guestCount} khách',
                if (facilityId != null) controller.facilityName(facilityId),
              ].join(' · '),
              style: muted,
            ),
            if (loadedAt != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  '$roomCount phòng trống lúc ${formatVietnamTime(loadedAt)}, '
                  'chưa giữ phòng',
                  style: muted,
                ),
              ),
            OutlinedButton.icon(
              onPressed: controller.edit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Đổi điều kiện'),
            ),
          ],
        ),
      ),
    );
  }
}
