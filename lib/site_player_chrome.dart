import 'dart:async';

import 'package:flutter/gestures.dart';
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
    this.hideAfter = const Duration(milliseconds: 1500),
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

// player-tap-toggle-v1
class _SitePlayerChromeState extends State<SitePlayerChrome> {
  Timer? _timer;
  bool _visible = true;

  final _pointers = <int>{};
  int? _tapPointer;
  Offset? _tapStart;
  Duration? _tapStartedAt;
  bool _visibleAtTapStart = false;

  bool get _canHide => widget.immersive && !widget.pinned;

  @override
  void initState() {
    super.initState();
    _visible = !widget.immersive || widget.pinned;
  }

  @override
  void didUpdateWidget(covariant SitePlayerChrome oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!_canHide) {
      _timer?.cancel();
      _tapPointer = null;
      _visible = true;
    } else if (!oldWidget.immersive) {
      _timer?.cancel();
      _tapPointer = null;
      _visible = false;
    } else if (oldWidget.pinned != widget.pinned ||
        oldWidget.hideAfter != widget.hideAfter) {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _timer?.cancel();

    if (!_canHide || !_visible || _pointers.isNotEmpty) return;

    _timer = Timer(widget.hideAfter, () {
      if (!mounted || !_canHide || _pointers.isNotEmpty) return;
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

  void _beginInteraction(int pointer) {
    _pointers.add(pointer);
    _timer?.cancel();

    if (_pointers.length > 1) {
      _tapPointer = null;
    }
  }

  void _endInteraction(int pointer) {
    _pointers.remove(pointer);
    _scheduleHide();
  }

  void _playerDown(PointerDownEvent event) {
    final wasIdle = _pointers.isEmpty;

    _beginInteraction(event.pointer);

    if (_canHide && wasIdle && event.buttons == kPrimaryButton) {
      _tapPointer = event.pointer;
      _tapStart = event.position;
      _tapStartedAt = event.timeStamp;
      _visibleAtTapStart = _visible;
    } else {
      _tapPointer = null;
    }
  }

  void _playerMove(PointerMoveEvent event) {
    if (_tapPointer == event.pointer) {
      final start = _tapStart;

      if (start != null && (event.position - start).distance > kTouchSlop) {
        _tapPointer = null;
      }
    }
  }

  void _playerUp(PointerUpEvent event) {
    final start = _tapStart;
    final startedAt = _tapStartedAt;

    final isTap =
        _canHide &&
        _tapPointer == event.pointer &&
        _pointers.length == 1 &&
        start != null &&
        startedAt != null &&
        (event.position - start).distance <= kTouchSlop &&
        event.timeStamp >= startedAt &&
        event.timeStamp - startedAt <= const Duration(milliseconds: 500);

    if (_tapPointer == event.pointer) {
      _tapPointer = null;
    }

    _endInteraction(event.pointer);

    if (isTap) {
      _timer?.cancel();
      setState(() => _visible = !_visibleAtTapStart);
      _scheduleHide();
    } else {
      _scheduleHide();
    }
  }

  void _playerCancel(PointerCancelEvent event) {
    if (_tapPointer == event.pointer) {
      _tapPointer = null;
    }
    _endInteraction(event.pointer);
  }

  Widget _controlInput(Widget child) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) {
      _beginInteraction(event.pointer);
      _activity();
    },
    onPointerUp: (event) => _endInteraction(event.pointer),
    onPointerCancel: (event) => _endInteraction(event.pointer),
    child: child,
  );

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = !_canHide || _visible;

    return MouseRegion(
      onHover: (_) {
        if (_pointers.isEmpty) _activity();
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: (_) => _activity(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ポインターを観測するだけで、サイトの操作は横取りしない。
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _playerDown,
              onPointerMove: _playerMove,
              onPointerUp: _playerUp,
              onPointerCancel: _playerCancel,
              child: widget.child,
            ),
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
                    child: _controlInput(
                      SafeArea(bottom: false, child: widget.top),
                    ),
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
                    child: _controlInput(
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                        ),
                        child: SingleChildScrollView(child: widget.bottom),
                      ),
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
