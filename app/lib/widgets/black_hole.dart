import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'galaxy.dart';

/// One self-contained cinematic scene. The shader is rasterized below logical
/// resolution, independent of device pixel ratio; readable controls stay native.
/// A failed asset/backend renders the same composition with a Canvas fallback.
class BlackHoleScene extends StatelessWidget {
  const BlackHoleScene({
    super.key,
    required this.state,
    required this.animate,
    required this.batterySaver,
  });

  final String state;
  final bool animate;
  final bool batterySaver;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CappedMotion(
              enabled: animate,
              batterySaver: batterySaver,
              builder: (context, time) => LayoutBuilder(
                builder: (context, box) => _HoleFrame(
                  size: Size(box.maxWidth, box.maxHeight),
                  time: time,
                  state: state,
                  batterySaver: batterySaver,
                  motion: animate &&
                      !MediaQuery.disableAnimationsOf(context) &&
                      !MediaQuery.of(context).accessibleNavigation &&
                      TickerMode.of(context),
                ),
              ),
            ),
          ),
        ),
      );
}

class _HoleFrame extends StatefulWidget {
  const _HoleFrame({
    required this.size,
    required this.time,
    required this.state,
    required this.batterySaver,
    required this.motion,
  });

  final Size size;
  final double time;
  final String state;
  final bool batterySaver;
  final bool motion;

  @override
  State<_HoleFrame> createState() => _HoleFrameState();
}

class _HoleFrameState extends State<_HoleFrame> {
  static final Future<ui.FragmentProgram?> _program = _loadProgram();
  ui.FragmentShader? _shader;
  ui.Image? _image;
  bool _failed = false;
  bool _inFlight = false;
  bool _rerender = false;
  double _exposure = 0.0;
  double _warp = 0.0;
  double _error = 0.0;
  double _lastTime = 0.0;

  static Future<ui.FragmentProgram?> _loadProgram() async {
    try {
      return await ui.FragmentProgram.fromAsset('shaders/gargantua.frag');
    } catch (_) {
      // Unsupported devices and missing/corrupt assets retain a usable UI.
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _setTargets(immediate: true);
    _load();
  }

  Future<void> _load() async {
    final program = await _program;
    if (!mounted) return;
    try {
      _shader = program?.fragmentShader();
      _failed = _shader == null;
    } catch (_) {
      _failed = true;
    }
    if (_failed) {
      setState(() {});
    } else {
      _render();
    }
  }

  @override
  void didUpdateWidget(covariant _HoleFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    _setTargets(immediate: !widget.motion);
    if (widget.time != oldWidget.time ||
        widget.state != oldWidget.state ||
        widget.size != oldWidget.size ||
        widget.batterySaver != oldWidget.batterySaver ||
        widget.motion != oldWidget.motion) {
      _render();
    }
  }

  void _setTargets({required bool immediate}) {
    final busy = widget.state == 'connecting' || widget.state == 'reconnecting';
    final exposure = widget.state == 'connected' ? 1.0 : (busy ? 0.72 : 0.08);
    final error = widget.state == 'error' ? 1.0 : 0.0;
    final dt = (widget.time - _lastTime).clamp(0.0, 0.12).toDouble();
    final mix = immediate ? 1.0 : 1.0 - math.exp(-dt * 2.4);
    _exposure += (exposure - _exposure) * mix;
    _warp += ((busy ? 1.0 : 0.0) - _warp) * mix;
    _error += (error - _error) * mix;
    _lastTime = widget.time;
  }

  Future<void> _render() async {
    if (_failed || _shader == null || !mounted || widget.size.isEmpty) return;
    if (_inFlight) {
      _rerender = true;
      return;
    }
    _inFlight = true;
    _rerender = false;
    // 72% logical resolution (48% in energy saver), never physical/DPR-sized.
    // Hard cap the long edge at 640 / 400 texels, with one raster in flight.
    final scale = math.min(
      widget.batterySaver ? 0.48 : 0.72,
      (widget.batterySaver ? 400.0 : 640.0) / widget.size.longestSide,
    );
    final width = math.max(1, (widget.size.width * scale).round());
    final height = math.max(1, (widget.size.height * scale).round());
    ui.Picture? picture;
    try {
      final shader = _shader!;
      shader
        ..setFloat(0, width.toDouble())
        ..setFloat(1, height.toDouble())
        ..setFloat(2, widget.time)
        ..setFloat(3, _exposure)
        ..setFloat(4, _warp)
        ..setFloat(5, _error);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..shader = shader,
      );
      picture = recorder.endRecording();
      final nextImage = await picture.toImage(width, height);
      if (!mounted) {
        nextImage.dispose();
        return;
      }
      final previous = _image;
      setState(() => _image = nextImage);
      // RawImage/RenderImage holds its own image handle.
      previous?.dispose();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      picture?.dispose();
      _inFlight = false;
      if (!mounted) {
        _shader?.dispose();
        _shader = null;
      } else if (_rerender && !widget.motion) {
        // A state/size change while frozen still needs its final static frame.
        _rerender = false;
        _render();
      }
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    // A recorded picture may still reference the shader until toImage ends.
    if (!_inFlight) _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          if (_image != null && !_failed)
            RawImage(image: _image, fit: BoxFit.fill, filterQuality: FilterQuality.low)
          else
            CustomPaint(
              painter: _FallbackHolePainter(widget.time, _exposure, _warp, _error),
            ),
          // The tiny ring ship stays sharp at native resolution.
          CustomPaint(painter: _RingShipPainter(widget.time)),
        ],
      );
}

