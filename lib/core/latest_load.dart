import 'package:flutter/foundation.dart';

import 'api/api_error.dart';

/// Một dữ liệu tải từ máy chủ. Tải lại thì giữ bản cũ tới khi có kết quả; lỗi
/// thì bỏ bản cũ. Chỉ lần tải sau cùng được đổi trạng thái.
class LatestLoad<T extends Object> extends ChangeNotifier {
  T? _value;
  Object? _error;
  bool _loading = false;
  int _sequence = 0;
  bool _disposed = false;

  T? get value => _value;
  bool get loading => _loading;

  /// Số lần đã bắt đầu tải.
  int get attempts => _sequence;

  /// Câu lỗi của lần tải sau cùng.
  String? get error {
    final error = _error;
    return error == null ? null : errorMessage(error);
  }

  Future<void> run(Future<T> Function() fetch) async {
    if (_disposed) return;
    final sequence = ++_sequence;
    _loading = true;
    _error = null;
    notifyListeners();
    T? value;
    Object? error;
    try {
      value = await fetch();
    } catch (e) {
      error = e;
    }
    if (_disposed || sequence != _sequence) return;
    _value = value;
    _error = error;
    _loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
