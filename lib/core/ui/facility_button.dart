import 'package:flutter/material.dart';

import '../../features/checkout_schedule/data/checkout_schedule.dart';

/// Nút cơ sở đang lọc, bấm thì mở bảng chọn. Id null là tất cả cơ sở.
class FacilityButton extends StatelessWidget {
  const FacilityButton({
    super.key,
    required this.selectedId,
    required this.nameOf,
    required this.activeFacilities,
    required this.onSelected,
  });

  final int? selectedId;
  final String Function(int id) nameOf;

  /// Đọc lúc mở bảng, không phải lúc dựng nút.
  final List<Facility> Function() activeFacilities;
  final ValueChanged<int?> onSelected;

  Future<void> _pick(BuildContext context) async {
    // Bọc trong record để phân biệt "Tất cả" với đóng bảng mà không chọn
    final picked = await showModalBottomSheet<({int? id})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          for (final (id, name) in [
            (null, 'Tất cả cơ sở'),
            for (final f in activeFacilities()) (f.id, f.name),
          ])
            ListTile(
              title: Text(name),
              selected: id == selectedId,
              trailing: id == selectedId ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop((id: id)),
            ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    onSelected(picked.id);
  }

  @override
  Widget build(BuildContext context) {
    final id = selectedId;
    final name = id == null ? 'Tất cả cơ sở' : nameOf(id);
    return OutlinedButton.icon(
      onPressed: () => _pick(context),
      icon: const Icon(Icons.apartment_outlined),
      label: Text(name, semanticsLabel: '$name. Chọn cơ sở'),
    );
  }
}
