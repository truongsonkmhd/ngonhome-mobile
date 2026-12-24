import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'api/api_error.dart';
import 'auto_refresh_controller.dart';

/// Một trang của máy chủ.
class PagedList<T> {
  const PagedList({required this.items, required this.total});

  final List<T> items;

  /// Số dòng khớp bộ lọc, không chỉ trang này.
  final int total;
}

/// Trang nhỏ nhất gồm cả dòng cuối đang có lẫn ít nhất [PagedController.step]
/// dòng sau nó.
({int page, int size}) nextPage(int loaded) {
  final last = loaded - 1;
  for (var size = PagedController.step; size < PagedController.max; size++) {
    if (last % size < size - PagedController.step) {
      return (page: last ~/ size, size: size);
    }
  }
  return (page: last ~/ PagedController.max, size: PagedController.max);
}

/// Danh sách chỉ đọc tải từng phần, có bộ lọc [Q]. Không tự tải định kỳ.
abstract class PagedController<Q, T>
    extends AutoRefreshController<Q, PagedList<T>> {
  PagedController({required this._filter, required super.now});

  static const step = 20;

  /// Máy chủ không nhận trang lớn hơn.
  static const max = 100;

  Q _filter;
  List<T>? _items;
  int _total = 0;
  bool _loadingMore = false;
  String? _moreError;
  bool _changedWhilePaging = false;

  // Lớp con cung cấp

  @protected
  Future<PagedList<T>> fetchPage(
    Q query, {
    required int page,
    required int size,
  });

  /// Mã phân biệt các dòng.
  @protected
  Object idOf(T item);

  /// Bộ lọc vừa đổi, trước khi tải.
  @protected
  void onFilterChanged(Q filter) {}

  // Dùng chung

  Q get filter => _filter;
  List<T>? get items => _items;
  int get total => _total;
  bool get hasMore => (_items?.length ?? 0) < _total;
  bool get loadingMore => _loadingMore;
  String? get moreError => _moreError;

  /// Lần "Xem thêm" vừa rồi thấy danh sách đã đổi nên đã tải lại từ đầu.
  bool get changedWhilePaging => _changedWhilePaging;

  @override
  bool get polls => false;

  void setFilter(Q filter) {
    if (filter == _filter || disposed) return;
    _filter = filter;
    onFilterChanged(filter);
    load();
  }

  /// Người dùng chủ động tìm: bộ lọc như cũ thì tải lại.
  void search(Q filter) {
    if (filter != _filter) {
      setFilter(filter);
    } else if (error != null) {
      retry();
    } else {
      refresh();
    }
  }

  @override
  Q resolveQuery() => _filter;

  @override
  void onQueryChanged() => reset();

  @override
  Future<void> load() {
    // Phần đang tải thêm thuộc danh sách cũ
    _loadingMore = false;
    _moreError = null;
    _changedWhilePaging = false;
    return super.load();
  }

  /// Tải lại đủ số dòng đang xem (tới [max]) trong một lần gọi, để trở lại app
  /// không bị đưa về đầu danh sách.
  @override
  Future<PagedList<T>> fetch(Q query) => fetchPage(
    query,
    page: 0,
    size: math.min(math.max(_items?.length ?? 0, step), max),
  );

  @override
  bool get hasData => _items != null;

  @override
  void setData(Q query, PagedList<T> result) {
    _items = result.items;
    _total = result.total;
  }

  @override
  void clearData() {
    _items = null;
    _total = 0;
  }

  /// Máy chủ chia trang theo vị trí, nên có dòng thêm, bớt hay đổi chỗ giữa hai
  /// lần tải thì trang sau trùng hoặc sót. Vì vậy mỗi lần tải thêm đều lấy lại
  /// cả dòng cuối đang có: dòng đó không còn đúng chỗ thì tải lại từ đầu.
  Future<void> loadMore() async {
    final items = _items;
    final query = this.query;
    if (items == null || query == null || disposed) return;
    if (!hasMore || _loadingMore || loading) return;
    _loadingMore = true;
    _moreError = null;
    _changedWhilePaging = false;
    notifyListeners();
    final started = sequence;
    final (:page, :size) = nextPage(items.length);
    PagedList<T>? result;
    Object? failure;
    try {
      result = await fetchPage(query, page: page, size: size);
    } catch (e) {
      failure = e;
    }
    if (disposed || started != sequence) return;
    _loadingMore = false;
    if (result == null) {
      if (failure is ApiException && failure.status == 403) {
        // Quyền vừa bị rút: bỏ ngay, tải lại có lỗi mạng cũng không hiện lại
        reset();
        await load();
        return;
      }
      _moreError = errorMessage(failure!);
      notifyListeners();
      return;
    }
    final merged = _append(items, result.items, page * size);
    if (merged == null) {
      final done = load();
      final reloading = sequence;
      await done;
      if (disposed || reloading != sequence) return;
      // Tải lại mà lỗi thì màn đã có câu báo riêng
      if (_items == null || staleSince != null) return;
      _changedWhilePaging = true;
      notifyListeners();
      return;
    }
    _items = merged;
    _total = result.total;
    notifyListeners();
  }

  /// Null khi [next], bắt đầu từ vị trí [offset], không khớp phần đã có.
  List<T>? _append(List<T> items, List<T> next, int offset) {
    final overlap = items.length - offset;
    if (next.length < overlap) return null;
    for (var i = 0; i < overlap; i++) {
      if (idOf(items[offset + i]) != idOf(next[i])) return null;
    }
    final merged = [...items.take(offset), ...next];
    return {for (final item in merged) idOf(item)}.length == merged.length
        ? List.unmodifiable(merged)
        : null;
  }
}
