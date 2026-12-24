import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../housekeeping/data/housekeeping_room.dart';
import '../data/room_search.dart';
import 'room_search_controller.dart';

/// Phòng trống theo cơ sở, dựng lười, cuối cùng là tên các cơ sở đã hết phòng.
class RoomResultsSliver extends StatelessWidget {
  const RoomResultsSliver({
    super.key,
    required this.groups,
    required this.fullFacilities,
    required this.showPrice,
    required this.stayLength,
  });

  final List<RoomGroup> groups;
  final List<String> fullFacilities;

  /// False thì không hiện giá, kể cả khi máy chủ lỡ trả.
  final bool showPrice;

  /// Ghi cạnh giá, để không ai hiểu nhầm là giá một đêm.
  final String stayLength;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Trải thành một dãy: tiêu đề cơ sở rồi các phòng
    final items = <Widget>[
      for (final (i, group) in groups.indexed) ...[
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              '${group.name} · ${group.rooms.length} phòng trống',
              style: text.titleMedium,
            ),
          ),
        ),
        for (final room in group.rooms)
          _RoomCard(room: room, showPrice: showPrice, stayLength: stayLength),
      ],
      if (fullFacilities.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Cơ sở đã hết phòng: ${fullFacilities.join(', ')}',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          ),
        ),
    ];
    return SliverList.builder(
      itemCount: items.length,
      itemBuilder: (_, i) => items[i],
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.room,
    required this.showPrice,
    required this.stayLength,
  });

  final AvailableRoom room;
  final bool showPrice;
  final String stayLength;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted);
    final strong = text.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final price = room.quotedPrice;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text('Phòng ${room.roomCode}', style: strong),
                    _CleanBadge(status: room.status),
                  ],
                ),
                Text(
                  '${room.roomTypeName} · ${room.standardCapacity} người chuẩn',
                  style: muted,
                ),
                if (showPrice)
                  price == null
                      ? Text('Chưa có giá', style: muted)
                      : Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(formatDong(price), style: strong),
                            Text('/ $stayLength', style: muted),
                          ],
                        ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Khác nhau ở cả chữ lẫn biểu tượng, không chỉ ở màu.
class _CleanBadge extends StatelessWidget {
  const _CleanBadge({required this.status});

  final HousekeepingStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (status) {
      HousekeepingStatus.clean => (
        'Sạch',
        Icons.check_circle_outline,
        AppColors.okText,
      ),
      HousekeepingStatus.dirty => (
        'Chưa dọn',
        Icons.cleaning_services_outlined,
        AppColors.warningText,
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 18, color: color),
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color),
        ),
      ],
    );
  }
}
