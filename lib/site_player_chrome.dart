import 'dart:async';

import 'package:flutter/material.dart';

/// 動画領域の寸法を変えずに、操作部だけを重ねて表示する。
class SitePlayerChrome extends StatefulWidget {
  const SitePlayerChrome({
    super.key,
    required this.immersive,
    required this.pinned,
    required this.top,
    required this.bottom,
    required this.child,
    this.hideAfter = const Duration(seconds: 3),
  });

  final bool immersive;
  final bool pinned;
  final Widget top;
  final Widget bottom;
  final Widget child;
  final Duration hideAfter;

  @override
  State<SitePlayerChrome> createState() => _SitePlayerChromeState();
}

class _SitePlayerChromeState extends State<SitePlayerChrome> {
  Timer? _timer;
  bool _visible = true;
  int _touches = 0;

  @override
  void initState() {
    super.initState();
    _visible = !widget.immersive || widget.pinned;
  }

  @override
  void didUpdateWidget(covariant SitePlayerChrome oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!widget.immersive || widget.pinned) {
      _timer?.cancel();
      _visible = true;
    } else if (!oldWidget.immersive) {
      _timer?.cancel();
      _visible = false;
    } else if (oldWidget.pinned && !widget.pinned) {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _timer?.cancel();

    if (!widget.immersive || widget.pinned || _touches > 0) return;

    _timer = Timer(widget.hideAfter, () {
      if (!mounted || !widget.immersive || widget.pinned || _touches > 0) {
        return;
      }

      setState(() => _visible = false);
    });
  }

  void _activity() {
    if (!mounted) return;

    if (!_visible) {
      setState(() => _visible = true);
    }
    _scheduleHide();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = !widget.immersive || widget.pinned || _visible;

    return MouseRegion(
      onHover: (_) => _activity(),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          _touches++;
          _timer?.cancel();
          _activity();
        },
        onPointerUp: (_) {
          if (_touches > 0) _touches--;
          _scheduleHide();
        },
        onPointerCancel: (_) {
          if (_touches > 0) _touches--;
          _scheduleHide();
        },
        onPointerSignal: (_) => _activity(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !visible,
                child: ExcludeSemantics(
                  excluding: !visible,
                  child: Opacity(
                    key: const ValueKey('site-player-top-opacity'),
                    opacity: visible ? 1 : 0,
                    child: SafeArea(bottom: false, child: widget.top),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !visible,
                child: ExcludeSemantics(
                  excluding: !visible,
                  child: Opacity(
                    key: const ValueKey('site-player-bottom-opacity'),
                    opacity: visible ? 1 : 0,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                      ),
                      child: SingleChildScrollView(child: widget.bottom),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
