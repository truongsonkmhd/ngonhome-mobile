import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'bill_repository.dart';

/// Ảnh đã đọc vào bộ nhớ, và số ảnh phải bỏ.
typedef PickedBills = ({
  List<Uint8List> images,
  int tooLarge,
  int unreadable,

  /// Vượt số ảnh cho phép.
  int extra,
});

/// Không lấy được ảnh. [message] hiện thẳng.
class BillPickException implements Exception {
  const BillPickException(this.message);

  final String message;
}

/// Máy ảnh và bộ chọn ảnh của hệ thống. Người dùng thôi thì trả rỗng.
abstract interface class BillPicker {
  Future<PickedBills> camera();

  Future<PickedBills> gallery({required int limit});

  /// Xoá mọi file ảnh tạm còn sót trong máy. Không ném.
  Future<void> clear();
}

/// Thư viện chép ảnh ra file tạm riêng của app. File đọc xong là xoá, app chỉ giữ
/// ảnh trong bộ nhớ.
class DeviceBillPicker implements BillPicker {
  /// Test truyền [tempFolders].
  DeviceBillPicker({ImagePicker? picker, List<Directory>? tempFolders})
    : _picker = picker ?? ImagePicker(),
      _folders = tempFolders ?? _deviceFolders();

  final ImagePicker _picker;
  final List<Directory> _folders;
  bool _open = false;

  // Không lấy thông tin đầy đủ của ảnh: iOS sẽ xin đọc cả thư viện. Không đổi cỡ,
  // không nén: byte khác đi thì máy chủ không nhận ra ảnh trùng.
  @override
  Future<PickedBills> camera() => _take(
    1,
    () async => [
      ?await _picker.pickImage(
        source: ImageSource.camera,
        requestFullMetadata: false,
      ),
    ],
  );

  @override
  Future<PickedBills> gallery({required int limit}) => _take(
    limit,
    () => _picker.pickMultiImage(limit: limit, requestFullMetadata: false),
  );

  Future<PickedBills> _take(
    int limit,
    Future<List<XFile>> Function() open,
  ) async {
    // Lượt trước có thể còn chạy dù màn đã rời: iOS sẽ trả ảnh của lượt đó cho
    // lượt mới, tức là ảnh của đơn khác
    if (_open) {
      throw const BillPickException(
        'Máy còn đang lấy ảnh lần trước. Đợi một lát rồi thử lại; vẫn lỗi thì '
        'tắt hẳn app rồi mở lại.',
      );
    }
    _open = true;
    try {
      final images = <Uint8List>[];
      var tooLarge = 0, unreadable = 0, extra = 0;
      for (final picked in await open()) {
        final file = File(picked.path);
        try {
          if (images.length == limit) {
            extra++;
          } else if (await file.length() > maxBillBytes) {
            tooLarge++;
          } else {
            images.add(await file.readAsBytes());
          }
        } on FileSystemException {
          unreadable++;
        } finally {
          await _delete(file);
        }
      }
      return (
        images: images,
        tooLarge: tooLarge,
        unreadable: unreadable,
        extra: extra,
      );
    } on Exception catch (e) {
      throw BillPickException(switch (e) {
        PlatformException(
          code: 'camera_access_denied' || 'camera_access_restricted',
        ) =>
          'App chưa được dùng máy ảnh. Cho phép trong Cài đặt của máy, hoặc '
              'bấm Chọn ảnh.',
        PlatformException(code: 'no_available_camera') =>
          'Máy này không có app máy ảnh. Bấm Chọn ảnh.',
        _ => 'Không lấy được ảnh. Hãy thử lại.',
      });
    } finally {
      // Thư viện để lại file rỗng khi người dùng thôi chụp, và để lại bản chép
      // của các ảnh khác khi một ảnh hỏng
      await _sweep();
      _open = false;
    }
  }

  @override
  Future<void> clear() async {
    if (_open) return;
    try {
      // Android có thể đã tắt app giữa lúc chụp. Lúc này không còn biết ảnh của
      // ai, đơn nào nên không dùng.
      final lost = await _picker.retrieveLostData();
      for (final file in lost.files ?? const <XFile>[]) {
        await _delete(File(file.path));
      }
    } catch (_) {
      // iOS không có việc này
    }
    await _sweep();
  }

  static Future<void> _delete(File file) async {
    try {
      await file.delete();
      // Android: mỗi ảnh chọn nằm trong một thư mục riêng, trống mới xoá được
      if (_ownFolder.hasMatch(_nameOf(file.parent))) await file.parent.delete();
    } on FileSystemException {
      // Lần dọn sau xoá tiếp
    }
  }

  /// Xoá file tạm của thư viện mà app không có đường dẫn, nhận theo tên.
  Future<void> _sweep() async {
    for (final folder in _folders) {
      try {
        await for (final entry in folder.list(followLinks: false)) {
          final name = _nameOf(entry);
          if (entry is Directory && _ownFolder.hasMatch(name) ||
              entry is File && _ownFile.hasMatch(name)) {
            try {
              await entry.delete(recursive: true);
            } on FileSystemException {
              // Lần dọn sau xoá tiếp
            }
          }
        }
      } on FileSystemException {
        // Không có thư mục
      }
    }
  }

  static const _uuid = '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}';
  static final _ownFolder = RegExp('^$_uuid\$');

  /// Android: ảnh chụp. iOS: mọi ảnh.
  static final _ownFile = RegExp('^($_uuid.*\\.jpg|image_picker_.*)\$');

  static String _nameOf(FileSystemEntity entry) =>
      entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');

  /// Chỉ thư mục riêng của app trên điện thoại. Trên Android thư viện ghi vào
  /// `cache`, còn Dart coi `code_cache` bên cạnh là thư mục tạm.
  static List<Directory> _deviceFolders() {
    if (!Platform.isAndroid && !Platform.isIOS) return const [];
    final temp = Directory.systemTemp;
    return [
      temp,
      if (Platform.isAndroid) Directory('${temp.parent.path}/cache'),
    ];
  }
}
