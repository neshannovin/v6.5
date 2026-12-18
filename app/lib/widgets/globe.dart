import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../data/flags.dart';
import '../data/geo.dart';
import '../data/world.dart';

/// One country with at least one verified working configuration.
class GlobeMarker {
  const GlobeMarker({required this.iso, required this.count, required this.confidence,
    required this.alive, this.active = false});
  final String iso;
  final int count;
  final int confidence; // 0..100, 0 = not measured yet
  final int alive;
  final bool active;
}

/// A living Earth: every country is filled with the colours of its own flag,
/// real flag badges mark countries that have verified configs, and the planet
/// is lit by the real sun (day/night terminator from the UTC clock).
///
/// Cost control: outlines are precomputed unit vectors, back-facing countries
/// are culled before projection, the frame rate is capped by [frameMs], the
/// ticker stops when [animate] is false or the page is off-screen.
class EarthGlobe extends StatefulWidget {
  const EarthGlobe({super.key, required this.markers, required this.animate,
    required this.primary, required this.accent, required this.warm, this.focusIso,
    this.connecting = false, this.onCountryTap, this.size = 320,
    this.rttMs = 0, this.frameMs = 33});
  final List<GlobeMarker> markers;
  final bool animate;
  final Color primary;
  final Color accent;
  final Color warm;
  final String? focusIso;
  final bool connecting;
  final ValueChanged<String>? onCountryTap;
  final double size;
  /// Measured tunnel latency: the travelling light on the route moves faster
  /// when the path is faster. 0 = unknown.
  final double rttMs;
  /// Minimum milliseconds between frames (33 = 30 fps, 66 = 15 fps).
  final int frameMs;

  @override
  State<EarthGlobe> createState() => _EarthGlobeState();
}

