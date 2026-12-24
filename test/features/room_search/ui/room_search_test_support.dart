import 'dart:async';

import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search_repository.dart';
import 'package:ngonhome_mobile/features/room_search/ui/room_search_form.dart';

const viewBooking = 'booking.view';
const viewMoney = 'money.view';

/// Từ 14:00 ngày 23 tới 12:00 ngày 24/12/2026 giờ Việt Nam.
final checkIn = vietnamInstant(DateTime.utc(2026, 12, 23), 14, 0);
final checkOut = vietnamInstant(DateTime.utc(2026, 12, 24), 12, 0);
final filledForm = RoomSearchForm(checkIn: checkIn, checkOut: checkOut);

AvailableRoom room(
  String code, {
  int facilityId = 1,
  bool dirty = false,
  int? price,
}) => AvailableRoom(
  roomId: code.hashCode,
  roomCode: code,
  facilityId: facilityId,
  facilityName: 'Cơ sở Mẫu $facilityId',
  roomTypeName: 'Loại Mẫu',
  standardCapacity: 2,
  status: dirty ? HousekeepingStatus.dirty : HousekeepingStatus.clean,
  quotedPrice: price,
);

/// Repo giả: ghi lại mọi lần tìm, trả lời theo [onSearch].
class FakeRoomSearchRepository implements RoomSearchRepository {
  final List<RoomSearchQuery> queries = [];

  FutureOr<List<AvailableRoom>> Function(RoomSearchQuery query) onSearch = (
    _,
  ) => [room('301')];

  @override
  Future<List<AvailableRoom>> search(RoomSearchQuery query) async {
    queries.add(query);
    return onSearch(query);
  }
}
