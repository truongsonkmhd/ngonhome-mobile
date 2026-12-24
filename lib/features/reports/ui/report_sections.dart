import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/state_widgets.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/report.dart';
import 'report_format.dart';
import 'report_widgets.dart';

List<Widget> overviewSection(OverviewReport report) {
  final OverviewReport(:current, :previous) = report;
  Widget money(String label, int Function(ReportTotals t) of) => ReportFigure(
    label: label,
    value: formatDong(of(current)),
    notes: [formatChange(of(current), of(previous))],
  );
  return [
    MutedText(
      'Kỳ so sánh: ${formatReportDates(report.previousFrom, report.previousTo)}',
    ),
    const SizedBox(height: 12),
    ReportFigure(
      label: 'Tổng doanh thu',
      value: formatDong(current.revenue),
      notes: [formatChange(current.revenue, previous.revenue)],
      large: true,
    ),
    money('Doanh thu phòng', (t) => t.roomRevenue),
    money('Doanh thu dịch vụ', (t) => t.serviceRevenue),
    ReportFigure(
      label: 'Tỷ lệ lấp đầy',
      value: formatPercent(current.occupancyRate),
      percent: current.occupancyRate,
      notes: [
        formatChange(
          current.occupancyRate,
          previous.occupancyRate,
          points: true,
        ),
      ],
    ),
    ReportFigure(
      label: 'Số lượng đặt phòng',
      value: groupThousands(current.orderCount),
      notes: [formatChange(current.orderCount, previous.orderCount)],
    ),
    money('Giá trung bình/đêm', (t) => t.averagePerNight),
    money('Doanh thu/phòng/ngày', (t) => t.revenuePerRoomDay),
    for (final (title, shares) in [
      ('Doanh thu theo nguồn', report.bySource),
      ('Doanh thu theo cơ sở', report.byFacility),
    ]) ...[
      ReportHeading(title),
      if (shares.isEmpty)
        const MutedText('Chưa có doanh thu trong khoảng này.'),
      ..._shares(shares),
    ],
    const _Explanation(
      'Doanh thu tính theo giá trị đơn: tiền phòng chia theo đêm ở trong kỳ, '
      'không tính đơn huỷ; dịch vụ theo ngày sử dụng, tính cả dịch vụ của đơn '
      'đã huỷ. Số này khác tiền thật '
      'đã nhận ở mục Doanh thu.\n'
      'Lấp đầy = giờ đã bán / giờ có thể bán. Số lượng đặt phòng đếm theo ngày '
      'nhận phòng, không tính đơn huỷ và khách không đến.\n'
      'Giá trung bình/đêm = doanh thu phòng / số đêm đã bán. Doanh '
      'thu/phòng/ngày = doanh thu phòng / (số phòng × số ngày).',
    ),
  ];
}

List<Widget> _shares(List<RevenueShare> shares) {
  final total = shares.fold(0, (sum, s) => sum + s.revenue);
  return [
    for (final s in shares)
      ReportFigure(
        label: s.name,
        value: formatDong(s.revenue),
        percent: shareOf(s.revenue, total),
        notes: [
          '${formatPercent(shareOf(s.revenue, total))}, '
              '${groupThousands(s.orderCount)} đơn',
        ],
      ),
  ];
}

List<Widget> collectionSection(
  CollectionReport report, {
  required CollectionGroup group,
  required ValueChanged<CollectionGroup> onGroup,
}) {
  final total = report.total;
  return [
    ReportFigure(label: 'Thực thu', value: formatDong(total.net), large: true),
    for (final (label, value) in [
      ('Đã thu', formatDong(total.received)),
      ('Đã hoàn cọc', formatDong(total.refunded)),
      ('Đã đảo', formatDong(total.reversed)),
      ('Số lần thu', groupThousands(total.paymentCount)),
    ])
      ReportFigure(label: label, value: value),
    const ReportHeading('Thực thu theo'),
    ChipGroup(
      label: 'Nhóm số liệu',
      children: [
        for (final g in CollectionGroup.values)
          ChoiceChip(
            label: Text(g.label),
            selected: g == group,
            onSelected: (_) => onGroup(g),
          ),
      ],
    ),
    const SizedBox(height: 12),
    if (report.rows.isEmpty)
      const StateMessage(
        icon: Icons.payments_outlined,
        title: 'Không có khoản thu nào',
        detail: 'Không có dòng sổ thu nào có ngày nhận tiền trong kỳ này.',
      ),
    for (final row in report.rows)
      ReportFigure(
        label: row.label,
        value: formatDong(row.net),
        notes: [
          '${groupThousands(row.paymentCount)} lần thu',
          // Không hoàn, không đảo thì đã thu bằng thực thu
          if (row.refunded != 0 || row.reversed != 0) ...[
            'Đã thu ${formatDong(row.received)}',
            if (row.refunded != 0) 'Đã hoàn cọc ${formatDong(row.refunded)}',
            if (row.reversed != 0) 'Đã đảo ${formatDong(row.reversed)}',
          ],
        ],
      ),
    const _Explanation(
      'Tiền thật theo sổ thu, tính theo ngày nhận tiền. Khác Tổng doanh thu ở '
      'mục Tổng quan, là giá trị đơn.\n'
      'Thực thu = Đã thu - Đã hoàn cọc - Đã đảo.',
    ),
  ];
}

