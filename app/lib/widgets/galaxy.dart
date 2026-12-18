import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../theme/themes.dart';

/// One timer, never a vsync-driven 60/120Hz animation. A frozen scene still
/// paints once. TickerMode and OS reduced-motion take precedence over preferences.
class CappedMotion extends StatefulWidget {
  const CappedMotion({super.key, required this.builder,
    this.enabled = true, this.batterySaver = false});
  final Widget Function(BuildContext, double) builder;
  final bool enabled;
  final bool batterySaver;
  @override
  State<CappedMotion> createState() => _CappedMotionState();
}

class _CappedMotionState extends State<CappedMotion> with WidgetsBindingObserver {
  Timer? _timer;
  double _seconds = 0;
  bool _visible = true;
  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _visible = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); _configure(); }
  @override
  void didUpdateWidget(covariant CappedMotion oldWidget) { super.didUpdateWidget(oldWidget); _configure(); }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _configure();
  }
  void _configure() {
    _timer?.cancel();
    if (!_visible || !widget.enabled || !TickerMode.of(context) ||
        MediaQuery.disableAnimationsOf(context) || MediaQuery.of(context).accessibleNavigation) return;
    final milliseconds = widget.batterySaver ? 67 : 34; // <= 15 / 30 FPS
    _timer = Timer.periodic(Duration(milliseconds: milliseconds), (_) {
      if (mounted) setState(() => _seconds += milliseconds / 1000);
    });
  }
  @override
  void dispose() {
    _timer?.cancel(); WidgetsBinding.instance.removeObserver(this); super.dispose();
  }
  @override
  Widget build(BuildContext context) => widget.builder(context, _seconds);
}

class GalaxyBackground extends StatefulWidget {
  const GalaxyBackground({super.key, required this.theme, required this.animate,
    this.batterySaver = false, this.energy = 0});
  final SohrabiTheme theme;
  final bool animate;
  final bool batterySaver;
  final double energy;
  @override
  State<GalaxyBackground> createState() => _GalaxyBackgroundState();
}

class _GalaxyBackgroundState extends State<GalaxyBackground> {
  Offset _pointer = Offset.zero;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final reduced = !widget.animate ||
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.of(context).accessibleNavigation;
    return MouseRegion(
      onHover: (event) {
        if (!widget.animate || reduced) return;
        _pointer = Offset(
          (event.localPosition.dx / constraints.maxWidth - 0.5).clamp(-0.5, 0.5).toDouble(),
          (event.localPosition.dy / constraints.maxHeight - 0.5).clamp(-0.5, 0.5).toDouble());
      },
      onExit: (_) => _pointer = Offset.zero,
      child: RepaintBoundary(
        child: CappedMotion(
          enabled: widget.animate, batterySaver: widget.batterySaver,
          builder: (_, time) => CustomPaint(
            painter: _GalaxyPainter(widget.theme, time, reduced ? Offset.zero : _pointer,
                widget.energy, widget.batterySaver),
            size: Size.infinite,
          ),
        ),
      ),
    );
  });
}

