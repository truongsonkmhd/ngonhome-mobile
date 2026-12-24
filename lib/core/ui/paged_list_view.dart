import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../paged_controller.dart';
import '../time/vietnam_time.dart';
import 'state_widgets.dart';

/// Thân màn của một [PagedController]: bộ lọc, trạng thái, danh sách, tải thêm.
class PagedListView<T> extends StatelessWidget {
  const PagedListView({
    super.key,
    required this.controller,
    required this.unit,
    required this.header,
    required this.emptyIcon,
    required this.emptyTitle,
    required this.onClearFilter,
    required this.itemBuilder,
  });

  final PagedController<Object?, T> controller;

  /// Tên một dòng, chữ thường: "đơn", "khách".
  final String unit;
  final List<Widget> header;
  final IconData emptyIcon;
  final String emptyTitle;

  /// Null khi không có gì để bỏ lọc.
  final VoidCallback? onClearFilter;
  final Widget Function(T item) itemBuilder;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final staleSince = c.staleSince;
    final items = c.items ?? const [];
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (staleSince != null) StaleBanner(since: staleSince),
          if (c.changedWhilePaging)
            const WarningBanner(
              text: 'Danh sách vừa thay đổi nên đã được tải lại từ đầu',
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: c.refresh,
              child: CustomScrollView(
                // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.all(16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [...header, _state()],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.builder(
                      itemCount: items.length,
                      itemBuilder: (_, i) => itemBuilder(items[i]),
                    ),
                  ),
                  if (items.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: SliverToBoxAdapter(child: _more(items.length)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _state() {
    final c = controller;
    final error = c.error;
    if (error != null) {
      return StateMessage(
        icon: Icons.error_outline,
        title: error,
        action: OutlinedButton(
          onPressed: c.retry,
          child: const Text('Thử lại'),
        ),
      );
    }
    final items = c.items;
    final loadedAt = c.loadedAt;
    if (items == null || loadedAt == null) {
      return ListSkeleton(label: 'Đang tải $unit');
    }
    if (items.isEmpty) {
      final onClearFilter = this.onClearFilter;
      return StateMessage(
        icon: emptyIcon,
        title: emptyTitle,
        detail: onClearFilter == null
            ? null
            : 'Đổi bộ lọc hoặc từ khoá rồi tìm lại.',
        action: onClearFilter == null
            ? null
            : OutlinedButton(
                onPressed: onClearFilter,
                child: const Text('Bỏ hết bộ lọc'),
              ),
      );
    }
    return Semantics(
      liveRegion: true,
      child: MutedText(
        '${c.total} $unit, cập nhật lúc ${formatVietnamTime(loadedAt)}',
      ),
    );
  }

  /// Cuối danh sách: đang hiện bao nhiêu, tải thêm.
  Widget _more(int shown) {
    final c = controller;
    final moreError = c.moreError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (c.hasMore) MutedText('Đang hiện $shown trên ${c.total} $unit'),
        if (moreError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              moreError,
              style: const TextStyle(color: AppColors.errorText),
            ),
          ),
        if (c.hasMore)
          OutlinedButton(
            onPressed: c.loadingMore || c.loading ? null : c.loadMore,
            child: Text(c.loadingMore ? 'Đang tải…' : 'Xem thêm $unit'),
          ),
      ],
    );
  }
}