List<Widget> occupancySection(OccupancyReport report) {
  if (report.rooms.isEmpty) {
    return const [
      StateMessage(icon: Icons.bed_outlined, title: 'Chưa có phòng nào'),
    ];
  }
  final total = report.total;
  return [
    ReportFigure(
      label: 'Công suất chung',
      value: formatPercent(total.rate),
      percent: total.rate,
      large: true,
    ),
    for (final (label, value) in [
      ('Giờ đã bán', formatHours(total.soldHours)),
      ('Giờ có thể bán', groupThousands(total.availableHours)),
      ('Số phòng', groupThousands(total.roomCount)),
    ])
      ReportFigure(label: label, value: value),
    const ReportHeading('Theo cơ sở'),
    for (final f in report.facilities)
      ReportFigure(
        label: f.name,
        value: formatPercent(f.rate),
        percent: f.rate,
        notes: [
          '${groupThousands(f.roomCount)} phòng, bán '
              '${formatHours(f.soldHours)} trên '
              '${groupThousands(f.availableHours)} giờ',
        ],
      ),
    for (final f in report.facilities) ...[
      ReportHeading('Từng phòng, ${f.name}'),
      for (final r in report.rooms)
        if (r.facilityId == f.facilityId)
          ReportFigure(
            label: 'Phòng ${r.roomCode}',
            value: formatPercent(r.rate),
            percent: r.rate,
            notes: [
              '${groupThousands(r.orderCount)} đơn, bán '
                  '${formatHours(r.soldHours)} giờ',
            ],
          ),
    ],
    _Explanation(
      'Giờ đã bán tính từ giờ nhận tới giờ trả đã đặt của đơn đã xếp '
      'phòng, không tính đơn huỷ, khách không đến và giờ dọn. Giờ có thể bán là ${groupThousands(report.periodHours)} '
      'giờ của kỳ này với mỗi phòng, kể cả phòng đang ngừng bán.',
    ),
  ];
}

/// Danh sách đơn còn nợ hiện dần từng đợt; máy chủ trả hết một lần.
class DebtSection extends StatefulWidget {
  const DebtSection({
    super.key,
    required this.report,
    required this.onOpenOrder,
  });

  final DebtReport report;

  /// Null khi người xem không mở được chi tiết đơn.
  final void Function(BuildContext context, int code)? onOpenOrder;

  @override
  State<DebtSection> createState() => _DebtSectionState();
}

class _DebtSectionState extends State<DebtSection> {
  static const _step = 20;

  int _shown = _step;

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final orders = report.orders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReportFigure(
          label: 'Dư nợ',
          value: formatDong(report.balance),
          large: true,
        ),
        for (final (label, value) in [
          ('Số đơn còn nợ', groupThousands(report.count)),
          ('Tổng phải thu', formatDong(report.orderTotal)),
          ('Đã thanh toán', formatDong(report.paid)),
        ])
          ReportFigure(label: label, value: value),
        if (report.count == 0)
          const StateMessage(
            icon: Icons.check_circle_outline,
            title: 'Không có đơn nào còn nợ',
            detail: 'Mọi đơn trả phòng trong kỳ này đều đã thu đủ.',
          )
        else if (orders == null || orders.isEmpty)
          const MutedText('Tài khoản của bạn chưa được xem từng đơn.')
        else ...[
          const ReportHeading('Đơn còn nợ'),
          for (final order in orders.take(_shown))
            _DebtCard(
              key: ValueKey(order.code),
              order: order,
              onOpen: widget.onOpenOrder,
            ),
          if (_shown < orders.length) ...[
            MutedText(
              'Đang hiện $_shown trên ${groupThousands(orders.length)} đơn',
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => setState(() => _shown += _step),
              child: const Text('Xem thêm đơn'),
            ),
          ],
          if (report.truncated)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: MutedText(
                'Danh sách chỉ có ${groupThousands(orders.length)} đơn đầu; số '
                'tổng ở trên tính trên mọi đơn. Chọn kỳ ngắn hơn để xem hết.',
              ),
            ),
        ],
        const _Explanation(
          'Chỉ tính đơn có ngày trả phòng trong kỳ này. Nợ của đơn trả phòng '
          'trước hoặc sau kỳ này không nằm ở đây. Không tính đơn huỷ và khách '
          'không đến.',
        ),
      ],
    );
  }
}

class _DebtCard extends StatelessWidget {
  const _DebtCard({super.key, required this.order, required this.onOpen});

  final DebtOrder order;
  final void Function(BuildContext context, int code)? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final onOpen = this.onOpen;
    return TapCard(
      onTap: onOpen == null ? null : () => onOpen(context, order.code),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text('Đơn ${order.code}', style: text.titleMedium),
            OrderStatusBadge(statusCode: order.statusCode),
          ],
        ),
        if (order.guestName.isNotEmpty)
          Text(order.guestName, style: text.bodyLarge),
        Text('Phòng ${order.roomCode} · ${order.facilityName}'),
        MutedText('Nhận ${formatVietnamDateTime(order.checkInAt)}'),
        MutedText('Trả ${formatVietnamDateTime(order.checkOutAt)}'),
        MutedText('Phải thu ${formatDong(order.orderTotal)}'),
        MutedText('Đã thanh toán ${formatDong(order.paid)}'),
        Text(
          'Dư nợ: ${formatDong(order.balance)}',
          style: text.titleSmall?.copyWith(color: AppColors.warningText),
        ),
      ],
    );
  }
}

/// Cách tính số liệu, để cuối báo cáo.
class _Explanation extends StatelessWidget {
  const _Explanation(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: 12), child: MutedText(text));
}

/// Khoảng ngày của báo cáo, tính cả hai đầu.
String formatReportDates(DateTime from, DateTime to) => from == to
    ? formatDateDisplay(from)
    : '${formatDateDisplay(from)} đến ${formatDateDisplay(to)}';
