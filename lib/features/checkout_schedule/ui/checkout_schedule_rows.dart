import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../data/checkout_schedule.dart';

/// Tình trạng tiền: nghìn đồng, bỏ phần lẻ, giống moneyShort của web.
String moneyShort(int balance) {
  if (balance == 0) return 'đã TT';
  final k = (balance.abs() ~/ 1000).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return balance > 0 ? 'còn $k k' : 'phải hoàn $k k';
}

/// Nhãn khách sau; null thì không hiện.
String? nextGuestLabel(CheckoutScheduleRow row) {
  final next = row.nextCheckInAt;
  if (next == null) return row.urgent ? 'DỌN GẤP' : null;
  final text = 'khách sau vào ${formatVietnamTime(next)}';
  return row.urgent ? 'DỌN GẤP, $text' : text;
}

String _statusLabel(CheckoutRowStatus status) => switch (status) {
  CheckoutRowStatus.checkedOut => 'Đã trả phòng',
  CheckoutRowStatus.overdue => 'Quá giờ chưa trả',
  CheckoutRowStatus.pending => 'Chưa tới giờ',
};

/// Danh sách phòng, dựng lười, theo bản mà máy chủ trả.
class CheckoutRowsSliver extends StatelessWidget {
  const CheckoutRowsSliver({
    super.key,
    required this.schedule,
    required this.facilityName,
    required this.knownFacilityName,
  });

  final CheckoutSchedule schedule;

  /// Tiêu đề nhóm của bản rút gọn, luôn có chữ.
  final String Function(int facilityId) facilityName;

  /// Tên ghi trên thẻ bản đầy đủ; null thì thẻ không hiện.
  final String? Function(int facilityId) knownFacilityName;

  @override
  Widget build(BuildContext context) {
    final rows = schedule.rows;
    if (schedule.view == CheckoutScheduleView.full) {
      return SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (_, i) => _FullCard(
          row: rows[i],
          facilityName: knownFacilityName(rows[i].facilityId),
        ),
      );
    }

    // Nhóm theo cơ sở, trải thành một dãy: tiêu đề rồi các phòng đánh số từ 1
    final groups = <int, List<CheckoutScheduleRow>>{};
    for (final row in rows) {
      groups.putIfAbsent(row.facilityId, () => []).add(row);
    }
    final items = <({int facilityId, int number, CheckoutScheduleRow? row})>[
      for (final MapEntry(key: id, value: list) in groups.entries) ...[
        (facilityId: id, number: 0, row: null),
        for (final (i, row) in list.indexed)
          (facilityId: id, number: i + 1, row: row),
      ],
    ];
    return SliverList.builder(
      itemCount: items.length,
      itemBuilder: (context, i) {
        final (:facilityId, :number, :row) = items[i];
        if (row != null) return _ShortCard(number: number, row: row);
        return Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              facilityName(facilityId),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        );
      },
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: MergeSemantics(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: children,
          ),
        ),
      ),
    ),
  );
}

const _digits = [FontFeature.tabularFigures()];

class _FullCard extends StatelessWidget {
  const _FullCard({required this.row, required this.facilityName});

  final CheckoutScheduleRow row;
  final String? facilityName;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted);
    final strong = text.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: _digits,
    );
    final CheckoutScheduleRow(
      :orderCode,
      :guestName,
      :balance,
      :status,
      :note,
    ) = row;
    final facilityName = this.facilityName;
    final label = nextGuestLabel(row);
    return _RowCard(
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(formatVietnamTime(row.checkOutAt), style: strong),
            Text('Phòng ${row.roomCode}', style: strong),
            if (orderCode != null) Text('Đơn $orderCode', style: muted),
          ],
        ),
        if (facilityName != null && facilityName.trim().isNotEmpty)
          Text(facilityName, style: muted),
        if (label != null) _NextGuestBadge(label: label, urgent: row.urgent),
        if (guestName != null && guestName.isNotEmpty)
          Text(guestName, style: text.bodyLarge),
        if (balance != null || status != null)
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              if (balance != null)
                Text(
                  moneyShort(balance),
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              if (status != null) Text(_statusLabel(status), style: muted),
            ],
          ),
        if (note != null && note.isNotEmpty)
          Text('Ghi chú: $note', style: muted),
      ],
    );
  }
}

class _ShortCard extends StatelessWidget {
  const _ShortCard({required this.number, required this.row});

  final int number;
  final CheckoutScheduleRow row;

  @override
  Widget build(BuildContext context) {
    final label = nextGuestLabel(row);
    return _RowCard(
      children: [
        Text(
          '$number. ${row.roomCode}: ${formatVietnamTime(row.checkOutAt)}',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontFeatures: _digits),
        ),
        if (label != null) _NextGuestBadge(label: label, urgent: row.urgent),
      ],
    );
  }
}

/// Gấp và không gấp khác nhau ở cả chữ lẫn biểu tượng, không chỉ ở màu.
class _NextGuestBadge extends StatelessWidget {
  const _NextGuestBadge({required this.label, required this.urgent});

  final String label;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final color = urgent ? AppColors.warningText : AppColors.neutralText;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: urgent
              ? AppColors.warningBackground
              : AppColors.neutralBackground,
          border: Border.all(
            color: urgent ? AppColors.warningBorder : AppColors.neutralBorder,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                urgent ? Icons.bolt : Icons.schedule,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: color,
                    fontWeight: urgent ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
