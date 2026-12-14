import 'dart:async';

import 'package:flutter/material.dart';

/// Keeps the reveal target on the same edge and at the same alignment as the bar.
class AutoHideToolbar extends StatefulWidget {
  const AutoHideToolbar({
    super.key,
    required this.horizontal,
    required this.collapsed,
    required this.pinned,
    required this.dragging,
    required this.onCollapse,
    required this.builder,
  });

  final bool horizontal;
  final bool collapsed;
  final bool pinned;
  final bool dragging;
  final ValueChanged<bool> onCollapse;
  final WidgetBuilder builder;

  static AutoHideToolbarState? of(BuildContext context) =>
      context.findAncestorStateOfType<AutoHideToolbarState>();

  @override
  AutoHideToolbarState createState() => AutoHideToolbarState();
}

class AutoHideToolbarState extends State<AutoHideToolbar> {
  Timer? _timer;
  bool _hovering = false;
  bool _menuOpen = false;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(AutoHideToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.collapsed != oldWidget.collapsed ||
        widget.pinned != oldWidget.pinned ||
        widget.dragging != oldWidget.dragging) {
      if (widget.collapsed) {
        _hovering = false;
        _menuOpen = false;
      }
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!mounted ||
        widget.collapsed ||
        widget.pinned ||
        widget.dragging ||
        _hovering ||
        _menuOpen) return;
    _timer = Timer(const Duration(milliseconds: 1200), () {
      widget.onCollapse(true);
    });
  }

  // Flutter renders submenus in an overlay outside the bar's MouseRegion.
  void menuOpened() {
    _menuOpen = true;
    _schedule();
  }

  void menuClosed() {
    _menuOpen = false;
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.collapsed) {
      return MouseRegion(
        onHover: (_) => widget.onCollapse(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onCollapse(false),
          child: SizedBox(
            width: widget.horizontal ? 180 : 5,
            height: widget.horizontal ? 5 : 180,
          ),
        ),
      );
    }
    return MouseRegion(
      onEnter: (_) {
        _hovering = true;
        _schedule();
      },
      onExit: (_) {
        _hovering = false;
        _schedule();
      },
      child: Builder(builder: widget.builder),
    );
  }
}
