import 'package:flutter/material.dart';

class WindowsDesktop extends StatelessWidget {
  const WindowsDesktop({super.key, required this.child});

  final Widget child;

  static Color canvas(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff202124)
          : const Color(0xfff5f6f8);

  static Color line(BuildContext context) =>
      Theme.of(context).colorScheme.onSurface.withOpacity(.11);

  static Color accent(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff83caff)
          : const Color(0xff0067c0);

  static const action = Color(0xff0067c0);
  static const radius = BorderRadius.all(Radius.circular(4));

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final text = base.textTheme;
    final tone = accent(context);
    const style = TextStyle(
        fontSize: 12,
        fontFamily: 'Segoe UI',
        fontFamilyFallback: ['Microsoft YaHei UI', 'Microsoft YaHei']);
    const shape = RoundedRectangleBorder(borderRadius: radius);
    return Theme(
      data: base.copyWith(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        dividerColor: line(context),
        hoverColor: tone.withOpacity(.065),
        focusColor: tone.withOpacity(.12),
        textTheme: text.copyWith(
          bodyMedium: text.bodyMedium?.merge(style),
          titleMedium: text.titleMedium?.merge(style),
          labelLarge: text.labelLarge?.merge(style),
        ),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
          foregroundColor: tone,
          minimumSize: const Size(28, 34),
          shape: shape,
        )),
        elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: action,
          minimumSize: const Size(60, 34),
          elevation: 0,
          shape: shape,
        )),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
          foregroundColor: tone,
          minimumSize: const Size(60, 34),
          shape: shape,
        )),
        inputDecorationTheme: base.inputDecorationTheme.copyWith(
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          border: const OutlineInputBorder(borderRadius: radius),
        ),
      ),
      child: DefaultTextStyle.merge(style: style, child: child),
    );
  }
}
