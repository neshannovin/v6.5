import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/themes.dart';
import 'black_hole.dart';
import 'galaxy.dart';

/// "Living Orb": a breathing energy core whose rings spin with throughput,
/// whose colour encodes tunnel health and which emits ripples while
/// connecting. Tap to connect / disconnect.
class LivingOrb extends StatefulWidget {
  const LivingOrb({
    super.key,
    required this.theme,
    required this.state,
    required this.health,
    required this.rate,
    required this.label,
    required this.sublabel,
    required this.onTap,
    this.actionLabel,
    this.size = 250,
    this.animate = true,
    this.batterySaver = false,
  });

  final SohrabiTheme theme;
  final String state;
  final int health;

  /// Bytes/s used to drive ring speed.
  final double rate;
  final String label;
  final String sublabel;
  final String? actionLabel;
  final VoidCallback? onTap;
  final bool animate;
  final bool batterySaver;
  final double size;

  @override
  State<LivingOrb> createState() => _LivingOrbState();
}


class _LivingOrbState extends State<LivingOrb> {
  @override
  Widget build(BuildContext context) {
    final color = widget.theme.orbColor(widget.state, widget.health);
    if (widget.theme.motif == Motif.galaxy) {
      final diameter = (widget.size * 0.31).clamp(96.0, 136.0).toDouble();
      return SizedBox(
        width: double.infinity,
        height: widget.size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            const Positioned.fill(child: ColoredBox(color: Color(0xFF020408))),
            Positioned.fill(child: BlackHoleScene(
              state: widget.state, animate: widget.animate,
              batterySaver: widget.batterySaver,
            )),
            // The control is smaller than the shadow, never a glossy sphere
            // painted over the lensing. Labels remain at native resolution.
            SizedBox.square(
              dimension: diameter,
              child: Semantics(
                button: true,
                enabled: widget.onTap != null,
                label: widget.actionLabel ?? widget.label,
                value: '${widget.label}. ${widget.sublabel}',
                child: Tooltip(
                  excludeFromSemantics: true,
                  message: widget.actionLabel ?? '${widget.label} · ${widget.sublabel}',
                  child: Material(
                    color: const Color(0xE6010204),
                    shape: CircleBorder(side: BorderSide(
                      color: color.withValues(alpha: widget.onTap == null ? 0.15 : 0.32),
                    )),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: widget.onTap,
                      customBorder: const CircleBorder(),
                      focusColor: color.withValues(alpha: 0.25),
                      hoverColor: color.withValues(alpha: 0.12),
                      child: ExcludeSemantics(
                        child: Icon(
                          widget.state == 'error'
                              ? Icons.refresh_rounded
                              : Icons.power_settings_new_rounded,
                          size: diameter * 0.34,
                          color: widget.onTap == null ? Colors.white54 : Colors.white,
                          shadows: [Shadow(color: color.withValues(alpha: 0.5), blurRadius: 18)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return RepaintBoundary(child: CappedMotion(
      enabled: widget.animate, batterySaver: widget.batterySaver,
      builder: (_, time) {
        final speed = 0.16 + math.min(1.5, math.log(1 + widget.rate / 4096) * 0.12);
        return SizedBox.square(dimension: widget.size, child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(child: IgnorePointer(child: CustomPaint(
              painter: _OrbPainter(theme: widget.theme, color: color,
                    state: widget.state, angle: time * speed, time: time)))),
            SizedBox.square(dimension: widget.size * 0.66,
              child: Material(color: Colors.transparent, shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(), onTap: widget.onTap,
                  child: Semantics(button: true, enabled: widget.onTap != null,
                    label: '${widget.label}. ${widget.sublabel}',
                    child: ExcludeSemantics(child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(widget.state == 'connected' ? Icons.shield_rounded :
                          Icons.power_settings_new_rounded,
                          size: widget.size * 0.15, color: Colors.white,
                          shadows: [Shadow(color: color, blurRadius: 24)]),
                        const SizedBox(height: 8),
                        Text(widget.label, textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white,
                            fontWeight: FontWeight.w800, fontSize: 19)),
                        const SizedBox(height: 4),
                        Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(widget.sublabel, textAlign: TextAlign.center,
                            maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 11))),
                      ],
                    )),
                  ),
                ),
              ),
            ),
          ],
        ));
      },
    ));
  }
}

class _OrbPainter extends CustomPainter {
  _OrbPainter({
    required this.theme,
    required this.color,
    required this.state,
    required this.angle,
    required this.time,
  });

  final SohrabiTheme theme;
  final Color color;
  final String state;
  final double angle;
  final double time;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final breathing = 0.5 + 0.5 * math.sin(time * 1.6);
    final busy = state == 'connecting' || state == 'reconnecting';

    // Ripples while (re)connecting.
    if (busy) {
      for (var i = 0; i < 3; i++) {
        final f = ((time * 0.55) + i / 3) % 1.0;
        canvas.drawCircle(
          c,
          r * (0.55 + 0.45 * f),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = color.withValues(alpha: (1 - f) * 0.5),
        );
      }
    }

    // Outer halo.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(colors: [
          color.withValues(alpha: 0.38 + 0.18 * breathing),
          color.withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Spinning comet rings.
    for (var i = 0; i < 3; i++) {
      final rr = r * (0.62 + i * 0.1);
      final rect = Rect.fromCircle(center: c, radius: rr);
      final dir = i.isEven ? 1 : -1;
      final start = angle * dir * (1 + i * 0.35) * 2 * math.pi;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(start);
      canvas.translate(-c.dx, -c.dy);
      canvas.drawArc(
        rect,
        0,
        math.pi * (1.1 - i * 0.2),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 3.2 - i * 0.6
          ..shader = SweepGradient(
            colors: [
              color.withValues(alpha: 0),
              color.withValues(alpha: 0.9),
              Colors.white.withValues(alpha: 0.95),
            ],
            stops: const [0.0, 0.85, 1.0],
            endAngle: math.pi * (1.1 - i * 0.2),
          ).createShader(rect),
      );
      canvas.restore();
    }

    // Core sphere with glossy highlight.
    final coreR = r * (0.5 + 0.015 * breathing);
    final coreRect = Rect.fromCircle(center: c, radius: coreR);
    canvas.drawCircle(
      c,
      coreR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 1.0,
          colors: [
            Color.lerp(color, Colors.white, 0.55)!,
            color,
            Color.lerp(color, theme.background.last, 0.65)!,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(coreRect),
    );
    canvas.drawCircle(
      c,
      coreR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.35),
    );
    // Specular highlight.
    canvas.drawOval(
      Rect.fromCenter(center: c + Offset(-coreR * 0.3, -coreR * 0.45), width: coreR * 0.9, height: coreR * 0.42),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white.withValues(alpha: 0.45), Colors.white.withValues(alpha: 0)],
        ).createShader(coreRect),
    );
  }

  @override
  bool shouldRepaint(covariant _OrbPainter old) => true;
}