class _EarthGlobeState extends State<EarthGlobe> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _frame = ValueNotifier<int>(0);
  double _rot = -0.95; // radians; starts over Iran / Europe
  double _tilt = 0.32;
  double _spin = 0.10; // rad/s auto rotation
  double? _targetRot;
  double _velRot = 0, _velTilt = 0; // rad/s fling inertia
  Duration _last = Duration.zero;
  Duration _lastPaint = Duration.zero;
  double _clock = 0;
  DateTime _lastDrag = DateTime.fromMillisecondsSinceEpoch(0);
  List<GlobeMarker> _orderedMarkers = const [];
  // Unit vector of the sub-solar point in globe space (X=cosLat·sinLon, Y=sinLat, Z=cosLat·cosLon).
  List<double> _sun = const [0, 0, 1];
  DateTime _sunAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _updateSun() {
    final now = DateTime.now().toUtc();
    if (now.difference(_sunAt) < const Duration(seconds: 45)) return;
    _sunAt = now;
    final startOfYear = DateTime.utc(now.year, 1, 1);
    final day = now.difference(startOfYear).inHours / 24.0 + 1;
    final decl = 23.44 * math.pi / 180 * math.sin(2 * math.pi * (284 + day) / 365);
    final hours = now.hour + now.minute / 60 + now.second / 3600;
    final lon = -(hours - 12) * 15 * math.pi / 180;
    _sun = [math.cos(decl) * math.sin(lon), math.sin(decl), math.cos(decl) * math.cos(lon)];
  }

  void _sortMarkers() {
    _orderedMarkers = (widget.markers.toList()
      ..sort((a, b) {
        if (a.active != b.active) return a.active ? -1 : 1;
        return b.alive.compareTo(a.alive);
      })).take(60).toList();
  }

  @override
  void initState() {
    super.initState();
    _sortMarkers();
    _updateSun();
    _focus(widget.focusIso, jump: true);
    World.load().then((_) {
      if (mounted) _frame.value++;
    });
    if (widget.animate) _ticker.start();
  }

  @override
  void didUpdateWidget(covariant EarthGlobe old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!widget.animate && _ticker.isActive) {
      _ticker.stop();
    }
    if (!identical(widget.markers, old.markers)) _sortMarkers();
    if (widget.focusIso != old.focusIso) _focus(widget.focusIso);
    _frame.value++;
  }

  void _focus(String? iso, {bool jump = false}) {
    final c = countries[iso];
    if (c == null) return;
    final target = -c.lon * math.pi / 180;
    if (jump || !widget.animate) {
      _rot = target;
      _tilt = (c.lat * math.pi / 180 * 0.6).clamp(-0.7, 0.7);
    } else {
      _targetRot = target;
    }
  }

  void _normalizeTilt() {
    while (_tilt > math.pi) { _tilt -= 2 * math.pi; }
    while (_tilt < -math.pi) { _tilt += 2 * math.pi; }
  }

  void _onTick(Duration now) {
    final dt = _last == Duration.zero ? 0.0 : (now - _last).inMicroseconds / 1e6;
    _last = now;
    _clock += dt;
    final idle = DateTime.now().difference(_lastDrag) > const Duration(seconds: 3);
    if (_velRot.abs() > 0.02 || _velTilt.abs() > 0.02) {
      _rot += _velRot * dt;
      _tilt += _velTilt * dt;
      final decay = math.exp(-2.2 * dt);
      _velRot *= decay;
      _velTilt *= decay;
      _normalizeTilt();
    } else if (_targetRot != null) {
      var d = (_targetRot! - _rot) % (2 * math.pi);
      if (d > math.pi) d -= 2 * math.pi;
      if (d < -math.pi) d += 2 * math.pi;
      _rot += d * math.min(1, dt * 3.2);
      if (d.abs() < 0.004) _targetRot = null;
    } else if (idle) {
      _rot += _spin * dt * (widget.connecting ? 4 : 1);
    }
    if ((now - _lastPaint).inMilliseconds >= widget.frameMs) {
      _lastPaint = now;
      _updateSun();
      _frame.value++;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  /// Places compact flag badges at active country coordinates. Nearby flags
  /// are gently fanned around their geographic anchors so Europe does not
  /// collapse into one unreadable pile of markers.
  List<(GlobeMarker, Offset)> _flagPositions(Size size) {
    final r = size.shortestSide * 0.42;
    final center = size.center(Offset.zero);
    final sorted = _orderedMarkers;
    const offsets = <Offset>[
      Offset.zero,
      Offset(0, -28), Offset(24, -18), Offset(28, 16),
      Offset(0, 29), Offset(-25, 17), Offset(-27, -16),
      Offset(0, -39), Offset(36, 0), Offset(0, 40), Offset(-36, 0),
      Offset(21, -36), Offset(22, 37), Offset(-22, 37), Offset(-22, -36),
    ];
    final placed = <Offset>[];
    final out = <(GlobeMarker, Offset)>[];
    for (final marker in sorted) {
      final anchor = _project(countries[marker.iso], r, center);
      if (anchor == null) continue; // back hemisphere appears as the globe rotates
      var best = anchor;
      var bestScore = double.infinity;
      for (final offset in offsets) {
        final candidate = anchor + offset;
        if ((candidate - center).distance > r - 13) continue;
        var score = offset.distance * 0.22;
        for (final other in placed) {
          final distance = (candidate - other).distance;
          if (distance < 32) score += (32 - distance) * 12;
        }
        if (score < bestScore) {
          bestScore = score;
          best = candidate;
        }
      }
      placed.add(best);
      out.add((marker, best));
    }
    return out;
  }

  String? _hit(Offset local, Size size) {
    String? best;
    var bestD = 34.0;
    for (final (marker, center) in _flagPositions(size)) {
      final rect = Rect.fromCenter(
        center: center,
        width: marker.active ? 44 : 38,
        height: marker.active ? 34 : 29,
      ).inflate(4);
      if (rect.contains(local)) return marker.iso;
      final dx = math.max(rect.left - local.dx, 0.0) + math.min(rect.right - local.dx, 0.0);
      final dy = math.max(rect.top - local.dy, 0.0) + math.min(rect.bottom - local.dy, 0.0);
      final distance = math.sqrt(dx * dx + dy * dy);
      if (distance < bestD) {
        bestD = distance;
        best = marker.iso;
      }
    }
    return best;
  }

  Offset? _project(Country? c, double r, Offset center) {
    if (c == null) return null;
    final lat = c.lat * math.pi / 180, lon = c.lon * math.pi / 180;
    final v = projectPoint(math.cos(lat), math.sin(lat), math.cos(lon), math.sin(lon), _rot, _tilt);
    if (v.$3 <= 0.05) return null;
    return center + Offset(v.$1 * r, -v.$2 * r);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: LayoutBuilder(builder: (context, box) {
        final size = box.biggest;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) {
            _velRot = 0;
            _velTilt = 0;
            _targetRot = null;
          },
          // No limits: drag in any direction, even over the poles and upside down.
          onPanUpdate: (d) {
            final r = size.shortestSide * 0.42;
            final flip = math.cos(_tilt) < 0 ? -1.0 : 1.0; // upside down: mirror horizontal drag
            _rot += flip * d.delta.dx / r;
            _tilt += d.delta.dy / r;
            _normalizeTilt();
            _targetRot = null;
            _lastDrag = DateTime.now();
            _frame.value++;
          },
          onPanEnd: (d) {
            final r = size.shortestSide * 0.42;
            final flip = math.cos(_tilt) < 0 ? -1.0 : 1.0;
            _velRot = (flip * d.velocity.pixelsPerSecond.dx / r).clamp(-9.0, 9.0).toDouble();
            _velTilt = (d.velocity.pixelsPerSecond.dy / r).clamp(-9.0, 9.0).toDouble();
            _lastDrag = DateTime.now();
          },
          onTapUp: (d) {
            final iso = _hit(d.localPosition, size);
            if (iso != null) {
              _focus(iso);
              widget.onCountryTap?.call(iso);
            }
          },
          child: RepaintBoundary(
            child: CustomPaint(
              size: size,
              painter: _GlobePainter(this, _frame),
            ),
          ),
        );
      }),
    );
  }
}