/// Analytic lensing composition for devices without runtime-effect support.
/// This deliberately does NOT claim to solve geodesics like the shader.
class _FallbackHolePainter extends CustomPainter {
  _FallbackHolePainter(this.time, this.exposure, this.warp, this.error);
  final double time;
  final double exposure;
  final double warp;
  final double error;
  static final _stars = (() {
    final random = math.Random(9182);
    return List.generate(230, (_) => (
          random.nextDouble(),
          random.nextDouble(),
          random.nextDouble(),
        ));
  })();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final c = size.center(Offset.zero);
    final r = size.height * 0.205;
    final gold = Color.lerp(
      const Color(0xFFFFD5A0), const Color(0xFFFF482E), error,
    )!;
    final flicker = 1 - error * 0.035 * (1 + math.sin(time * 4.3));
    canvas.drawRect(rect, Paint()..color = const Color(0xFF020408));
    for (final star in _stars) {
      var p = Offset(star.$1 * size.width, star.$2 * size.height);
      final d = p - c;
      final distance = d.distance;
      if (distance < r * 1.02) continue;
      p += d / math.max(distance, 1.0) *
          (r * 0.055 / math.max(0.18, distance / r - 0.8));
      p += Offset(math.sin(time * 0.018) * star.$3 * 2, 0);
      canvas.drawCircle(
        p, 0.3 + star.$3 * 0.8,
        Paint()..color = const Color(0xFFDDE7F5).withValues(alpha: 0.2 + star.$3 * 0.5),
      );
    }
    if (warp > 0.01) {
      for (var i = 0; i < 36; i++) {
        final angle = i * math.pi * 2 / 36 + math.sin(i * 3.7) * 0.04;
        final phase = (time * 0.32 + i * 0.618) % 1;
        final inner = r * (1.6 + phase * 2.0);
        final direction = Offset(math.cos(angle), math.sin(angle));
        canvas.drawLine(
          c + direction * inner,
          c + direction * (inner + 4 + phase * 22),
          Paint()
            ..strokeWidth = 0.7
            ..color = const Color(0xFF99BACD).withValues(alpha: warp * (1 - phase) * 0.3),
        );
      }
    }
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.055);
    final glow = Rect.fromCenter(center: Offset.zero, width: r * 8, height: r * 4);
    canvas.drawOval(glow, Paint()..shader = RadialGradient(
      colors: [gold.withValues(alpha: 0.08 + exposure * 0.1), Colors.transparent],
    ).createShader(glow));
    // Far-side secondary images wrapped above and below the shadow.
    for (var side = 0; side < 2; side++) {
      for (var i = 0; i < 9; i++) {
        final f = i / 9;
        final arc = Rect.fromCenter(
          center: Offset.zero, width: r * (2.05 + f * 0.65),
          height: r * (2.02 + f * 0.55),
        );
        canvas.drawArc(arc, side == 0 ? math.pi : 0, math.pi, false, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = gold.withValues(
            alpha: (0.08 + exposure * 0.25) * (1 - f) * (side == 0 ? 1 : 0.48) * flicker,
          ));
      }
    }
    canvas.drawCircle(Offset.zero, r, Paint()..color = const Color(0xFF010205));
    canvas.drawCircle(Offset.zero, r * 1.018, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = gold.withValues(alpha: (0.27 + exposure * 0.55) * flicker));
    // A very thin foreground disk, with the approaching side Doppler-brighter.
    for (var i = 0; i < 18; i++) {
      final f = i / 18;
      final disk = Rect.fromCenter(
        center: Offset(0, r * 0.12), width: r * (3.0 + f * 3.0),
        height: r * (0.06 + f * 0.25),
      );
      canvas.drawOval(disk, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..shader = SweepGradient(
          transform: GradientRotation(time * (0.04 + warp * 0.25)),
          colors: [
            gold.withValues(alpha: 0.04),
            gold.withValues(alpha: 0.18 + exposure * 0.45),
            Color.lerp(gold, Colors.white, 0.7)!.withValues(alpha: 0.25 + exposure * 0.65),
            gold.withValues(alpha: 0.04),
          ],
        ).createShader(disk));
    }
    canvas.restore();
    // Deterministic film grain; deliberately sparse in the Canvas fallback.
    final grain = Paint()..color = Colors.white.withValues(alpha: 0.025);
    for (var i = 0; i < 100; i++) {
      final star = _stars[i];
      canvas.drawRect(Rect.fromLTWH(star.$2 * size.width, star.$1 * size.height, 1, 1), grain);
    }
  }

  @override
  bool shouldRepaint(covariant _FallbackHolePainter old) =>
      old.time != time || old.exposure != exposure || old.warp != warp || old.error != error;
}

