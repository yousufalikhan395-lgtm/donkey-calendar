import 'package:flutter/material.dart';

/// Donkey Calendar palette.
///
/// Colours are getters because the app supports a runtime light/dark switch.
/// [AppColors.apply] is called from the app shell before each frame, so widgets
/// can keep using `AppColors.text` etc. without a context lookup.
class AppColors {
  static bool _dark = false;
  static bool get isDark => _dark;

  static void apply(bool dark) => _dark = dark;

  static Color get bgTop =>
      _dark ? const Color(0xFF08120E) : const Color(0xFFDCE9FA);
  static Color get bgMid =>
      _dark ? const Color(0xFF0D1914) : const Color(0xFFDFF1E4);
  static Color get bgBottom =>
      _dark ? const Color(0xFF08100C) : const Color(0xFFF2F7F0);
  static Color get bg =>
      _dark ? const Color(0xFF0C1511) : const Color(0xFFEAF3EC);

  static Color get surface =>
      _dark ? const Color(0xFF16221C) : Colors.white;
  static Color get surface2 =>
      _dark ? const Color(0xFF1E2D26) : const Color(0xFFE7F2EA);
  static Color get text =>
      _dark ? const Color(0xFFE9F2ED) : const Color(0xFF21302A);
  static Color get muted =>
      _dark ? const Color(0xFF9BAFA4) : const Color(0xFF7C8C84);
  static Color get accent =>
      _dark ? const Color(0xFF45C486) : const Color(0xFF25935B);
  static Color get accentDark =>
      _dark ? const Color(0xFF2C6B51) : const Color(0xFF1E4A3A);
  /// Foreground green for text/icons (readable on dark surfaces).
  static Color get accentInk => _dark ? accent : accentDark;
  static Color get onAccent => Colors.white;
  static Color get line =>
      _dark ? const Color(0xFF2A3A33) : const Color(0xFFE0E9E3);
  static Color get accentSoft =>
      _dark ? const Color(0xFF1B3128) : const Color(0xFFDDF0E2);
  static Color get accentGlow =>
      _dark ? const Color(0x6645C486) : const Color(0x6625935B);

  static LinearGradient get bgGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [bgTop, bgMid, bgBottom],
      );

  static List<BoxShadow> get cardShadow => [
        BoxShadow(
          color: _dark
              ? const Color(0x66000000)
              : const Color(0x14304A3C),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ];
}

class CategoryStyle {
  final String label;
  final Color bg;
  final Color fg;
  final IconData icon;

  const CategoryStyle({
    required this.label,
    required this.bg,
    required this.fg,
    required this.icon,
  });

  static const academic = CategoryStyle(
    label: 'Academic', bg: Color(0xFFE3EAFB), fg: Color(0xFF3B5BBF), icon: Icons.quiz_outlined);
  static const coding = CategoryStyle(
    label: 'Coding', bg: Color(0xFFD8F0E0), fg: Color(0xFF1E7A46), icon: Icons.code_rounded);
  static const exam = CategoryStyle(
    label: 'Exam', bg: Color(0xFFFBE2D9), fg: Color(0xFFBC4A2C), icon: Icons.school_outlined);
  static const assignment = CategoryStyle(
    label: 'Assignment', bg: Color(0xFFE9E1FA), fg: Color(0xFF6848BE), icon: Icons.assignment_outlined);
  static const personal = CategoryStyle(
    label: 'Personal', bg: Color(0xFFFBEDD2), fg: Color(0xFF9A6A1D), icon: Icons.person_outline_rounded);
  static const other = CategoryStyle(
    label: 'Other', bg: Color(0xFFE7EBE9), fg: Color(0xFF5F6F67), icon: Icons.event_outlined);

  static const Map<String, CategoryStyle> all = {
    'academic': academic,
    'coding': coding,
    'exam': exam,
    'assignment': assignment,
    'personal': personal,
    'other': other,
  };

  static CategoryStyle of(String? category) {
    final base = all[category?.toLowerCase().trim()] ?? other;
    if (!AppColors.isDark) return base;
    // Soften the pastel chips for dark backgrounds.
    return CategoryStyle(
      label: base.label,
      bg: Color.alphaBlend(base.bg.withValues(alpha: 0.16), AppColors.surface),
      fg: Color.lerp(base.fg, Colors.white, 0.45)!,
      icon: base.icon,
    );
  }

  static String normalize(String? category) {
    final c = category?.toLowerCase().trim() ?? '';
    return all.containsKey(c) ? c : 'other';
  }

  static List<String> get names => all.keys.toList();
}

/// Uppercased, letter-spaced eyebrow label.
TextStyle eyebrowStyle(BuildContext context, {Color? color}) => TextStyle(
      fontFamily: 'Inter',
      fontSize: 11,
      height: 1.4,
      fontWeight: FontWeight.w500,
      letterSpacing: 2,
      color: color ?? AppColors.muted,
    );