/// Returns (screenX, screenY, depth) of a unit-sphere point after rotation.
(double, double, double) projectPoint(double cosLat, double sinLat, double cosLon, double sinLon,
    double rot, double tilt) {
  final cr = math.cos(rot), sr = math.sin(rot);
  final sinL = sinLon * cr + cosLon * sr; // sin(lon+rot)
  final cosL = cosLon * cr - sinLon * sr; // cos(lon+rot)
  final x = cosLat * sinL;
  final y0 = sinLat, z0 = cosLat * cosL;
  final ct = math.cos(tilt), st = math.sin(tilt);
  return (x, y0 * ct - z0 * st, y0 * st + z0 * ct);
}

class _Fill {
  _Fill(this.colors, this.stops, this.vertical);
  final List<Color> colors;
  final List<double> stops;
  final bool vertical;
}

class _GlobePainter extends CustomPainter {
  _GlobePainter(this.s, Listenable repaint) : super(repaint: repaint);
  final _EarthGlobeState s;
  static Float32List? _front, _mid, _back;
  static final Map<String, _Fill> _fills = {};
  ui.Shader? _ocean, _atmo;
  Color? _atmoColor;
  Size _shaderSize = Size.zero;

  static final List<Offset> _stars = List.generate(96, (i) => Offset(
    ((i * 73 + 19) % 997) / 997.0,
    ((i * 151 + 47) % 991) / 991.0,
  ));

