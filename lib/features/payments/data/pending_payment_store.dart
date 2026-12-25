import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/session/token_store.dart';
import '../../../core/time/vietnam_time.dart';

/// Một lần ghi thu chưa biết máy chủ đã ghi hay chưa. Không có số tiền, tên
/// khách: chỉ đủ để nhắc.
typedef PendingPayment = ({
  String key,
  int userId,
  int orderCode,
  DateTime sentAt,
});

/// Nhớ các lần ghi thu chưa rõ kết quả, để nhắc khi app bị tắt hay rời màn. Lần
/// gửi nào cũng ghi vào đây trước rồi mới gửi.
class PendingPaymentStore {
  /// [_write] nhận null thì xoá.
  PendingPaymentStore({required this._read, required this._write});

  /// Kho bảo mật của máy, không theo bản sao lưu.
  PendingPaymentStore.secure([
    FlutterSecureStorage storage = SecureTokenStore.deviceStorage,
  ]) : this(
         read: () => storage.read(key: _storageKey),
         write: (text) => text == null
             ? storage.delete(key: _storageKey)
             : storage.write(key: _storageKey, value: text),
       );

  static const _storageKey = 'ngonhome.pending_payments';
  static const _keepFor = Duration(hours: 24);
  static const _timeout = Duration(seconds: 5);

  final Future<String?> Function() _read;
  final Future<void> Function(String? text) _write;
  Future<void> _queue = Future.value();

  /// Ném khi máy không lưu được: khi đó không được gửi.
  Future<void> add(PendingPayment entry) => _locked(
    (expired) => _change((all) => [...all, entry], expired, now: entry.sentAt),
  );

  /// Không ném. Xoá không được thì câu nhắc còn tới hết 24 giờ.
  Future<void> remove(String key) => _quietly(
    (expired) => _change((all) => all.where((e) => e.key != key), expired),
  );

  /// Tự đăng xuất. Không biết ai đang dùng thì xoá hết. Không ném.
  Future<void> clear(int? userId) => _quietly(
    (expired) => _change(
      (all) => all.where((e) => userId != null && e.userId != userId),
      expired,
    ),
  );

  /// Các lần của [userId] ở đơn [orderCode], cũ trước. Ném khi không đọc được.
  Future<List<PendingPayment>> of(
    int userId,
    int orderCode, {
    required DateTime now,
  }) async {
    final all = await _locked((_) async => _decode(await _read()));
    if (!all.every((e) => _fresh(e, now))) {
      unawaited(
        _quietly((expired) => _change((all) => all, expired, now: now)),
      );
    }
    return [
      for (final e in all)
        if (e.userId == userId && e.orderCode == orderCode && _fresh(e, now)) e,
    ];
  }

  static bool _fresh(PendingPayment e, DateTime now) =>
      now.difference(e.sentAt).abs() < _keepFor;

  /// Dữ liệu hỏng thì bỏ cả, ghi lại từ đầu.
  Future<void> _change(
    Iterable<PendingPayment> Function(List<PendingPayment> all) next,
    bool Function() expired, {
    DateTime? now,
  }) async {
    final text = await _read();
    List<PendingPayment> all;
    try {
      all = _decode(text);
    } on FormatException {
      all = const [];
    }
    final kept = [
      for (final e in next(all))
        if (now == null || _fresh(e, now)) e,
    ];
    // Đã thôi chờ thì không ghi muộn đè lên lượt sau
    if (expired()) return;
    // Trống vẫn phải xoá: lượt trước có thể còn đang ghi dở
    await _write(kept.isEmpty ? null : _encode(kept));
  }

  static String _encode(List<PendingPayment> all) => jsonEncode([
    for (final e in all)
      {
        'key': e.key,
        'user': e.userId,
        'order': e.orderCode,
        'at': e.sentAt.toUtc().toIso8601String(),
      },
  ]);

  static List<PendingPayment> _decode(String? text) {
    if (text == null) return const [];
    if (jsonDecode(text) case final List<Object?> items) {
      return [
        for (final item in items)
          if (item case {
            'key': final String key,
            'user': final int userId,
            'order': final int orderCode,
            'at': final String at,
          })
            (
              key: key,
              userId: userId,
              orderCode: orderCode,
              sentAt: DateTime.parse(at),
            )
          else
            throw const FormatException('Dấu nhắc sai khuôn'),
      ];
    }
    throw const FormatException('Dấu nhắc sai khuôn');
  }

  Future<void> _quietly(
    Future<void> Function(bool Function() expired) run,
  ) async {
    try {
      await _locked(run);
    } catch (_) {
      // Không có gì để làm thêm, dấu tự hết hạn
    }
  }

  /// Lần lượt, để hai lần đổi không ghi đè nhau.
  Future<T> _locked<T>(Future<T> Function(bool Function() expired) run) {
    final result = _queue.then((_) {
      var expired = false;
      return run(() => expired).timeout(
        _timeout,
        onTimeout: () {
          expired = true;
          throw TimeoutException('Kho của máy không trả lời');
        },
      );
    });
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

const pendingPaymentUnreadableText =
    'Máy không đọc được dấu nhắc của lần ghi thu trước. Xem mục Thanh toán của '
    'đơn trước khi thu.';

/// Câu nhắc, null khi không có lần nào.
String? pendingPaymentText(List<PendingPayment> pending) => pending.isEmpty
    ? null
    : 'Lần ghi thu của bạn lúc ${formatVietnamDateTime(pending.last.sentAt)} '
          'chưa rõ kết quả, có thể đã được ghi. Xem mục Thanh toán của đơn '
          'trước khi thu tiếp.';
