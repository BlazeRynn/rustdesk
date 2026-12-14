import 'package:flutter/material.dart';

import 'windows_desktop.dart';

class SettingsDisclosure extends StatefulWidget {
  const SettingsDisclosure(
      {super.key, required this.label, required this.builder});

  final String label;
  final WidgetBuilder builder;

  @override
  State<SettingsDisclosure> createState() => _SettingsDisclosureState();
}

class _SettingsDisclosureState extends State<SettingsDisclosure> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: TextButton(
          onPressed: () => setState(() => expanded = !expanded),
          child: Row(children: [
            Expanded(child: Text(widget.label)),
            Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 18),
          ]),
        ),
      ),
      if (expanded) widget.builder(context),
    ]);
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection(
      {super.key, required this.title, required this.children, this.actions});

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(1, 10, 1, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 15, right: 15, bottom: 4),
            child: Row(children: [
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600))),
              if (actions != null)
                Expanded(
                  child: Wrap(alignment: WrapAlignment.end, children: actions!),
                ),
            ]),
          ),
          Divider(
              height: 1,
              indent: 15,
              endIndent: 15,
              color: WindowsDesktop.line(context)),
          const SizedBox(height: 4),
          for (final child in children)
            Padding(padding: const EdgeInsets.only(right: 15), child: child),
        ],
      ),
    );
  }
}

class SettingsDropdown extends StatelessWidget {
  const SettingsDropdown({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onChanged != null;
    final ink = theme.colorScheme.onSurface;
    final textStyle = theme.textTheme.bodyMedium!.copyWith(fontSize: 12);
    final foreground = enabled ? ink : ink.withOpacity(.52);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: LayoutBuilder(builder: (context, bounds) {
          return PopupMenuButton<int>(
            enabled: enabled,
            tooltip: labels[selected],
            onSelected: onChanged,
            position: PopupMenuPosition.under,
            constraints: BoxConstraints.tightFor(width: bounds.maxWidth),
            elevation: 3,
            shape: RoundedRectangleBorder(
                side: BorderSide(color: WindowsDesktop.line(context)),
                borderRadius: WindowsDesktop.radius),
            itemBuilder: (context) => [
              for (var i = 0; i < labels.length; i++)
                PopupMenuItem<int>(
                  value: i,
                  height: 28,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(children: [
                    Expanded(
                      child: Text(labels[i], style: textStyle),
                    ),
                    if (i == selected)
                      Icon(Icons.check,
                          size: 14, color: WindowsDesktop.accent(context)),
                  ]),
                ),
            ],
            child: Container(
              constraints: const BoxConstraints(minHeight: 26),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: enabled ? null : ink.withOpacity(.035),
                border: Border.all(color: ink.withOpacity(enabled ? .23 : .12)),
                borderRadius: WindowsDesktop.radius,
              ),
              child: Row(children: [
                Expanded(
                  child: Text(labels[selected],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textStyle.copyWith(color: foreground)),
                ),
                Icon(Icons.expand_more, size: 15, color: foreground),
              ]),
            ),
          );
        }),
      ),
    );
  }
}

class SettingSwitch extends StatelessWidget {
  static final _light = ThemeData.light(useMaterial3: true);
  static final _dark = ThemeData.dark(useMaterial3: true);

  const SettingSwitch(
      {super.key,
      required this.label,
      required this.value,
      required this.onChanged,
      this.trailing,
      this.leading});

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? trailing;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: InkWell(
        borderRadius: WindowsDesktop.radius,
        canRequestFocus: false,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 26),
          child: Padding(
            padding: const EdgeInsets.only(left: 7, top: 2, bottom: 2),
            child: Row(children: [
              if (leading != null) leading!,
              Expanded(
                  child: Row(children: [
                Flexible(
                    child: Text(label,
                        style: TextStyle(
                            color: onChanged == null
                                ? theme.disabledColor
                                : null))),
                if (trailing != null) trailing!,
              ])),
              const SizedBox(width: 8),
              Semantics(
                label: label,
                child: SizedBox(
                  width: 34,
                  height: 20,
                  child: FittedBox(
                    child: Theme(
                      data:
                          theme.brightness == Brightness.dark ? _dark : _light,
                      child: Switch(
                        value: value,
                        onChanged: onChanged,
                        thumbColor: WidgetStateProperty.resolveWith((states) {
                          if (states.contains(WidgetState.selected)) {
                            return Colors.white;
                          }
                          return ink.withOpacity(
                              states.contains(WidgetState.disabled)
                                  ? .32
                                  : .62);
                        }),
                        trackColor: WidgetStateProperty.resolveWith((states) {
                          final disabled =
                              states.contains(WidgetState.disabled);
                          if (states.contains(WidgetState.selected)) {
                            return disabled
                                ? ink.withOpacity(.32)
                                : WindowsDesktop.action;
                          }
                          return ink.withOpacity(disabled ? .02 : .04);
                        }),
                        trackOutlineColor:
                            WidgetStateProperty.resolveWith((states) {
                          if (states.contains(WidgetState.selected)) {
                            return Colors.transparent;
                          }
                          return ink.withOpacity(
                              states.contains(WidgetState.disabled) ? .2 : .38);
                        }),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class SettingsNavigationItem extends StatelessWidget {
  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 540;

  const SettingsNavigationItem(
      {super.key,
      required this.label,
      required this.icon,
      required this.selected,
      required this.onTap});

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = WindowsDesktop.accent(context);
    final compact = isCompact(context);
    return Semantics(
      selected: selected,
      button: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Material(
          color: selected ? accent.withOpacity(.10) : Colors.transparent,
          borderRadius: WindowsDesktop.radius,
          child: Tooltip(
            message: label,
            child: InkWell(
              onTap: onTap,
              borderRadius: WindowsDesktop.radius,
              child: SizedBox(
                height: 29,
                child: Row(children: [
                  Container(
                    width: 3,
                    height: 16,
                    decoration: BoxDecoration(
                        color: selected ? accent : null,
                        borderRadius: WindowsDesktop.radius),
                  ),
                  const SizedBox(width: 7),
                  Icon(icon, size: 15, color: selected ? accent : null),
                  if (!compact) ...[
                    const SizedBox(width: 7),
                    Expanded(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.normal))),
                    const SizedBox(width: 5),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
