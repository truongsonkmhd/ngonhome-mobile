import 'package:flutter/material.dart';

/// Bảng màu Thủy - Kim, lấy đúng giá trị từ web/src/styles/tokens.css.
/// Màu web dùng color-mix thì ghi mã đã tính sẵn.
abstract final class AppColors {
  // Thủy: xanh nước, đen
  static const Color thuy950 = Color(0xFF07121F);
  static const Color thuy900 = Color(0xFF0B1F3A);
  static const Color thuy700 = Color(0xFF12355B);
  static const Color thuy500 = Color(0xFF1F6FB2);
  static const Color thuy300 = Color(0xFF7FB6E6);
  static const Color thuy100 = Color(0xFFE3F0FB);

  // Kim: trắng, bạc, xám
  static const Color kim0 = Color(0xFFFFFFFF);
  static const Color kim50 = Color(0xFFF6F7F9);
  static const Color kim100 = Color(0xFFECEFF3);
  static const Color kim200 = Color(0xFFD9DEE5);
  static const Color kim400 = Color(0xFFA7B0BC);
  static const Color kim600 = Color(0xFF6B7480);
  static const Color kim800 = Color(0xFF3A414B);

  // Ánh kim: chỉ làm điểm nhấn, không dùng làm màu chữ trên nền sáng
  static const Color anhKim = Color(0xFFB8973A);
  static const Color anhKimNhat = Color(0xFFF3ECD6);

  // Tên theo công dụng
  static const Color primary = thuy900;
  static const Color accent = thuy500;
  static const Color background = kim50;
  static const Color surface = kim0;
  static const Color border = kim200;
  static const Color text = thuy950;
  static const Color textMuted = Color(0xFF616975);
  static const Color error = Color(0xFFA6332B);

  // Trạng thái: nền nhạt, chữ đậm (tương phản từ 4,5:1), viền.
  // Luôn đi kèm chữ hoặc biểu tượng.
  static const Color infoBackground = thuy100;
  static const Color infoText = thuy700;
  static const Color infoBorder = thuy300;

  static const Color okBackground = Color(0xFFE6F1F1);
  static const Color okText = Color(0xFF125A60);
  static const Color okBorder = Color(0xFFA1CBCA);

  static const Color warningBackground = anhKimNhat;
  static const Color warningText = Color(0xFF474432);
  static const Color warningBorder = anhKim;

  static const Color errorBackground = Color(0xFFFAEFED);
  static const Color errorText = error;
  static const Color errorBorder = Color(0xFFE1AEA7);

  static const Color neutralBackground = kim100;
  static const Color neutralText = kim800;
  static const Color neutralBorder = kim200;
}

const ColorScheme _colorScheme = ColorScheme(
  brightness: Brightness.light,
  primary: AppColors.primary,
  onPrimary: AppColors.kim0,
  primaryContainer: AppColors.thuy100,
  onPrimaryContainer: AppColors.thuy900,
  secondary: AppColors.accent,
  onSecondary: AppColors.kim0,
  secondaryContainer: AppColors.thuy100,
  onSecondaryContainer: AppColors.thuy900,
  tertiary: AppColors.warningText,
  onTertiary: AppColors.kim0,
  tertiaryContainer: AppColors.warningBackground,
  onTertiaryContainer: AppColors.warningText,
  error: AppColors.error,
  onError: AppColors.kim0,
  errorContainer: AppColors.errorBackground,
  onErrorContainer: AppColors.errorText,
  surface: AppColors.surface,
  onSurface: AppColors.text,
  surfaceDim: AppColors.kim200,
  surfaceBright: AppColors.kim0,
  surfaceContainerLowest: AppColors.kim0,
  surfaceContainerLow: AppColors.kim50,
  surfaceContainer: AppColors.kim50,
  surfaceContainerHigh: AppColors.kim100,
  surfaceContainerHighest: AppColors.kim100,
  onSurfaceVariant: AppColors.textMuted,
  // Viền ô nhập, nút: đậm hơn viền trang trí để nhìn rõ (từ 3:1).
  outline: AppColors.kim600,
  outlineVariant: AppColors.border,
  shadow: AppColors.thuy950,
  scrim: AppColors.thuy950,
  inverseSurface: AppColors.thuy950,
  onInverseSurface: AppColors.kim0,
  inversePrimary: AppColors.thuy300,
  surfaceTint: Colors.transparent,
);

/// Vùng chạm tối thiểu 48 dp. Chỉ là mức tối thiểu nên chữ phóng to vẫn nở.
const Size _minTouchSize = Size(48, 48);

const BorderRadius _controlRadius = BorderRadius.all(Radius.circular(8));
const RoundedRectangleBorder _controlShape = RoundedRectangleBorder(
  borderRadius: _controlRadius,
);

const BorderRadius _cardRadius = BorderRadius.all(Radius.circular(12));
const RoundedRectangleBorder _cardShape = RoundedRectangleBorder(
  borderRadius: _cardRadius,
  side: BorderSide(color: AppColors.border),
);

/// Giao diện sáng Material 3 dùng cho cả app.
ThemeData buildAppTheme() {
  return ThemeData(
    useMaterial3: true,
    colorScheme: _colorScheme,
    scaffoldBackgroundColor: AppColors.background,
    // Đặt cứng để mọi nền tảng đều giữ vùng chạm 48 dp.
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    appBarTheme: const AppBarThemeData(
      backgroundColor: AppColors.primary,
      foregroundColor: AppColors.kim0,
      iconTheme: IconThemeData(color: AppColors.kim0, size: 24),
      actionsIconTheme: IconThemeData(color: AppColors.kim0, size: 24),
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: const CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: _cardShape,
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.border,
      space: 1,
      thickness: 1,
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      filled: true,
      fillColor: AppColors.surface,
      // Đủ dòng để câu lỗi không bị cắt khi chữ phóng to.
      errorMaxLines: 5,
      helperMaxLines: 5,
      border: OutlineInputBorder(borderRadius: _controlRadius),
      enabledBorder: OutlineInputBorder(
        borderRadius: _controlRadius,
        borderSide: BorderSide(color: AppColors.kim600),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: _controlRadius,
        borderSide: BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: _controlRadius,
        borderSide: BorderSide(color: AppColors.accent, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: _controlRadius,
        borderSide: BorderSide(color: AppColors.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: _controlRadius,
        borderSide: BorderSide(color: AppColors.error, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: _minTouchSize,
        shape: _controlShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: _minTouchSize,
        shape: _controlShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accent,
        minimumSize: _minTouchSize,
        shape: _controlShape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: _minTouchSize),
    ),
    // Chip lấy vùng chạm 48 dp từ materialTapTargetSize ở trên.
    chipTheme: const ChipThemeData(shape: _controlShape),
    popupMenuTheme: const PopupMenuThemeData(
      color: AppColors.surface,
      shape: _cardShape,
    ),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface),
    datePickerTheme: const DatePickerThemeData(
      backgroundColor: AppColors.surface,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.accent,
    ),
  );
}
