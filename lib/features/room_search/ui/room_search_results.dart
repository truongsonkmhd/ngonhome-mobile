import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/ui/state_widgets.dart';
import '../data/room_search.dart';
import 'room_search_controller.dart';
import 'room_widgets.dart';

/// Phòng trống theo cơ sở, dựng lười, cuối cùng là tên các cơ sở đã hết phòng.
class RoomResultsSliver extends StatelessWidget {
  const RoomResultsSliver({
    super.key,
    required this.groups,
    required this.fullFacilities,
    required this.showPrice,
    required this.stayLength,
    required this.onQuote,
    required this.onBook,
  });

  final List<RoomGroup> groups;
  final List<String> fullFacilities;

  /// False thì không hiện giá, kể cả khi máy chủ lỡ trả.
  final bool showPrice;

  /// Ghi cạnh giá, để không ai hiểu nhầm là giá một đêm.
  final String stayLength;

  /// Null khi người xem không được lấy báo giá.
  final void Function(int roomId, String roomCode)? onQuote;

  /// Null khi người xem không tạo được đơn.
  final void Function(AvailableRoom room)? onBook;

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
          _RoomCard(
            room: room,
            showPrice: showPrice,
            stayLength: stayLength,
            onQuote: onQuote,
            onBook: onBook,
          ),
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
    required this.onQuote,
    required this.onBook,
  });

  final AvailableRoom room;
  final bool showPrice;
  final String stayLength;
  final void Function(int roomId, String roomCode)? onQuote;
  final void Function(AvailableRoom room)? onBook;

  @override
  Widget build(BuildContext context) {
    final onQuote = this.onQuote;
    final onBook = this.onBook;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    RoomHeading(code: room.roomCode, status: room.status),
                    MutedText(
                      '${room.roomTypeName} · '
                      '${room.standardCapacity} người chuẩn',
                    ),
                    if (showPrice)
                      StayPrice(price: room.quotedPrice, length: stayLength),
                  ],
                ),
              ),
              if (onQuote != null)
                QuoteButton(
                  roomCode: room.roomCode,
                  onPressed: () => onQuote(room.roomId, room.roomCode),
                ),
              if (onBook != null)
                FilledButton(
                  onPressed: () => onBook(room),
                  child: Text('Đặt phòng ${room.roomCode}'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
