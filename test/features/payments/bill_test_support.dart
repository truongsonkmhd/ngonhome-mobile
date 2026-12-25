import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/features/payments/data/bill_picker.dart';

import '../../core/support/fake_server.dart';

/// Ảnh tự sinh: PNG 1x1 thật để hiện được, thêm [n] ở cuối cho khác byte.
Uint8List png(int n) => Uint8List.fromList([
  ...base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
    '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  ),
  n,
]);

/// Chỉ đúng chữ ký đầu file, không phải ảnh mở được.
Uint8List jpeg(int n) => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, n]);
Uint8List webp(int n) => Uint8List.fromList([
  ...'RIFF'.codeUnits,
  0,
  0,
  0,
  0,
  ...'WEBP'.codeUnits,
  n,
]);
final heic = Uint8List.fromList([0, 0, 0, 24, ...'ftypheic'.codeUnits]);

class FakeBillPicker implements BillPicker {
  /// Ảnh của từng lần mở, hết thì như người dùng thôi.
  List<List<Uint8List>> next = [];
  int tooLarge = 0;
  int unreadable = 0;
  BillPickException? error;
  Completer<void>? gate;

  /// Số ảnh app xin mỗi lần, null là chụp.
  final List<int?> limits = [];
  int clears = 0;

  Future<PickedBills> _pick(int? limit) async {
    limits.add(limit);
    await gate?.future;
    if (error case final e?) throw e;
    return (
      images: next.isEmpty ? <Uint8List>[] : next.removeAt(0),
      tooLarge: tooLarge,
      unreadable: unreadable,
      extra: 0,
    );
  }

  @override
  Future<PickedBills> camera() => _pick(null);

  @override
  Future<PickedBills> gallery({required int limit}) => _pick(limit);

  @override
  Future<void> clear() async => clears++;
}

/// Phần `/api/bill-files`: cùng nội dung thì trả mã cũ, như BillFileService.
class FakeBillServer {
  static const path = '/api/bill-files';

  final List<(Uint8List, String)> _kept = [];
  final Map<String, Map<String, Object?>> attached = {};

  /// Ảnh chưa gắn quá 24 giờ. Tải lại thì hết.
  final Set<String> expired = {};

  /// Trả trước các mã này: null là xét bình thường, 0 là mất mạng.
  List<int?> front = [];
  Completer<void>? gate;

  /// Mọi lần gửi lên, kể cả bị từ chối.
  final List<Uint8List> uploads = [];
  final List<String> types = [];

  void keep(Uint8List image, String id) => _kept.add((image, id));
  bool has(String id) => _kept.any((k) => k.$2 == id);
  Uint8List imageOf(String id) => _kept.firstWhere((k) => k.$2 == id).$1;

  void attach(String id, {required int orderCode, required String by}) =>
      attached[id] = {
        'orderCode': orderCode,
        'paymentId': 100,
        'recordedBy': by,
        'recordedAt': '2026-12-25T01:00:00Z',
      };

  Future<http.Response> onUpload(http.Request r) async {
    final (:bytes, :type) = readUpload(r);
    uploads.add(bytes);
    types.add(type);
    await gate?.future;
    switch (front.isEmpty ? null : front.removeAt(0)) {
      case 0:
        throw http.ClientException('mất mạng');
      case 429:
        return jsonResponse({
          'code': 'TOO_MANY_REQUESTS',
          'message': 'Quá nhanh',
          'details': {'retryAfterSeconds': 30},
        }, status: 429);
      case final int status:
        return http.Response('', status);
    }
    final old = _kept.where((k) => listEquals(k.$1, bytes)).firstOrNull;
    final id = old?.$2 ?? 'b${_kept.length + 1}';
    if (old == null) keep(bytes, id);
    expired.remove(id);
    return jsonResponse({
      'id': id,
      'contentType': type,
      'sizeBytes': bytes.length,
      'attachedTo': attached[id],
    }, status: old == null ? 201 : 200);
  }
}

/// Bóc đúng một phần `file`, theo ranh giới ghi ở tiêu đề.
({Uint8List bytes, String type}) readUpload(http.Request r) {
  final boundary = r.headers['Content-Type']!.split('boundary=').last;
  final text = latin1.decode(r.bodyBytes);
  final start = '--$boundary\r\n';
  final end = '\r\n--$boundary--\r\n';
  if (!text.startsWith(start) || !text.endsWith(end)) {
    throw StateError('multipart sai');
  }
  final head = text.indexOf('\r\n\r\n');
  final headers = text.substring(start.length, head).split('\r\n');
  if (headers.first !=
      'Content-Disposition: form-data; name="file"; filename="bill"') {
    throw StateError('sai phần: ${headers.first}');
  }
  return (
    bytes: r.bodyBytes.sublist(head + 4, r.bodyBytes.length - end.length),
    type: headers.last.replaceFirst('Content-Type: ', ''),
  );
}
