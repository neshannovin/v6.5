import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// One closed outline of a country, stored as unit vectors (X,Y,Z triples) so
/// the globe can rotate it with a handful of multiplications per vertex.
class WorldPoly {
  WorldPoly(this.v, this.cx, this.cy, this.cz, this.spread)
      : cullZ = spread >= math.pi / 2 ? -2.0 : -math.sin(spread);
  final Float32List v;
  final double cx, cy, cz;
  final double spread;
  /// Rotated centroid depth below which the whole outline is behind the horizon.
  final double cullZ;
}

class WorldCountry {
  WorldCountry(this.iso, this.polys);
  final String iso;
  final List<WorldPoly> polys;
}

/// Natural Earth 1:50m country outlines, simplified offline into
/// `assets/world.bin` (~100 KB). Loaded once, parsed once.
class World {
  static List<WorldCountry> countries = const [];
  static bool get ready => countries.isNotEmpty;
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      final data = await rootBundle.load('assets/world.bin');
      countries = parse(data);
    } catch (_) {
      countries = const [];
    }
  }

  static List<WorldCountry> parse(ByteData d) {
    if (d.lengthInBytes < 6 || d.getUint8(0) != 0x53 || d.getUint8(1) != 0x57) return const [];
    var o = 4;
    final n = d.getUint16(o, Endian.little);
    o += 2;
    final out = <WorldCountry>[];
    for (var i = 0; i < n; i++) {
      final iso = String.fromCharCodes([d.getUint8(o), d.getUint8(o + 1)]);
      o += 2;
      final polyCount = d.getUint16(o, Endian.little);
      o += 2;
      final polys = <WorldPoly>[];
      for (var p = 0; p < polyCount; p++) {
        final pts = d.getUint16(o, Endian.little);
        o += 2;
        final v = Float32List(pts * 3);
        var sx = 0.0, sy = 0.0, sz = 0.0;
        for (var k = 0; k < pts; k++) {
          final lon = d.getInt16(o, Endian.little) / 100 * math.pi / 180;
          final lat = d.getInt16(o + 2, Endian.little) / 100 * math.pi / 180;
          o += 4;
          final cl = math.cos(lat);
          final x = cl * math.sin(lon), y = math.sin(lat), z = cl * math.cos(lon);
          v[k * 3] = x;
          v[k * 3 + 1] = y;
          v[k * 3 + 2] = z;
          sx += x;
          sy += y;
          sz += z;
        }
        final len = math.sqrt(sx * sx + sy * sy + sz * sz);
        final cx = len < 1e-6 ? 0.0 : sx / len, cy = len < 1e-6 ? 1.0 : sy / len, cz = len < 1e-6 ? 0.0 : sz / len;
        var maxAngle = 0.0;
        for (var k = 0; k < pts; k++) {
          final dot = (v[k * 3] * cx + v[k * 3 + 1] * cy + v[k * 3 + 2] * cz).clamp(-1.0, 1.0);
          final a = math.acos(dot);
          if (a > maxAngle) maxAngle = a;
        }
        polys.add(WorldPoly(v, cx, cy, cz, maxAngle));
      }
      out.add(WorldCountry(iso, polys));
    }
    return out;
  }
}