/// Instrument Serif italic accent.
TextStyle get serifEm => TextStyle(
      fontFamily: 'InstrumentSerif',
      fontStyle: FontStyle.italic,
      fontWeight: FontWeight.w400,
      color: AppColors.accent,
    );

ThemeData buildAppTheme({bool dark = false}) {
  AppColors.apply(dark);

  final scheme = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: AppColors.accent,
    onPrimary: AppColors.onAccent,
    secondary: AppColors.accentDark,
    onSecondary: Colors.white,
    surface: AppColors.surface,
    onSurface: AppColors.text,
    onSurfaceVariant: AppColors.muted,
    outline: AppColors.line,
    error: const Color(0xFFD26A4C),
    onError: Colors.white,
    surfaceContainerHighest: AppColors.surface2,
  );

  final textTheme = TextTheme(
    displaySmall: TextStyle(
        fontFamily: 'Inter',
        fontSize: 30,
        height: 1.1,
        letterSpacing: -1.0,
        fontWeight: FontWeight.w700,
        color: AppColors.text),
    headlineSmall: TextStyle(
        fontFamily: 'Inter',
        fontSize: 22,
        height: 1.2,
        letterSpacing: -0.5,
        fontWeight: FontWeight.w700,
        color: AppColors.text),
    titleLarge: TextStyle(
        fontFamily: 'Inter',
        fontSize: 17,
        letterSpacing: -0.3,
        fontWeight: FontWeight.w700,
        color: AppColors.text),
    titleMedium: TextStyle(
        fontFamily: 'Inter',
        fontSize: 15,
        letterSpacing: -0.2,
        fontWeight: FontWeight.w600,
        color: AppColors.text),
    bodyLarge: TextStyle(
        fontFamily: 'Inter', fontSize: 16, height: 1.55, color: AppColors.text),
    bodyMedium: TextStyle(
        fontFamily: 'Inter', fontSize: 14.5, height: 1.5, color: AppColors.text),
    bodySmall: TextStyle(
        fontFamily: 'Inter', fontSize: 13, height: 1.45, color: AppColors.muted),
    labelLarge: TextStyle(
        fontFamily: 'Inter',
        fontSize: 14,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: AppColors.text),
    labelSmall: TextStyle(
        fontFamily: 'Inter',
        fontSize: 10.5,
        fontWeight: FontWeight.w500,
        letterSpacing: 1.6,
        color: AppColors.muted),
  ).apply(bodyColor: AppColors.text, displayColor: AppColors.text);

  final inputBorder = OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(24)),
    borderSide: BorderSide(color: AppColors.line),
  );
  final inputBorderFocused = OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(24)),
    borderSide: BorderSide(color: AppColors.accent, width: 1.4),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    fontFamily: 'Inter',
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.bg,
    splashFactory: InkSparkle.splashFactory,
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      iconTheme: IconThemeData(color: AppColors.text, size: 22),
      titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 17,
          letterSpacing: -0.3,
          fontWeight: FontWeight.w700,
          color: AppColors.text),
    ),
    dividerTheme: DividerThemeData(color: AppColors.line, thickness: 1, space: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? AppColors.surface2 : AppColors.accentDark,
      contentTextStyle: textTheme.bodyMedium?.copyWith(fontSize: 14, color: Colors.white),
      actionTextColor: Colors.white,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.line),
      ),
      textStyle: textTheme.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      showDragHandle: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: AppColors.line),
      ),
      titleTextStyle: textTheme.headlineSmall?.copyWith(fontSize: 19),
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: AppColors.muted),
    ),
    listTileTheme: ListTileThemeData(
      textColor: AppColors.text,
      iconColor: AppColors.muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: AppColors.accent),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.accentSoft,
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected) ? AppColors.accentInk : AppColors.muted)),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? AppColors.accentInk : AppColors.muted,
          size: 24)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: textTheme.bodyMedium?.copyWith(color: AppColors.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorderFocused,
      errorBorder: inputBorder,
      focusedErrorBorder: inputBorder,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        disabledBackgroundColor: AppColors.accentSoft,
        disabledForegroundColor: AppColors.muted,
        textStyle: textTheme.labelLarge?.copyWith(color: Colors.white),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
        side: BorderSide.none,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accent,
        textStyle: textTheme.labelLarge,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        side: BorderSide(color: AppColors.line),
        textStyle: textTheme.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: AppColors.muted),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color?>((states) =>
          states.contains(WidgetState.selected) ? AppColors.accent : Colors.transparent),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: BorderSide(color: AppColors.muted),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color?>((states) =>
          states.contains(WidgetState.selected) ? Colors.white : AppColors.muted),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? AppColors.accent : AppColors.line),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: AppColors.accent,
      selectionColor: AppColors.accentSoft,
      selectionHandleColor: AppColors.accent,
    ),
  );
}
