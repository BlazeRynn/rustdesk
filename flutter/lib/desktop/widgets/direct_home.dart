import 'package:flutter/material.dart';
import 'windows_desktop.dart';

class LocalAccessBar extends StatefulWidget {
  const LocalAccessBar({
    super.key,
    required this.status,
    required this.label,
    required this.details,
    this.settings,
  });

  final Widget status;
  final String label;
  final WidgetBuilder details;
  final Widget? settings;

  @override
  State<LocalAccessBar> createState() => _LocalAccessBarState();
}

class _LocalAccessBarState extends State<LocalAccessBar> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Divider(height: 1, color: WindowsDesktop.line(context)),
        if (expanded)
          ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .30),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: widget.details(context),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 7, 2),
          child: Row(children: [
            Expanded(child: widget.status),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: expanded
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: () => setState(() => expanded = !expanded),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.desktop_windows_outlined, size: 16),
                const SizedBox(width: 7),
                Text(widget.label, style: const TextStyle(fontSize: 12)),
                const SizedBox(width: 4),
                Icon(expanded ? Icons.expand_more : Icons.expand_less,
                    size: 17),
              ]),
            ),
            if (widget.settings != null) widget.settings!,
          ]),
        ),
      ]),
    );
  }
}

class DeviceGrid extends StatelessWidget {
  const DeviceGrid({super.key, required this.count, required this.itemBuilder});

  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      const gap = 8.0;
      final columns = ((constraints.maxWidth + gap) / (122 + gap)).floor().clamp(1, 16);
      final width = (constraints.maxWidth + gap) / columns - gap;
      final previewHeight = (width * .47).clamp(54.0, 76.0);
      return GridView.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisExtent: previewHeight + 26,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
        ),
        itemCount: count,
        itemBuilder: itemBuilder,
      );
    });
  }
}
