/// Số không âm có dấu chấm ngăn nghìn: 1250000 thành `1.250.000`.
String groupThousands(int value) =>
    '$value'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');

/// Tiền đồng, ví dụ `550.000 đ`.
String formatDong(int amount) =>
    '${amount < 0 ? '-' : ''}${groupThousands(amount.abs())} đ';