/// Original twelve-module exploration craft, inspired by a practical ring
/// station silhouette; no movie artwork, logos or audio are bundled.
class _RingShipPainter extends CustomPainter {
  _RingShipPainter(this.time);
  final double time;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = time * 0.023 + 0.45;
    final center = size.center(Offset.zero) + Offset(
      math.cos(phase) * size.width * 0.35,
      math.sin(phase) * size.height * 0.32,
    );
    final radius = (size.shortestSide * 0.018).clamp(4.0, 8.0).toDouble();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(time * 0.045 - 0.3);
    canvas.scale(1, 0.72);
    canvas.drawCircle(Offset.zero, radius, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xFF020305));
    canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: radius + 0.7),
      math.pi, math.pi * 0.85, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = const Color(0xFFB7AA94).withValues(alpha: 0.8));
    for (var i = 0; i < 12; i++) {
      canvas.save();
      canvas.rotate(i * math.pi / 6);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(0, -radius), width: radius * 0.38, height: radius * 0.54),
          const Radius.circular(0.5),
        ),
        Paint()..color = const Color(0xFF090B0E),
      );
      canvas.drawLine(Offset(-radius * 0.15, -radius * 1.2),
        Offset(radius * 0.15, -radius * 1.2), Paint()
          ..strokeWidth = 0.6
          ..color = const Color(0xFFD7C6AA).withValues(alpha: 0.7));
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RingShipPainter old) => old.time != time;
}
