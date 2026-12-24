import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/room_search/data/quote.dart';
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

RoomSuggestion suggestion(
  String code, {
  bool dirty = false,
  int? price,
  List<String> photoIds = const [],
}) => RoomSuggestion(
  roomId: code.hashCode,
  roomCode: code,
  facilityName: 'Cơ sở Mẫu 1',
  roomTypeName: 'Loại Mẫu',
  standardCapacity: 2,
  status: dirty ? HousekeepingStatus.dirty : HousekeepingStatus.clean,
  reason: 'Lý do chọn $code',
  photoIds: photoIds,
  price: price,
);

/// Tin báo giá giả, chữ và số tài khoản tự đặt.
QuoteMessage quoteOf({
  bool payFull = false,
  bool withQr = true,
  List<String> warnings = const [],
}) {
  final amount = payFull ? 900000 : 300000;
  return QuoteMessage(
    price: 900000,
    deposit: 300000,
    text: 'Tin mẫu\nChuyển khoản: Ngân Hàng Giả 0000000000\nSố tiền: $amount',
    shift: 'EVENING',
    warnings: warnings,
    methodName: 'Tài khoản giả ca tối',
    transfer: withQr
        ? (qrPayload: 'QR-GIA-$amount', amount: amount, note: 'NOI DUNG GIA')
        : null,
  );
}

/// Ảnh PNG một điểm.
final tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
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

  final List<RoomSearchQuery> suggestQueries = [];
  final List<({int roomId, bool payFull})> quoteCalls = [];
  final List<String> photoCalls = [];

  FutureOr<List<RoomSuggestion>> Function() onSuggest = () => [];
  FutureOr<QuoteMessage> Function(bool payFull) onQuote = (payFull) =>
      quoteOf(payFull: payFull);
  FutureOr<Uint8List> Function(String id) onPhoto = (_) => tinyPng;

  @override
  Future<List<RoomSuggestion>> suggest(RoomSearchQuery query) async {
    suggestQueries.add(query);
    return onSuggest();
  }

  @override
  Future<QuoteMessage> quote(
    RoomSearchQuery query, {
    required int roomId,
    required bool payFull,
  }) async {
    quoteCalls.add((roomId: roomId, payFull: payFull));
    return onQuote(payFull);
  }

  @override
  Future<Uint8List> photo(String photoId) async {
    photoCalls.add(photoId);
    return onPhoto(photoId);
  }
}
