import 'dart:typed_data';

import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import 'quote.dart';
import 'room_search.dart';

abstract interface class RoomSearchRepository {
  /// Phòng còn trống, theo thứ tự máy chủ trả: cơ sở rồi phòng.
  Future<List<AvailableRoom>> search(RoomSearchQuery query);

  /// 0 đến 2 căn máy chủ chọn trong số phòng còn trống.
  Future<List<RoomSuggestion>> suggest(RoomSearchQuery query);

  /// Tin báo giá của một phòng, theo giờ và số khách của [query]. [payFull] thì
  /// số tiền chuyển khoản là cả tiền phòng, không thì là tiền cọc.
  Future<QuoteMessage> quote(
    RoomSearchQuery query, {
    required int roomId,
    required bool payFull,
  });

  Future<Uint8List> photo(String photoId);
}

class HttpRoomSearchRepository implements RoomSearchRepository {
  const HttpRoomSearchRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<AvailableRoom>> search(RoomSearchQuery query) async {
    final body = JsonObject.of(
      await _api.get('/api/availability', query: _withFacility(query)),
    );
    return readJsonList(body.required<Object>('rooms'), AvailableRoom.fromJson);
  }

  @override
  Future<List<RoomSuggestion>> suggest(RoomSearchQuery query) async {
    final body = JsonObject.of(
      await _api.get('/api/room-suggestions', query: _withFacility(query)),
    );
    return readJsonList(
      body.required<Object>('items'),
      RoomSuggestion.fromJson,
    );
  }

  @override
  Future<QuoteMessage> quote(
    RoomSearchQuery query, {
    required int roomId,
    required bool payFull,
  }) async => QuoteMessage.fromJson(
    JsonObject.of(
      await _api.get(
        '/api/quote-message',
        query: {..._stay(query), 'roomId': '$roomId', 'payFull': '$payFull'},
      ),
    ),
  );

  @override
  Future<Uint8List> photo(String photoId) =>
      _api.getImage('/api/room-photos/${Uri.encodeComponent(photoId)}');

  static Map<String, String> _stay(RoomSearchQuery query) => {
    'checkInAt': query.checkInAt.toUtc().toIso8601String(),
    'checkOutAt': query.checkOutAt.toUtc().toIso8601String(),
    'guestCount': '${query.guestCount}',
  };

  static Map<String, String> _withFacility(RoomSearchQuery query) {
    final facilityId = query.facilityId;
    return {
      ..._stay(query),
      if (facilityId != null) 'facilityId': '$facilityId',
    };
  }
}
