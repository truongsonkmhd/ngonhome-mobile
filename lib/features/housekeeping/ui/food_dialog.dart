import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/ui/write_dialog.dart';
import '../data/food.dart';

const _maxQuantity = 99;

/// Hộp báo hoặc sửa đồ ăn khách để lại: ghi tay, chọn món, hoặc cả hai.
class FoodDialog extends StatefulWidget {
  const FoodDialog({
    super.key,
    required this.roomCode,
    required this.facilityName,
    required this.current,
    required this.loadItems,
    required this.send,
  });

  final String roomCode;
  final String? facilityName;

  /// Ghi chú lúc mở hộp, null khi phòng chưa có.
  final String? current;
  final Future<List<FoodItem>> Function() loadItems;
  final Future<FoodResult> Function(String note, String idempotencyKey) send;

  @override
  State<FoodDialog> createState() => _FoodDialogState();
}

class _FoodDialogState extends State<FoodDialog> {
  late final _extra = TextEditingController(text: widget.current);
  final _extraFocus = FocusNode();
  final Map<int, int> _quantities = {};
  List<FoodItem>? _items;
  bool _itemsFailed = false;

  /// Đã bấm Lưu khi chưa có nội dung.
  bool _emptyRejected = false;

  /// Nội dung chốt ở lần gửi đầu, mọi lần gửi lại dùng đúng nó.
  String? _sentNote;

  String get _note =>
      _sentNote ??
      composeFoodNote([
        for (final item in _items ?? const <FoodItem>[])
          if (_quantities[item.id] case final quantity?)
            (name: item.name, quantity: quantity),
      ], _extra.text);

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  @override
  void dispose() {
    _extra.dispose();
    _extraFocus.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    List<FoodItem>? items;
    try {
      items = await widget.loadItems();
    } catch (_) {
      // Vẫn ghi tay được
    }
    if (!mounted) return;
    setState(() {
      _items = items;
      _itemsFailed = items == null;
    });
  }

  void _retryItems() {
    setState(() => _itemsFailed = false);
    _loadItems();
  }

  void _setQuantity(int id, int quantity) => setState(() {
    if (quantity == 0) {
      _quantities.remove(id);
    } else {
      _quantities[id] = quantity;
    }
  });

  String? _errorOf(String note) => note.length > foodNoteMaxLength
      ? 'Ghi chú dài ${note.length} ký tự, tối đa $foodNoteMaxLength.'
      : note.isEmpty && _emptyRejected
      ? 'Chọn món hoặc nhập đồ ăn khách báo'
      : null;

  bool _validate() {
    final note = _note;
    if (note.isNotEmpty && note.length <= foodNoteMaxLength) {
      _sentNote = note;
      return true;
    }
    setState(() => _emptyRejected = true);
    // Ô nhập mang câu lỗi, có thể đang khuất phía trên
    _extraFocus.requestFocus();
    return false;
  }

  @override
  Widget build(BuildContext context) => WriteDialog(
    title: widget.current == null
        ? 'Khách có đồ ăn, phòng ${widget.roomCode}'
        : 'Sửa đồ ăn phòng ${widget.roomCode}',
    facilityName: widget.facilityName,
    submitLabel: 'Lưu',
    validate: _validate,
    send: (idempotencyKey) => widget.send(_note, idempotencyKey),
    content: _content,
  );

  Widget _content(bool locked) {
    final items = _items;
    final note = _note;
    const heading = TextStyle(fontWeight: FontWeight.w600);
    return SizedBox(
      width: double.maxFinite,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const Text('Không tính tiền vào đơn.'),
          TextField(
            controller: _extra,
            focusNode: _extraFocus,
            enabled: !locked,
            minLines: 1,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Đồ ăn khách báo',
              errorText: _errorOf(note),
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (_itemsFailed) ...[
            const Text(
              'Chưa tải được danh mục món. Bạn vẫn ghi tay được.',
              style: TextStyle(color: AppColors.warningText),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: locked ? null : _retryItems,
                child: const Text('Thử lại'),
              ),
            ),
          ] else if (items == null)
            const Text('Đang tải danh mục món…')
          else if (items.isNotEmpty) ...[
            const Text('Chọn món', style: heading),
            for (final item in items)
              _FoodItemRow(
                name: item.name,
                quantity: _quantities[item.id] ?? 0,
                onChanged: locked
                    ? null
                    : (quantity) => _setQuantity(item.id, quantity),
              ),
          ],
          if (note.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Ghi chú sẽ lưu', style: heading),
                Text(note),
              ],
            ),
        ],
      ),
    );
  }
}

class _FoodItemRow extends StatelessWidget {
  const _FoodItemRow({
    required this.name,
    required this.quantity,
    required this.onChanged,
  });

  final String name;
  final int quantity;

  /// Null khi đã gửi, không đổi được nữa.
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return Wrap(
      // Chữ lớn thì các nút xuống dòng, tên món không bị ép
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(name),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: onChanged == null || quantity == 0
                  ? null
                  : () => onChanged(quantity - 1),
              icon: Icon(Icons.remove, semanticLabel: 'Bớt $name'),
            ),
            Text('$quantity', semanticsLabel: 'Số lượng $name: $quantity'),
            IconButton(
              onPressed: onChanged == null || quantity == _maxQuantity
                  ? null
                  : () => onChanged(quantity + 1),
              icon: Icon(Icons.add, semanticLabel: 'Thêm $name'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Hộp xác nhận đã xử lý đồ ăn: nêu nguyên văn ghi chú sắp xoá.
class ClearFoodDialog extends StatelessWidget {
  const ClearFoodDialog({
    super.key,
    required this.roomCode,
    required this.facilityName,
    required this.note,
    required this.send,
  });

  final String roomCode;
  final String? facilityName;
  final String note;
  final Future<FoodResult> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) => WriteDialog(
    title: 'Xác nhận đã xử lý đồ ăn',
    facilityName: facilityName,
    submitLabel: 'Đã xử lý',
    send: send,
    content: (_) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        // Danh sách có thể nhảy lúc chạm: hộp phải cho biết là phòng nào
        Text('Phòng $roomCode'),
        Text(note, style: const TextStyle(fontWeight: FontWeight.w600)),
        const Text('Ghi chú sẽ được xoá khỏi thẻ phòng.'),
      ],
    ),
  );
}
