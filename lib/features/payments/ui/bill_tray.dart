import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../core/api/api_error.dart';
import '../data/bill_picker.dart';
import '../data/bill_repository.dart';

enum BillState { waiting, uploading, done, failed }

/// Một ảnh đang chọn, chỉ ở trong bộ nhớ.
class BillPhoto {
  BillPhoto._(this._bytes, this._type);

  final Uint8List _bytes;
  final BillImageType _type;
  BillState _state = BillState.waiting;
  String? _id;
  BillUse? _usedBy;
  String? _error;
  bool _canRetry = false;

  late final ImageProvider thumbnail = ResizeImage(
    MemoryImage(_bytes),
    width: 320,
    height: 320,
    policy: ResizeImagePolicy.fit,
  );

  BillState get state => _state;
  BillUse? get usedBy => _usedBy;
  String? get error => _error;
  bool get canRetry => _state == BillState.failed && _canRetry;

  /// Bộ nhớ đệm ảnh của Flutter giữ cả byte gốc, nên phải tự gỡ.
  void _drop() => unawaited(thumbnail.evict());
}

/// Các ảnh bill của khoản sắp ghi. Tải lần lượt; gửi lại cùng ảnh thì máy chủ trả
/// mã cũ nên không cần khoá chống trùng.
class BillTray extends ChangeNotifier {
  BillTray(this._repository);

  final BillRepository _repository;
  final List<BillPhoto> _photos = [];
  bool _running = false;
  bool _disposed = false;

  /// Máy chủ bảo đợi: hết giờ thì tự tải tiếp.
  Timer? _pause;
  int _pauseSeconds = 0;

  List<BillPhoto> get photos => List.unmodifiable(_photos);
  bool get isEmpty => _photos.isEmpty;
  int get room => maxBills - _photos.length;

  /// Mã ảnh theo thứ tự đã chọn.
  List<String> get ids => [for (final p in _photos) ?p._id];

  /// Vì sao chưa ghi được, null là được.
  String? get blocker {
    if (_photos.any((p) => p._usedBy != null)) {
      return 'Có ảnh đã dùng cho khoản khác. Xem lại ảnh đó.';
    }
    if (_photos.any((p) => p._state == BillState.failed)) {
      return 'Có ảnh chưa tải được. Thử lại hoặc bỏ ảnh đó.';
    }
    if (_photos.every((p) => p._state == BillState.done)) return null;
    return _pause == null
        ? 'Đang tải ảnh bill…'
        : 'Tải ảnh quá nhanh. Đợi tối đa $_pauseSeconds giây, app tự tải tiếp.';
  }

  /// Trả câu nói những ảnh đã bỏ, null khi nhận hết.
  String? add(PickedBills picked) {
    var badType = 0, repeated = 0, extra = picked.extra;
    for (final bytes in picked.images) {
      final type = BillImageType.of(bytes);
      if (type == null) {
        badType++;
      } else if (_photos.any((p) => listEquals(p._bytes, bytes))) {
        repeated++;
      } else if (room == 0) {
        extra++;
      } else {
        _photos.add(BillPhoto._(bytes, type));
      }
    }
    _changed();
    unawaited(_upload());
    final skipped = [
      if (picked.tooLarge > 0) '${picked.tooLarge} ảnh quá 10 MB',
      if (badType > 0)
        '$badType ảnh không phải JPEG, PNG, WebP (ảnh HEIC thì chụp màn hình '
            'ảnh đó rồi chọn lại)',
      if (picked.unreadable > 0) '${picked.unreadable} ảnh không đọc được',
      if (repeated > 0) '$repeated ảnh đã chọn rồi',
      if (extra > 0) '$extra ảnh vượt quá $maxBills ảnh',
    ];
    return skipped.isEmpty ? null : 'Đã bỏ ${skipped.join(', ')}.';
  }

  void remove(BillPhoto photo) {
    if (!_photos.remove(photo)) return;
    photo._drop();
    _changed();
  }

  void retry(BillPhoto photo) {
    if (!photo.canRetry) return;
    photo._state = BillState.waiting;
    _changed();
    unawaited(_upload());
  }

  /// Lệnh thu vừa bị từ chối vì ảnh, hoặc có thể vì ảnh.
  void onPaymentRejected(ApiException error) {
    if (_photos.isEmpty) return;
    switch (error) {
      case ApiException(
        code: 'BILL_ALREADY_ATTACHED',
        details: {
          'billFileId': final String id,
          'orderCode': final int orderCode,
        },
      ):
        for (final p in _photos) {
          if (p._id == id) {
            p._usedBy = (orderCode: orderCode, recordedBy: null);
          }
        }
        _changed();
      // Ảnh tải quá 24 giờ, hoặc máy chủ không còn: tải lại cùng byte thì được
      // đúng mã cũ, và biết ảnh vừa bị khoản nào dùng
      case ApiException(
        code: 'BILL_ALREADY_ATTACHED' || 'NOT_FOUND' || 'INVALID',
      ):
        for (final p in _photos) {
          p._state = BillState.waiting;
        }
        _changed();
        unawaited(_upload());
    }
  }

  /// Bỏ mọi ảnh khỏi bộ nhớ.
  void clear() {
    if (_photos.isEmpty) return;
    _empty();
    _changed();
  }

  void _empty() {
    _pause?.cancel();
    _pause = null;
    for (final p in _photos) {
      p._drop();
    }
    _photos.clear();
  }

  Future<void> _upload() async {
    if (_running) return;
    _running = true;
    while (!_disposed && _pause == null) {
      final photo = _photos
          .where((p) => p._state == BillState.waiting)
          .firstOrNull;
      if (photo == null) break;
      photo
        .._state = BillState.uploading
        .._error = null;
      _changed();
      // Ảnh có thể bị bỏ trong lúc chờ: khi đó không ai còn đọc [photo]
      try {
        final (:id, :usedBy) = await _repository.upload(
          photo._bytes,
          photo._type,
        );
        photo
          .._id = id
          .._usedBy = usedBy
          .._state = BillState.done;
      } on ApiException catch (e) {
        // Hết phiên: không gửi ảnh nào nữa, kể cả khi màn chưa kịp gỡ
        if (e.code == 'SESSION_CHANGED') {
          clear();
          break;
        }
        if (e.status == 429 && _photos.contains(photo)) {
          photo._state = BillState.waiting;
          _wait(e.retryAfterSeconds ?? 60);
        } else {
          final (text, canRetry) = _failureOf(e);
          photo
            .._state = BillState.failed
            .._error = text
            .._canRetry = canRetry;
        }
      }
      _changed();
    }
    _running = false;
  }

  void _wait(int seconds) {
    if (_disposed) return;
    _pauseSeconds = seconds < 1 ? 1 : seconds;
    _pause = Timer(Duration(seconds: _pauseSeconds), () {
      _pause = null;
      _changed();
      unawaited(_upload());
    });
  }

  /// Theo mã trạng thái: Nginx chặn ảnh lớn thì không có mã lỗi của máy chủ.
  static (String, bool) _failureOf(ApiException e) => switch (e.status) {
    413 => ('Ảnh quá 10 MB. Chụp lại ảnh khác.', false),
    415 => ('Máy chủ chỉ nhận ảnh JPEG, PNG, WebP.', false),
    403 => ('Bạn không còn quyền tải ảnh bill.', true),
    0 => ('Chưa tải được, kiểm tra mạng rồi thử lại.', true),
    _ => ('Máy chủ chưa nhận ảnh này. Thử lại sau.', true),
  };

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _empty();
    super.dispose();
  }
}