  /// Flag colours, toned toward the ocean so a white flag never glares.
  static _Fill _fillFor(String iso) {
    return _fills.putIfAbsent(iso, () {
      if (iso == 'AQ') return _Fill(const [Color(0xFFDDEBF6)], const [0, 1], false);
      final art = FlagArt.of(iso);
      Color tone(Color c) => Color.lerp(c, const Color(0xFF0B2347), 0.16 + 0.16 * c.computeLuminance())!;
      final colors = <Color>[];
      final stops = <double>[];
      final total = art.weights.fold<double>(0, (a, b) => a + b);
      var acc = 0.0;
      for (var i = 0; i < art.bands.length; i++) {
        final c = tone(art.bands[i]);
        final from = acc / total;
        acc += art.weights[i];
        final to = acc / total;
        colors..add(c)..add(c);
        stops..add(from)..add(to);
      }
      return _Fill(colors, stops, art.bandsVertical);
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = s.widget;
    final r = size.shortestSide * 0.42;
    final c = size.center(Offset.zero);
    final pulse = 0.5 + 0.5 * math.sin(s._clock * 2.7);
    GlobeMarker? active;
    for (final m in w.markers) {
      if (m.active) active = m;
    }
    // The planet's rim glows in the colours of the country you exit from.
    final rim = active == null
        ? w.primary
        : Color.lerp(w.primary, _fillFor(active.iso).colors.first, 0.65)!;

    // Deep-space backdrop: a deterministic star field has no per-frame RNG.
    for (var i = 0; i < _stars.length; i++) {
      final star = _stars[i];
      final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(s._clock * 1.1 + i * 1.7));
      final alpha = (0.10 + twinkle * 0.28).clamp(0.0, 0.42).toDouble();
      canvas.drawCircle(
        Offset(star.dx * size.width, star.dy * size.height),
        i % 13 == 0 ? 1.35 : 0.72,
        Paint()..color = const Color(0xFFD8F4FF).withValues(alpha: alpha),
      );
    }

    _drawMeteors(canvas, size);
    canvas.drawCircle(c, r * 1.30, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = rim.withValues(alpha: 0.14));
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.34);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: r * 2.78, height: r * 0.86),
      Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0
        ..color = w.accent.withValues(alpha: 0.24));
    final orbitA = s._clock * 0.34;
    final satA = Offset(math.cos(orbitA) * r * 1.39, math.sin(orbitA) * r * 0.43);
    canvas.drawCircle(satA, 3.2, Paint()..color = w.accent);
    canvas.drawCircle(satA, 7.0, Paint()..color = w.accent.withValues(alpha: 0.18));
    canvas.restore();

    if (_shaderSize != size || _atmoColor != rim) {
      _shaderSize = size;
      _atmoColor = rim;
      _atmo = ui.Gradient.radial(c, r * 1.38, [
        rim.withValues(alpha: 0.0),
        rim.withValues(alpha: 0.02),
        rim.withValues(alpha: 0.30),
        rim.withValues(alpha: 0.0),
      ], [0.0, 0.68, 0.79, 1.0]);
      _ocean = ui.Gradient.radial(c + Offset(-r * 0.35, -r * 0.4), r * 1.5, [
        const Color(0xFF1F7396),
        const Color(0xFF0F3566),
        const Color(0xFF06122A),
        const Color(0xFF020817),
      ], [0.0, 0.38, 0.76, 1.0]);
    }
    canvas.drawCircle(c, r * 1.38, Paint()..shader = _atmo);

    final globePath = Path()..addOval(Rect.fromCircle(center: c, radius: r));
    canvas.save();
    canvas.clipPath(globePath);
    canvas.drawCircle(c, r, Paint()..shader = _ocean);

    final cr = math.cos(s._rot), sr = math.sin(s._rot);
    final ct = math.cos(s._tilt), st = math.sin(s._tilt);

    if (World.ready) {
      _drawCountries(canvas, c, r, cr, sr, ct, st, active, pulse);
    } else {
      _drawDots(canvas, c, r, cr, sr, ct, st, w.primary);
    }

    _drawGrid(canvas, c, r, w.primary);

    // Real day/night: the sun's position comes from the UTC clock.
    final sunX = s._sun[0] * cr + s._sun[2] * sr;
    final sunZ0 = s._sun[2] * cr - s._sun[0] * sr;
    final sunY = s._sun[1] * ct - sunZ0 * st;
    final sunCenter = c + Offset(sunX * r, -sunY * r);
    canvas.drawCircle(c, r, Paint()
      ..shader = ui.Gradient.radial(sunCenter, r * 2.1,
        const [Color(0x00000814), Color(0x00000814), Color(0x55000814), Color(0xCC00040E)],
        const [0.0, 0.46, 0.62, 1.0]));
    // Limb darkening + specular glint give the sphere volume.
    canvas.drawCircle(c, r, Paint()
      ..shader = ui.Gradient.radial(c, r, const [Color(0x00000000), Color(0x00000000), Color(0x66000611)],
        const [0.0, 0.72, 1.0]));
    canvas.drawCircle(c, r, Paint()
      ..shader = ui.Gradient.radial(c + Offset(-r * 0.34, -r * 0.42), r * 0.9,
        const [Color(0x26FFFFFF), Color(0x00FFFFFF)], const [0.0, 1.0]));
    canvas.restore();

    canvas.drawCircle(c, r, Paint()
      ..style = PaintingStyle.stroke..strokeWidth = 1.35
      ..color = rim.withValues(alpha: 0.55));
    canvas.drawCircle(c, r * 0.985, Paint()
      ..style = PaintingStyle.stroke..strokeWidth = 0.65
      ..color = const Color(0xFFD9F8FF).withValues(alpha: 0.18));

    _drawAurora(canvas, c, r);
    final home = s._project(iranCountry, r, c);
    // Every pin is a tiny national flag. Only markers passed by the live atlas
    // (verified working configs) are rendered here.
    for (final (m, p) in s._flagPositions(size)) {
      final country = countries[m.iso];
      if (country == null) continue;
      final anchor = s._project(country, r, c);
      final color = m.active ? w.accent
          : m.confidence >= 75 ? w.primary
          : m.confidence >= 45 ? w.warm : const Color(0xFF55D6A5);
      if (anchor != null) {
        _nightGlow(canvas, anchor, country);
        if (m.active) _ripples(canvas, anchor, color, r);
      }
      if (anchor != null && (p - anchor).distance > 3) {
        canvas.drawLine(anchor, p, Paint()
          ..color = color.withValues(alpha: 0.42)
          ..strokeWidth = 0.9);
        canvas.drawCircle(anchor, 2.0,
          Paint()..color = color.withValues(alpha: 0.65));
      }
      _drawFlagBadge(canvas, p, country, m, color, pulse, w.focusIso == m.iso);
    }
    if (home != null) {
      final iranHasLiveFlag = w.markers.any((marker) => marker.iso == 'IR');
      if (!iranHasLiveFlag) {
        canvas.drawCircle(home, r * 0.022, Paint()..color = const Color(0xFFFFFFFF));
      } else {
        canvas.drawCircle(home, r * 0.052, Paint()
          ..style = PaintingStyle.stroke..strokeWidth = 1.0
          ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.72));
      }
      canvas.drawCircle(home, r * (0.04 + 0.03 * pulse), Paint()
        ..style = PaintingStyle.stroke..strokeWidth = 1.2
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.6 * (1 - pulse)));
    }
    if (active != null && active.iso != 'IR') _arc(canvas, r, c, countries[active.iso], w.accent);
  }

  /// Shooting stars crossing the sky behind the planet (4 slots, deterministic).
  void _drawMeteors(Canvas canvas, Size size) {
    final t = s._clock;
    for (var i = 0; i < 4; i++) {
      final period = 6.5 + i * 2.3;
      final shifted = t + i * 3.1;
      final ph = (shifted % period) / period;
      if (ph > 0.22) continue;
      final k = ph / 0.22;
      final seed = (shifted ~/ period) * 7 + i * 13;
      final sx = ((seed * 37) % 100) / 100.0;
      final sy = ((seed * 53) % 45) / 100.0;
      final len = size.width * (0.16 + 0.10 * (((seed * 11) % 10) / 10.0));
      const dir = Offset(-0.8, 0.6);
      final head = Offset(size.width * (0.35 + sx * 0.8), size.height * sy) + dir * (k * size.width * 0.7);
      final a = math.sin(math.pi * k).clamp(0.0, 1.0).toDouble();
      final tail = head - dir * (len * (0.4 + 0.6 * a));
      canvas.drawLine(tail, head, Paint()
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..shader = ui.Gradient.linear(tail, head,
            [const Color(0x00FFFFFF), Color.fromRGBO(255, 244, 214, a)]));
      canvas.drawCircle(head, 2.2, Paint()..color = Color.fromRGBO(255, 250, 235, a));
      canvas.drawCircle(head, 6, Paint()..color = Color.fromRGBO(255, 200, 120, 0.25 * a));
    }
  }

  /// Soft polar-light ribbons hugging the top of the planet.
  void _drawAurora(Canvas canvas, Offset c, double r) {
    final t = s._clock;
    const cols = [Color(0xFF55E6A5), Color(0xFF7AA2FF), Color(0xFFC77DFF)];
    for (var i = 0; i < 3; i++) {
      final sweep = 1.1 + 0.25 * math.sin(t * 0.5 + i);
      final start = -math.pi / 2 - sweep / 2 + 0.2 * math.sin(t * 0.3 + i * 2);
      canvas.drawArc(Rect.fromCircle(center: c, radius: r * (1.05 + 0.035 * i)), start, sweep, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 5.0 - i
          ..color = cols[i].withValues(alpha: 0.20 + 0.08 * math.sin(t * 1.3 + i)));
    }
  }

  /// City-light sparkle on the night side of every live country.
  void _nightGlow(Canvas canvas, Offset anchor, Country c) {
    final la = c.lat * math.pi / 180, lo = c.lon * math.pi / 180;
    final d = math.cos(la) * math.sin(lo) * s._sun[0] + math.sin(la) * s._sun[1] +
        math.cos(la) * math.cos(lo) * s._sun[2];
    if (d > 0.05) return;
    final k = (-d).clamp(0.0, 1.0).toDouble();
    canvas.drawCircle(anchor, 9, Paint()..color = const Color(0xFFFFC857).withValues(alpha: 0.10 + 0.22 * k));
    canvas.drawCircle(anchor, 2.6, Paint()..color = const Color(0xFFFFE9A8).withValues(alpha: 0.7 + 0.3 * k));
  }

  /// Sonar rings expanding from the exit country.
  void _ripples(Canvas canvas, Offset anchor, Color color, double r) {
    for (var i = 0; i < 2; i++) {
      final k = (s._clock * 0.5 + i * 0.5) % 1.0;
      canvas.drawCircle(anchor, 6 + k * r * 0.28, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = color.withValues(alpha: 0.55 * (1 - k)));
    }
  }

  void _drawCountries(Canvas canvas, Offset c, double r, double cr, double sr, double ct,
      double st, GlobeMarker? active, double pulse) {
    final w = s.widget;
    final alive = <String>{for (final m in w.markers) m.iso};
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xAA061226);
    for (final country in World.countries) {
      final path = Path();
      var any = false;
      var minX = double.infinity, minY = double.infinity;
      var maxX = -double.infinity, maxY = -double.infinity;
      var polyIndex = -1;
      for (final poly in country.polys) {
        polyIndex++;
        final rz0 = poly.cz * cr - poly.cx * sr;
        final czv = poly.cy * st + rz0 * ct;
        if (czv < poly.cullZ) continue;
        final v = poly.v;
        for (var i = 0; i < v.length; i += 3) {
          final vx = v[i], vy = v[i + 1], vz = v[i + 2];
          final x = vx * cr + vz * sr;
          final z0 = vz * cr - vx * sr;
          final y = vy * ct - z0 * st;
          final z = vy * st + z0 * ct;
          double px, py;
          if (z >= 0) {
            px = c.dx + x * r;
            py = c.dy - y * r;
          } else {
            // Behind the horizon: slide the vertex just outside the limb so the
            // outline keeps hugging the edge and is clipped by the globe circle.
            final l = math.sqrt(x * x + y * y);
            final k = l < 1e-4 ? 1.0 : 1.03 / l;
            px = c.dx + x * k * r;
            py = c.dy - y * k * r;
          }
          if (i == 0) {
            path.moveTo(px, py);
          } else {
            path.lineTo(px, py);
          }
          // The flag is fitted to the mainland (largest outline), so Alaska or
          // overseas islands never stretch it.
          if (polyIndex == 0 || country.polys.length == 1) {
            if (px < minX) minX = px;
            if (px > maxX) maxX = px;
            if (py < minY) minY = py;
            if (py > maxY) maxY = py;
          }
        }
        path.close();
        any = true;
      }
      if (!any) continue;
      final fill = _fillFor(country.iso);
      final paint = Paint()..isAntiAlias = true;
      if (fill.colors.length <= 2 || maxX - minX < 1 || maxY - minY < 1) {
        paint.color = fill.colors.first;
      } else if (fill.vertical) {
        paint.shader = ui.Gradient.linear(Offset(minX, 0), Offset(maxX, 0), fill.colors, fill.stops);
      } else {
        paint.shader = ui.Gradient.linear(Offset(0, minY), Offset(0, maxY), fill.colors, fill.stops);
      }
      canvas.drawPath(path, paint);
      final isActive = active?.iso == country.iso;
      final isFocus = w.focusIso == country.iso;
      final isAlive = alive.contains(country.iso);
      // Countries with a verified working config wear their REAL flag on the
      // surface (fitted to the mainland), under the same day/night shading.
      if ((isAlive || isActive) && maxX - minX > 7 && maxY - minY > 5) {
        canvas.save();
        canvas.clipPath(path);
        FlagArt.of(country.iso).paint(canvas, Rect.fromLTRB(minX, minY, maxX, maxY));
        canvas.drawPath(path, Paint()..color = const Color(0x2E0B2347));
        canvas.restore();
      }
      canvas.drawPath(path, border);
      if (isActive || isFocus) {
        canvas.drawPath(path, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.10 + 0.08 * pulse));
      }
      if (isAlive || isActive) {
        // Golden aura on every border of a live country; the exit country burns brighter.
        const gold = Color(0xFFFFC857);
        canvas.drawPath(path, Paint()
          ..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round
          ..strokeWidth = isActive ? 7.0 : 4.6
          ..color = gold.withValues(alpha: (isActive ? 0.26 : 0.14) + 0.10 * pulse));
        canvas.drawPath(path, Paint()
          ..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round
          ..strokeWidth = isActive ? 2.2 : 1.5
          ..color = (isActive ? const Color(0xFFFFE9A8) : gold).withValues(alpha: 0.95));
      }
      if (isFocus && !isActive) {
        canvas.drawPath(path, Paint()
          ..style = PaintingStyle.stroke..strokeWidth = 1.6
          ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.95));
      }
    }
  }

  /// Fallback while the outline asset is still loading: the old dotted land.
  void _drawDots(Canvas canvas, Offset c, double r, double cr, double sr, double ct, double st, Color color) {
    final g = GlobeGeometry.land;
    final pts = g.points;
    _front ??= Float32List(g.count * 2);
    _mid ??= Float32List(g.count * 2);
    _back ??= Float32List(g.count * 2);
    var nf = 0, nm = 0, nb = 0;
    for (var i = 0; i < g.count; i++) {
      final cosLat = pts[i * 4], sinLat = pts[i * 4 + 1], cosLon = pts[i * 4 + 2], sinLon = pts[i * 4 + 3];
      final sinL = sinLon * cr + cosLon * sr;
      final cosL = cosLon * cr - sinLon * sr;
      final x = cosLat * sinL;
      final z0 = cosLat * cosL;
      final y = sinLat * ct - z0 * st;
      final z = sinLat * st + z0 * ct;
      final px = c.dx + x * r, py = c.dy - y * r;
      if (z > 0.35) {
        _front![nf++] = px; _front![nf++] = py;
      } else if (z > 0) {
        _mid![nm++] = px; _mid![nm++] = py;
      } else if (z > -0.6) {
        _back![nb++] = px; _back![nb++] = py;
      }
    }
    final dot = Paint()..strokeCap = StrokeCap.round;
    canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_mid!, 0, nm),
        dot..color = color.withValues(alpha: 0.42)..strokeWidth = r * 0.016);
    canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_front!, 0, nf),
        dot..color = color.withValues(alpha: 0.92)..strokeWidth = r * 0.019);
  }

  void _drawFlagBadge(Canvas canvas, Offset center, Country country,
      GlobeMarker marker, Color color, double pulse, bool focused) {
    final width = marker.active ? 41.0 : 34.0;
    final height = marker.active ? 29.0 : 24.0;
    final rect = Rect.fromCenter(center: center, width: width, height: height);
    final radius = Radius.circular(marker.active ? 8 : 7);

    if (marker.active || focused) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.inflate(4 + pulse * 1.4), const Radius.circular(10)),
        Paint()..color = color.withValues(alpha: marker.active ? 0.16 : 0.09),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.shift(const Offset(0, 2)), radius),
      Paint()..color = const Color(0xB8000715),
    );
    // The real flag, inset in a glass frame.
    FlagArt.of(country.iso).paint(canvas, rect.deflate(2.2), radius: marker.active ? 5.5 : 4.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(2.2), Radius.circular(marker.active ? 5.5 : 4.5)),
      Paint()
        ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight,
            const [Color(0x40FFFFFF), Color(0x00FFFFFF), Color(0x33000000)], const [0, 0.5, 1]),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = marker.active ? 1.9 : 1.2
        ..color = color.withValues(alpha: marker.active ? 0.98 : 0.7),
    );

    // A green live LED is the visual proof that this country's route passed
    // a real HTTPS probe.
    final led = Offset(rect.right - 2.0, rect.top + 2.0);
    canvas.drawCircle(led, 3.2, Paint()..color = const Color(0xFF071525));
    canvas.drawCircle(led, 2.0, Paint()..color = const Color(0xFF55E6A5));

    if (marker.active || focused) {
      final label = TextPainter(
        text: TextSpan(text: '${country.iso} ${marker.alive}', style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: 8,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.7,
        )),
        textDirection: TextDirection.ltr,
      )..layout();
      final labelRect = Rect.fromLTWH(
        rect.left + (width - label.width - 10) / 2,
        rect.bottom - 1,
        label.width + 10,
        12,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(5)),
        Paint()..color = color.withValues(alpha: 0.96),
      );
      label.paint(canvas, Offset(labelRect.center.dx - label.width / 2,
          labelRect.center.dy - label.height / 2));
    }
  }

  void _drawGrid(Canvas canvas, Offset center, double radius, Color color) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = color.withValues(alpha: 0.10);
    for (final latitude in [-60, -30, 0, 30, 60]) {
      final path = Path();
      var drawing = false;
      for (var longitude = -180; longitude <= 180; longitude += 6) {
        final lat = latitude * math.pi / 180;
        final lon = longitude * math.pi / 180;
        final v = projectPoint(math.cos(lat), math.sin(lat),
            math.cos(lon), math.sin(lon), s._rot, s._tilt);
        if (v.$3 <= 0.015) { drawing = false; continue; }
        final point = center + Offset(v.$1 * radius, -v.$2 * radius);
        if (!drawing) { path.moveTo(point.dx, point.dy); drawing = true; }
        else { path.lineTo(point.dx, point.dy); }
      }
      canvas.drawPath(path, paint);
    }
    for (var longitude = -150; longitude <= 180; longitude += 30) {
      final path = Path();
      var drawing = false;
      for (var latitude = -88; latitude <= 88; latitude += 4) {
        final lat = latitude * math.pi / 180;
        final lon = longitude * math.pi / 180;
        final v = projectPoint(math.cos(lat), math.sin(lat),
            math.cos(lon), math.sin(lon), s._rot, s._tilt);
        if (v.$3 <= 0.015) { drawing = false; continue; }
        final point = center + Offset(v.$1 * radius, -v.$2 * radius);
        if (!drawing) { path.moveTo(point.dx, point.dy); drawing = true; }
        else { path.lineTo(point.dx, point.dy); }
      }
      canvas.drawPath(path, paint);
    }
  }

  /// Great-circle arc Iran → exit country. The travelling light is faster
  /// when the measured tunnel latency is lower: you can *see* your speed.
  void _arc(Canvas canvas, double r, Offset c, Country? to, Color color) {
    if (to == null) return;
    (double, double, double) unit(Country k) {
      final la = k.lat * math.pi / 180, lo = k.lon * math.pi / 180;
      return (math.cos(la) * math.cos(lo), math.sin(la), math.cos(la) * math.sin(lo));
    }
    final a = unit(iranCountry), b = unit(to);
    final dot = (a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3).clamp(-1.0, 1.0);
    final omega = math.acos(dot);
    if (omega < 0.01) return;
    final path = Path();
    var started = false;
    Offset? head;
    final rtt = s.widget.rttMs;
    final speed = rtt <= 0 ? 0.45 : (0.95 - rtt / 1800).clamp(0.12, 0.95);
    final t0 = (s._clock * speed) % 1.0;
    const steps = 40;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final k1 = math.sin((1 - t) * omega) / math.sin(omega), k2 = math.sin(t * omega) / math.sin(omega);
      final x = a.$1 * k1 + b.$1 * k2, y = a.$2 * k1 + b.$2 * k2, z = a.$3 * k1 + b.$3 * k2;
      final lift = 1 + 0.18 * math.sin(math.pi * t) * math.min(1, omega);
      final lat = math.asin((y).clamp(-1.0, 1.0)), lon = math.atan2(z, x);
      final v = projectPoint(math.cos(lat), math.sin(lat), math.cos(lon), math.sin(lon), s._rot, s._tilt);
      if (v.$3 < -0.15) { started = false; continue; }
      final p = c + Offset(v.$1 * r * lift, -v.$2 * r * lift);
      if (!started) { path.moveTo(p.dx, p.dy); started = true; } else { path.lineTo(p.dx, p.dy); }
      if ((t - t0).abs() < 1 / steps) head = p;
    }
    canvas.drawPath(path, Paint()
      ..style = PaintingStyle.stroke..strokeWidth = 2.2..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.75));
    if (head != null) {
      canvas.drawCircle(head, 4.5, Paint()..color = color);
      canvas.drawCircle(head, 10, Paint()..color = color.withValues(alpha: 0.25));
    }
  }

  @override
  bool shouldRepaint(covariant _GlobePainter old) => true;
}
