import 'package:flutter/material.dart';
import 'windows_desktop.dart';

class DesktopChoiceRow<T> extends StatelessWidget {
  final String title;
  final T selected;
  final Iterable<T> choices;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;

  const DesktopChoiceRow({
    super.key,
    required this.title,
    required this.selected,
    required this.choices,
    required this.label,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 15, bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.w500)),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final choice in choices)
                  ChoiceChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 24),
                      child: Text(label(choice), textAlign: TextAlign.center),
                    ),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    showCheckmark: false,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    selected: selected == choice,
                    selectedColor:
                        WindowsDesktop.accent(context).withOpacity(.12),
                    backgroundColor: Colors.transparent,
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(
                        color: selected == choice
                            ? WindowsDesktop.accent(context).withOpacity(.45)
                            : WindowsDesktop.line(context)),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: selected == choice
                          ? FontWeight.w600
                          : FontWeight.normal,
                      color: selected == choice
                          ? WindowsDesktop.accent(context)
                          : onChanged == null
                              ? null
                              : colors.onSurface,
                    ),
                    shape: RoundedRectangleBorder(
                        borderRadius: WindowsDesktop.radius),
                    onSelected: onChanged == null
                        ? null
                        : (value) {
                            if (value) onChanged!(choice);
                          },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
