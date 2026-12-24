import 'package:flutter/material.dart';

/// Số khách, có nút bớt và thêm.
class GuestCounter extends StatelessWidget {
  const GuestCounter({
    super.key,
    required this.guests,
    required this.min,
    required this.max,
    this.enabled = true,
    required this.onChanged,
  });

  final int guests;
  final int min;
  final int max;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(child: Text('Số khách', style: text.titleSmall)),
        IconButton(
          tooltip: 'Bớt khách',
          onPressed: !enabled || guests <= min
              ? null
              : () => onChanged(guests - 1),
          icon: const Icon(Icons.remove),
        ),
        Semantics(
          liveRegion: true,
          child: Text(
            '$guests',
            semanticsLabel: '$guests khách',
            style: text.titleMedium,
          ),
        ),
        IconButton(
          tooltip: 'Thêm khách',
          onPressed: !enabled || guests >= max
              ? null
              : () => onChanged(guests + 1),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}