class _GalaxyPainter extends CustomPainter {
  _GalaxyPainter(this.theme, this.time, this.pointer, this.energy, this.lowPower);
  final SohrabiTheme theme;
  final double time;
  final Offset pointer;
  final double energy;
  final bool lowPower;
  static final _stars = (() {
    final random = math.Random(741);
    return List.generate(340, (_) => (
      random.nextDouble(), random.nextDouble(),
      random.nextDouble(), random.nextDouble() * math.pi * 2));
  })();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..shader = LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: theme.background).createShader(rect));
    // Quiet photographic space outside the hero. The ray-traced disk is the
    // only bright subject; avoid competing neon spirals behind reading panels.
    final hazeCenter = Offset(size.width * 0.72, size.height * 0.25);
    final haze = Rect.fromCircle(center: hazeCenter, radius: size.longestSide * 0.6);
    canvas.drawOval(haze, Paint()..shader = RadialGradient(
      colors: [theme.secondary.withValues(alpha: 0.025 + energy * 0.012), Colors.transparent],
    ).createShader(haze));
    final paint = Paint();
    for (var i = 0; i < (lowPower ? 170 : _stars.length); i++) {
      final (x, y, depth, phase) = _stars[i];
      final drift = Offset(math.sin(time * 0.012 + phase) * 1.4, time * 0.045 * depth);
      final pos = Offset(x * size.width, (y * size.height + drift.dy) % size.height) +
          Offset(drift.dx, 0) + pointer * (8 + depth * 22);
      final alpha = (0.18 + depth * 0.48) * (0.85 + 0.15 * math.sin(time * 0.4 + phase));
      final c = i % 7 == 0 ? theme.accent : const Color(0xFFDDE7F0);
      canvas.drawCircle(pos, 0.25 + depth * 0.8, paint..color = c.withValues(alpha: alpha * 0.65));
      if (depth > 0.96) {
        canvas.drawLine(pos - const Offset(3, 0), pos + const Offset(3, 0),
            paint..strokeWidth = 0.5..color = c.withValues(alpha: 0.3));
        canvas.drawLine(pos - const Offset(0, 3), pos + const Offset(0, 3), paint);
      }
    }
    // Quiet reading area at the bottom. Text remains contrast-safe.
    canvas.drawRect(rect, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0x00020408), Color(0xD9020408)],
      stops: [0.25, 1]).createShader(rect));
  }
  @override
  bool shouldRepaint(covariant _GalaxyPainter old) =>
      old.time != time || old.pointer != pointer || old.theme != theme || old.energy != energy || old.lowPower != lowPower;
}

/// Real selectable profiles, not decorative fake servers. Semantics remain
/// stable while the visual positions drift along their orbital ellipses.
class ProfileOrbits extends StatelessWidget {
  const ProfileOrbits({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    final profiles = state.availableProfiles.take(6).toList();
    if (profiles.isEmpty) return const SizedBox.shrink();
    final t = state.theme;
    return RepaintBoundary(child: CappedMotion(
      enabled: state.animate, batterySaver: state.batterySaver,
      builder: (_, time) => LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth;
        final center = Offset(width / 2, 95);
        final rx = math.max(0.0, math.min(160.0, width / 2 - 46));
        return SizedBox(height: 216, child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _OrbitTracks(t, rx))),
          Positioned(left: center.dx - 22, top: center.dy - 22,
            child: Icon(Icons.blur_circular_rounded, color: t.primary, size: 44)),
          for (var i = 0; i < profiles.length; i++)
            Builder(builder: (context) {
              final p = profiles[i];
              final angle = i * math.pi * 2 / profiles.length + time * 0.015;
              final selected = p.id == state.selected?.id;
              final color = [t.primary, t.secondary, t.accent][i % 3];
              final position = center + Offset(math.cos(angle) * rx, math.sin(angle) * 66);
              return Positioned(
                left: position.dx - 42, top: position.dy - 25,
                child: SizedBox(width: 84, child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Semantics(selected: selected, label: '${p.name}, ${p.protocol}',
                    child: IconButton(
                      tooltip: p.name,
                      onPressed: state.status.isActive || state.busy ? null : () => state.select(p.id),
                      style: IconButton.styleFrom(
                        backgroundColor: color.withValues(alpha: selected ? 0.32 : 0.12),
                        side: BorderSide(color: color.withValues(alpha: selected ? 0.9 : 0.3))),
                      icon: Icon(selected ? Icons.public_rounded : Icons.circle,
                        color: color, size: selected ? 26 : 19))),
                  Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: selected ? t.onSurface : t.muted)),
                ])),
              );
            }),
        ]));
      }),
    ));
  }
}

class _OrbitTracks extends CustomPainter {
  _OrbitTracks(this.theme, this.radius);
  final SohrabiTheme theme;
  final double radius;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 0.8
      ..color = theme.primary.withValues(alpha: 0.17);
    for (final scale in [0.7, 1.0, 1.12]) {
      canvas.drawOval(Rect.fromCenter(center: Offset(size.width / 2, 95),
        width: radius * 2 * scale, height: 132 * scale), p);
    }
  }
  @override
  bool shouldRepaint(covariant _OrbitTracks old) => old.theme != theme || old.radius != radius;
}
