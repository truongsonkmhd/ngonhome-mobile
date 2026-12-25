import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ngonhome_mobile/features/payments/data/bill_picker.dart';
import 'package:ngonhome_mobile/features/payments/data/bill_repository.dart';

import 'bill_test_support.dart';

const _uuid = '0b0e7a52-1111-4222-8333-444455556666';

/// Ghi file như bản Android của thư viện.
class _FakePicker extends Fake implements ImagePicker {
  Future<List<XFile>> Function() onOpen = () async => [];
  Future<LostDataResponse> Function() onLost = () async =>
      LostDataResponse.empty();
  final List<(ImageSource, int?, bool)> calls = [];

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    expect([maxWidth, maxHeight, imageQuality], everyElement(isNull));
    calls.add((source, null, requestFullMetadata));
    return (await onOpen()).firstOrNull;
  }

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) {
    expect([maxWidth, maxHeight, imageQuality], everyElement(isNull));
    calls.add((ImageSource.gallery, limit, requestFullMetadata));
    return onOpen();
  }

  @override
  Future<LostDataResponse> retrieveLostData() => onLost();
}

void main() {
  late Directory cache;
  late _FakePicker plugin;
  late DeviceBillPicker picker;

  setUp(() {
    cache = Directory.systemTemp.createTempSync('bill-test-');
    addTearDown(() => cache.deleteSync(recursive: true));
    plugin = _FakePicker();
    picker = DeviceBillPicker(
      picker: plugin,
      tempFolders: [cache, Directory('${cache.path}/khong-co')],
    );
  });

  XFile put(String path, List<int> bytes) {
    final file = File('${cache.path}/$path')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    return XFile(file.path);
  }

  String folder(int i) => _uuid.replaceFirst('0', '$i');
  List<String> left() => [
    for (final f in cache.listSync(recursive: true))
      f.path.substring(cache.path.length + 1),
  ];
  final throwsPick = throwsA(isA<BillPickException>());

  test(
    'chụp: nguyên byte, không xin thông tin đầy đủ, xoá file (B8)',
    () async {
      plugin.onOpen = () async => [put('$_uuid.jpg', jpeg(1))];
      final picked = await picker.camera();
      expect(picked.images, [jpeg(1)]);
      expect(plugin.calls, [(ImageSource.camera, null, false)]);
      expect(left(), isEmpty);
    },
  );

  test('chọn nhiều: đúng thứ tự, xoá cả thư mục riêng (B8)', () async {
    plugin.onOpen = () async => [
      for (var i = 1; i < 4; i++) put('${folder(i)}/ten goc.jpg', jpeg(i)),
    ];
    final picked = await picker.gallery(limit: 5);
    expect(picked.images, [jpeg(1), jpeg(2), jpeg(3)]);
    expect(plugin.calls, [(ImageSource.gallery, 5, false)]);
    expect(left(), isEmpty);
  });

  test('máy bỏ qua giới hạn: tự cắt, file thừa cũng xoá', () async {
    plugin.onOpen = () async => [
      for (var i = 1; i < 5; i++) put('${folder(i)}/a.jpg', jpeg(i)),
    ];
    final picked = await picker.gallery(limit: 2);
    expect(picked.images, [jpeg(1), jpeg(2)]);
    expect(picked.extra, 2);
    expect(left(), isEmpty);
  });

  test(
    'quá 10 MB, mất file: bỏ ảnh đó, giữ ảnh kia; đúng 10 MB thì nhận',
    () async {
      plugin.onOpen = () async => [
        put('${folder(1)}/a.jpg', Uint8List(maxBillBytes + 1)),
        XFile('${cache.path}/${folder(2)}/khong-co.jpg'),
        put('${folder(3)}/b.jpg', Uint8List(maxBillBytes)),
      ];
      final picked = await picker.gallery(limit: 10);
      expect(picked.images.single, hasLength(maxBillBytes));
      expect((picked.tooLarge, picked.unreadable, picked.extra), (1, 1, 0));
      expect(left(), isEmpty);
    },
  );

  test('thôi chụp: trả rỗng, xoá file rỗng thư viện để lại (B7, B8)', () async {
    plugin.onOpen = () async {
      put('$_uuid.jpg', []);
      return [];
    };
    expect((await picker.camera()).images, isEmpty);
    expect(left(), isEmpty);
  });

  test('một ảnh hỏng: báo lỗi, xoá bản chép của các ảnh kia (B8)', () async {
    plugin.onOpen = () async {
      put('${folder(1)}/a.jpg', jpeg(1));
      throw PlatformException(code: 'missing_valid_image_uri');
    };
    await expectLater(picker.gallery(limit: 3), throwsPick);
    expect(left(), isEmpty);
  });

  test('từ chối máy ảnh, không có máy ảnh, lỗi lạ: câu riêng (B7)', () async {
    for (final (error, text) in <(Exception, String)>[
      (PlatformException(code: 'camera_access_denied'), 'Cài đặt'),
      (PlatformException(code: 'camera_access_restricted'), 'Cài đặt'),
      (PlatformException(code: 'no_available_camera'), 'không có app'),
      (PlatformException(code: 'la', message: 'duong/dan'), 'thử lại'),
      (MissingPluginException('duong/dan'), 'thử lại'),
    ]) {
      plugin.onOpen = () async => throw error;
      await expectLater(
        picker.camera(),
        throwsA(
          isA<BillPickException>()
              .having((e) => e.message, 'message', contains(text))
              .having((e) => e.message, 'message', isNot(contains('duong'))),
        ),
      );
    }
  });

  test(
    'dọn: xoá ảnh lấy lại được và file sót, không đụng file khác (B8)',
    () async {
      final lost = put('${folder(1)}/a.jpg', jpeg(1));
      put('${folder(2)}/b.jpg', jpeg(2));
      put('$_uuid.jpg', []);
      put('image_picker_ABC.png', png(1));
      put('khac/giu.jpg', [1]);
      put('giu.jpg', [1]);
      plugin.onLost = () async =>
          LostDataResponse(file: lost, files: [lost], type: RetrieveType.image);
      await picker.clear();
      expect(left()..sort(), hasLength(3));
      expect(File('${cache.path}/khac/giu.jpg').existsSync(), isTrue);
      expect(File('${cache.path}/giu.jpg').existsSync(), isTrue);
    },
  );

  test('dọn khi thư viện không hỗ trợ (iOS): vẫn xoá file sót', () async {
    put('image_picker_ABC.jpg', jpeg(1));
    plugin.onLost = () async => throw UnimplementedError();
    await picker.clear();
    expect(left(), isEmpty);
  });

  test('dọn khi đang chọn: không xoá ảnh sắp đọc', () async {
    plugin.onOpen = () async {
      final file = put('${folder(1)}/a.jpg', jpeg(1));
      await picker.clear();
      return [file];
    };
    expect((await picker.gallery(limit: 2)).images, [jpeg(1)]);
    expect(left(), isEmpty);
  });

  test('không biết thư mục tạm: file được trả về vẫn bị xoá (B8)', () async {
    picker = DeviceBillPicker(picker: plugin, tempFolders: const []);
    plugin.onOpen = () async => [
      put('${folder(1)}/a.jpg', jpeg(1)),
      put('${folder(2)}/b.jpg', Uint8List(maxBillBytes + 1)),
      put('${folder(3)}/c.jpg', jpeg(3)),
    ];
    expect((await picker.gallery(limit: 1)).images, [jpeg(1)]);
    expect(left(), isEmpty);
  });

  test('lượt trước chưa xong: không mở lượt mới, không lẫn ảnh', () async {
    final gate = Completer<void>();
    plugin.onOpen = () async {
      await gate.future;
      return [put('${folder(1)}/a.jpg', jpeg(1))];
    };
    final first = picker.gallery(limit: 2);
    await expectLater(picker.gallery(limit: 2), throwsPick);
    await expectLater(picker.camera(), throwsPick);
    expect(plugin.calls, hasLength(1));
    gate.complete();
    expect((await first).images, [jpeg(1)]);
    expect(left(), isEmpty);
    expect((await picker.gallery(limit: 2)).images, [jpeg(1)]);
  });

  test('nhận kiểu theo nội dung, không theo tên (B10)', () {
    expect(BillImageType.of(jpeg(1)), BillImageType.jpeg);
    expect(BillImageType.of(png(1)), BillImageType.png);
    expect(BillImageType.of(webp(1)), BillImageType.webp);
    for (final bytes in [
      heic,
      Uint8List(0),
      Uint8List.fromList([0xFF, 0xD8]),
      Uint8List.fromList([
        ...'RIFF'.codeUnits,
        0,
        0,
        0,
        0,
        ...'WAVE'.codeUnits,
      ]),
      Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
    ]) {
      expect(BillImageType.of(bytes), isNull);
    }
  });
}
