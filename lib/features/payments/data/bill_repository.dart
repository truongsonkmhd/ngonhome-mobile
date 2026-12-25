import 'dart:typed_data';

import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';

/// Giới hạn của máy chủ.
const maxBillBytes = 10 * 1024 * 1024;
const maxBills = 10;

/// Kiểu ảnh máy chủ nhận, xét theo nội dung như máy chủ. Tên và đuôi file không
/// nói lên gì: ảnh HEIC vẫn hay mang đuôi .jpg.
enum BillImageType {
  jpeg('image/jpeg'),
  png('image/png'),
  webp('image/webp');

  const BillImageType(this.contentType);

  final String contentType;

  static BillImageType? of(Uint8List bytes) {
    bool at(int offset, List<int> signature) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    if (at(0, const [0xFF, 0xD8, 0xFF])) return jpeg;
    if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return png;
    }
    if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return webp;
    return null;
  }
}

/// Khoản thu đang giữ ảnh này.
typedef BillUse = ({int orderCode, String? recordedBy});

/// [usedBy] khác null thì ảnh không gắn được vào khoản mới.
typedef UploadedBill = ({String id, BillUse? usedBy});

abstract interface class BillRepository {
  /// Gửi nguyên byte: máy chủ chặn ảnh trùng theo nội dung. Gửi lại cùng ảnh thì
  /// nhận lại mã cũ.
  Future<UploadedBill> upload(Uint8List bytes, BillImageType type);
}

class HttpBillRepository implements BillRepository {
  const HttpBillRepository(this._api);

  final ApiClient _api;

  @override
  Future<UploadedBill> upload(Uint8List bytes, BillImageType type) async {
    final body = JsonObject.of(
      await _api.postFile(
        '/api/bill-files',
        bytes: bytes,
        contentType: type.contentType,
      ),
    );
    final use = body.optional<Object>('attachedTo');
    final used = use == null ? null : JsonObject.of(use);
    return (
      id: body.required<String>('id'),
      usedBy: used == null
          ? null
          : (
              orderCode: used.required<int>('orderCode'),
              recordedBy: used.optional<String>('recordedBy'),
            ),
    );
  }
}
