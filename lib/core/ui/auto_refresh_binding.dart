import 'package:flutter/widgets.dart';

import '../auto_refresh_controller.dart';

/// Báo cho các màn đang mở rằng vừa có lệnh ghi đổi đơn, phòng.
class OrderWrites extends ChangeNotifier {
  void changed() => notifyListeners();
}

final orderWrites = OrderWrites();

/// Nối [AutoRefreshController] của một màn với vòng đời app: chỉ tự tải khi app
/// ở trước mặt, bị che hẳn rồi trở lại thì tải ngay. Màn nằm
/// dưới chi tiết đơn cũng tải lại khi đơn vừa bị ghi.
mixin AutoRefreshBinding<W extends StatefulWidget>
    on State<W>, WidgetsBindingObserver {
  /// Null khi người xem không có quyền.
  AutoRefreshController<Object?, Object>? get liveController;

  /// App đã bị che hẳn, trở lại thì phải tải ngay.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    orderWrites.addListener(onOrderWritten);
  }

  @protected
  void onOrderWritten() => liveController?.loadNow();

  /// Gọi sau khi tạo controller mới.
  void startLive() {
    final state = WidgetsBinding.instance.lifecycleState;
    _wasHidden = _isHidden(state);
    if (!_wasHidden) liveController?.loadNow();
    liveController?.setAutoRefresh(
      state == null || state == AppLifecycleState.resumed,
    );
  }

  static bool _isHidden(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    AppLifecycleState.inactive || AppLifecycleState.resumed || null => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isHidden(state)) _wasHidden = true;
    final resumed = state == AppLifecycleState.resumed;
    final controller = liveController;
    controller?.setAutoRefresh(resumed);
    if (!resumed) return;
    if (_wasHidden) {
      _wasHidden = false;
      controller?.loadNow();
    } else if (controller != null && controller.isDue) {
      controller.refresh();
    }
  }

  @override
  void dispose() {
    orderWrites.removeListener(onOrderWritten);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
