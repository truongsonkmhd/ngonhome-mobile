import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../data/checkout_schedule.dart';
import '../data/checkout_schedule_repository.dart';
import 'checkout_schedule_controller.dart';
import 'checkout_schedule_filter.dart';
import 'checkout_schedule_rows.dart';

/// Nội dung lịch out, không có Scaffold để gắn được vào màn khác thành thẻ.
/// Cần một [ScaffoldMessenger] ở trên để báo "Đã sao chép".
class CheckoutSchedulePanel extends StatefulWidget {
  const CheckoutSchedulePanel({
    super.key,
    required this.repository,
    required this.user,
    required this.memory,
    this.now = DateTime.now,
  });

  final CheckoutScheduleRepository repository;
  final CurrentUser user;
  final CheckoutScheduleFilterMemory memory;
  final DateTime Function() now;

  @override
  State<CheckoutSchedulePanel> createState() => _CheckoutSchedulePanelState();
}

class _CheckoutSchedulePanelState extends State<CheckoutSchedulePanel>
    with WidgetsBindingObserver {
  late CheckoutScheduleController _controller;

  /// App đã bị che hẳn, trở lại thì phải tải ngay.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didUpdateWidget(CheckoutSchedulePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.memory != oldWidget.memory) {
      _controller.dispose();
      _open();
    }
  }

  void _open() {
    _controller = CheckoutScheduleController(
      repository: widget.repository,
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

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      message = 'Đã sao chép';
    } catch (_) {
      message = 'Không sao chép được. Vui lòng thử lại.';
    }
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final c = _controller;
      if (!c.allowed) {
        return const Center(
          child: SingleChildScrollView(
            child: _StateMessage(
              icon: Icons.lock_outline,
              title: 'Tài khoản của bạn chưa được xem lịch out',
            ),
          ),
        );
      }
      final schedule = c.schedule;
      final staleSince = c.staleSince;
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) _StaleBanner(since: staleSince),
            Expanded(
              child: RefreshIndicator(
                onRefresh: c.refresh,
                child: CustomScrollView(
                  // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(child: _FilterBar(controller: c)),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: _content(c, schedule),
                    ),
                  ],
                ),
              ),
            ),
            if (schedule != null && schedule.rows.isNotEmpty)
              _Footer(
                roomCount: schedule.roomCount,
                onCopy: () => _copy(schedule.text),
              ),
          ],
        ),
      );
    },
  );

  Widget _content(CheckoutScheduleController c, CheckoutSchedule? schedule) {
    final error = c.error;
    if (error != null) {
      return SliverToBoxAdapter(
        child: _StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: c.retry,
            child: const Text('Thử lại'),
          ),
        ),
      );
    }
    if (schedule == null) return const SliverToBoxAdapter(child: _Skeleton());
    if (schedule.rows.isEmpty) {
      return const SliverToBoxAdapter(
        child: _StateMessage(
          icon: Icons.event_available_outlined,
          title: 'Không có phòng trả trong khung này',
          detail: 'Chọn ngày hoặc khung giờ khác.',
        ),
      );
    }
    return CheckoutRowsSliver(
      schedule: schedule,
      facilityName: c.facilityName,
      knownFacilityName: c.knownFacilityName,
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.controller});

  final CheckoutScheduleController controller;

  Future<void> _pickDate(BuildContext context) async {
    // Hộp chọn ngày làm việc với ngày không có múi giờ
    DateTime plain(DateTime d) => DateTime(d.year, d.month, d.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: plain(controller.date),
      currentDate: plain(controller.today),
      firstDate: plain(CheckoutScheduleController.firstDate),
      lastDate: plain(CheckoutScheduleController.lastDate),
    );
    if (picked == null || !context.mounted) return;
    controller.setDate(DateTime.utc(picked.year, picked.month, picked.day));
  }

  Future<void> _pickFacility(BuildContext context) async {
    final selected = controller.facilityId;
    // Bọc trong record để phân biệt "Tất cả" với đóng bảng mà không chọn
    final picked = await showModalBottomSheet<({int? id})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          for (final (id, name) in [
            (null, 'Tất cả cơ sở'),
            for (final f in controller.activeFacilities) (f.id, f.name),
          ])
            ListTile(
              title: Text(name),
              selected: id == selected,
              trailing: id == selected ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop((id: id)),
            ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    controller.setFacility(picked.id);
  }

  @override
  Widget build(BuildContext context) {
    final day = formatDateDisplay(controller.date);
    final date = controller.date == controller.today
        ? 'Hôm nay, $day'
        : controller.isOngoingNight
        ? 'Đêm đang trực, $day'
        : day;
    final facilityId = controller.facilityId;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Ngày trước',
                onPressed: () => controller.stepDay(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pickDate(context),
                  child: Text(
                    date,
                    semanticsLabel: '$date. Chọn ngày',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Ngày sau',
                onPressed: () => controller.stepDay(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _ChipGroup(
            label: 'Khung giờ',
            children: [
              for (final frame in checkoutFrames)
                ChoiceChip(
                  label: Text(frame.label),
                  selected: frame == controller.frame,
                  onSelected: (_) => controller.setFrame(frame),
                ),
            ],
          ),
          if (controller.canViewFull)
            _ChipGroup(
              label: 'Loại bản',
              children: [
                for (final (view, label) in const [
                  (CheckoutScheduleView.full, 'Bản đầy đủ'),
                  (CheckoutScheduleView.short, 'Bản rút gọn'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: view == controller.view,
                    onSelected: (_) => controller.setView(view),
                  ),
              ],
            ),
          if (controller.showFacilityPicker) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _pickFacility(context),
              icon: const Icon(Icons.apartment_outlined),
              label: Text(
                facilityId == null
                    ? 'Tất cả cơ sở'
                    : controller.facilityName(facilityId),
                semanticsLabel: facilityId == null
                    ? 'Tất cả cơ sở. Chọn cơ sở'
                    : '${controller.facilityName(facilityId)}. Chọn cơ sở',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChipGroup extends StatelessWidget {
  const _ChipGroup({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: Wrap(spacing: 8, runSpacing: 4, children: children),
  );
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.since});

  final DateTime since;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.warningBackground,
        border: Border(bottom: BorderSide(color: AppColors.warningBorder)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            const Icon(
              Icons.sync_problem_outlined,
              size: 20,
              color: AppColors.warningText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Chưa cập nhật được, dữ liệu lúc ${formatVietnamTime(since)}',
                style: const TextStyle(color: AppColors.warningText),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Footer extends StatelessWidget {
  const _Footer({required this.roomCount, required this.onCopy});

  final int roomCount;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: AppColors.surface,
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 4,
        children: [
          Text(
            'Tổng số phòng: $roomCount',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          FilledButton.icon(
            onPressed: onCopy,
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Sao chép văn bản'),
          ),
        ],
      ),
    ),
  );
}

class _StateMessage extends StatelessWidget {
  const _StateMessage({
    required this.icon,
    required this.title,
    this.detail,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final detail = this.detail;
    final action = this.action;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
      child: Column(
        children: [
          Icon(icon, size: 32, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              title,
              style: text.titleMedium,
              textAlign: TextAlign.center,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(
              detail,
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              textAlign: TextAlign.center,
            ),
          ],
          if (action != null) ...[const SizedBox(height: 16), action],
        ],
      ),
    );
  }
}

/// Khung chờ, đứng yên.
class _Skeleton extends StatelessWidget {
  const _Skeleton();

  static Widget _bar(double width) => Container(
    width: width,
    height: 14,
    decoration: BoxDecoration(
      color: AppColors.kim100,
      borderRadius: BorderRadius.circular(4),
    ),
  );

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Đang tải lịch out',
    container: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_bar(160), const SizedBox(height: 12), _bar(220)],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
