import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Real national flags, drawn as vectors (no emoji, no image assets).
///
/// Windows has no colour-flag emoji font, so the old badges showed two letters.
/// Every flag here is a tiny program: stripes, crosses, discs, stars, a union
/// jack. Detailed coats of arms are simplified to their dominant shape/colour,
/// which keeps each flag recognisable at 24 px and costs almost nothing to draw.
///
/// Mini-language (layers separated by `;`, drawn in order):
///   H:rwb  horizontal stripes   V:rwb  vertical stripes (digits = weights)
///   R:c@x,y,w,h rect   C:c@x,y,r circle   S:c@x,y,r star   P:c@x,t plus-cross
///   Q:c@x,y,s swiss cross   X:c@t saltire   Z:c@t / diagonal   W:c@t \ diagonal
///   T:c@d hoist triangle   Y:c@x1,y1,x2,y2,... polygon   D:c@w,h diamond
///   J@w,h union jack canton.   x/w are fractions of width; y/h/r of height.
const Map<String, String> _flagSpecs = {
  'IR': 'H:gwr;C:r@.5,.5,.1',
  'US': 'H:rwrwrwrwrwrwr;R:n@0,0,.4,.538;S:w@.07,.1,.045;S:w@.2,.1,.045;S:w@.33,.1,.045;S:w@.135,.27,.045;S:w@.265,.27,.045;S:w@.07,.44,.045;S:w@.2,.44,.045;S:w@.33,.44,.045',
  'CA': 'V:r1w2r1;S:r@.5,.5,.28',
  'MX': 'V:dwr;C:m@.5,.5,.1',
  'BR': 'H:g;D:y@.42,.4;C:n@.5,.5,.22;R:w@.36,.47,.28,.06',
  'AR': 'H:lwl;C:y@.5,.5,.09',
  'CL': 'H:wr;R:b@0,0,.33,.5;S:w@.165,.25,.17',
  'CO': 'H:y2n1r1',
  'PE': 'V:rwr',
  'VE': 'H:ybr',
  'EC': 'H:y2n1r1',
  'BO': 'H:ryg',
  'UY': 'H:wbwbwbwbw;R:w@0,0,.33,.55;C:y@.165,.275,.13',
  'PY': 'H:rwn',
  'GB': 'H:n;J',
  'IE': 'V:gwo',
  'FR': 'V:nwr',
  'DE': 'H:kry',
  'NL': 'H:rwb',
  'BE': 'V:kyr',
  'LU': 'H:rwl',
  'CH': 'H:r;Q:w@.5,.5,.62',
  'AT': 'H:rwr',
  'IT': 'V:gwr',
  'ES': 'H:r1y2r1',
  'PT': 'V:d2r3;C:y@.4,.5,.17',
  'SE': 'H:b;P:y@.36,.2',
  'NO': 'H:r;P:w@.36,.22;P:n@.36,.12',
  'FI': 'H:w;P:b@.36,.2',
  'DK': 'H:r;P:w@.36,.16',
  'IS': 'H:b;P:w@.36,.22;P:r@.36,.11',
  'PL': 'H:wr',
  'CZ': 'H:wr;Y:b@0,0,.5,.5,0,1',
  'SK': 'H:wbr;R:r@.2,.2,.2,.45',
  'HU': 'H:rwg',
  'RO': 'V:nyr',
  'BG': 'H:wgr',
  'GR': 'H:bwbwbwbwb;R:b@0,0,.38,.56;R:w@.15,0,.08,.56;R:w@0,.24,.38,.08',
  'RS': 'H:rbw',
  'HR': 'H:rwb;R:r@.44,.3,.12,.4',
  'SI': 'H:wbr',
  'AL': 'H:r;C:k@.5,.5,.2',
  'MD': 'V:nyr;C:m@.5,.5,.12',
  'UA': 'H:by',
  'BY': 'H:r2g1;R:w@0,0,.1,1',
  'LT': 'H:ydr',
  'LV': 'H:m2w1m2',
  'EE': 'H:nkw',
  'RU': 'H:wbr',
  'CY': 'H:w;C:o@.5,.45,.18',
  'TR': 'H:r;C:w@.38,.5,.25;C:r@.43,.5,.2;S:w@.55,.5,.1',
  'ME': 'H:m;R:y@.04,.06,.92,.88;R:m@.07,.12,.86,.76;C:y@.5,.5,.15',
  'MK': 'H:r;X:y@.1;P:y@.5,.1;C:r@.5,.5,.19;C:y@.5,.5,.14',
  'BA': 'H:n;Y:y@.2,0,.78,0,.78,1',
  'XK': 'H:n;C:y@.5,.55,.16;S:w@.3,.2,.07;S:w@.4,.15,.07;S:w@.5,.13,.07;S:w@.6,.15,.07;S:w@.7,.2,.07',
  'AD': 'V:byr',
  'MC': 'H:rw',
  'SM': 'H:wl',
  'VA': 'V:yw',
  'LI': 'H:nr;S:y@.2,.25,.12',
  'MT': 'V:wr',
  'AX': 'H:b;P:y@.36,.22;P:r@.36,.11',
  'FO': 'H:w;P:b@.36,.22;P:r@.36,.11',
  'GL': 'H:wr;C:r@.38,.5,.2',
  'GE': 'H:w;P:r@.5,.18',
  'AM': 'H:rbo',
  'AZ': 'H:lrg;C:w@.5,.5,.12;C:r@.54,.5,.1;S:w@.6,.5,.05',
  'KZ': 'H:l;C:y@.5,.5,.2;R:y@0,.1,.06,.8',
  'UZ': 'H:l8r.5w7r.5d8',
  'TM': 'H:d;R:m@.1,0,.15,1',
  'TJ': 'H:r2w3d2',
  'KG': 'H:r;C:y@.5,.5,.26;C:r@.5,.5,.16',
  'AF': 'V:krg;C:w@.5,.5,.12',
  'PK': 'H:d;R:w@0,0,.25,1;C:w@.6,.5,.2;C:d@.65,.5,.17;S:w@.7,.38,.07',
  'IN': 'H:owg;C:n@.5,.5,.13',
  'BD': 'H:d;C:r@.45,.5,.2',
  'LK': 'H:y;R:m@.04,.08,.92,.84;R:g@.06,.12,.17,.76;R:o@.25,.12,.17,.76',
  'NP': 'H:n;Y:r@.05,.05,.8,.5,.05,.5;Y:r@.05,.5,.8,.95,.05,.95',
  'BT': 'H:y;Y:o@0,1,1,0,1,1;C:w@.5,.5,.18',
  'MV': 'H:r;R:d@.2,.2,.6,.6;C:w@.5,.5,.18;C:d@.55,.5,.15',
  'CN': 'H:r;S:y@.17,.27,.2;S:y@.34,.1,.05;S:y@.4,.2,.05;S:y@.4,.33,.05;S:y@.34,.43,.05',
  'HK': 'H:r;C:w@.5,.5,.22',
  'MO': 'H:d;C:w@.5,.5,.2',
  'TW': 'H:r;R:n@0,0,.5,.5;C:w@.25,.25,.14',
  'JP': 'H:w;C:r@.5,.5,.3',
  'KR': 'H:w;C:r@.5,.5,.22;C:n@.5,.55,.11',
  'KP': 'H:n3w.4r10w.4n3;C:w@.35,.5,.2;S:r@.35,.5,.16',
  'MN': 'V:rbr;S:y@.17,.3,.1',
  'VN': 'H:r;S:y@.5,.5,.3',
  'LA': 'H:r1n2r1;C:w@.5,.5,.17',
  'KH': 'H:n1r2n1;R:w@.38,.4,.24,.15',
  'TH': 'H:r1w1n2w1r1',
  'MM': 'H:ygr;S:w@.5,.5,.28',
  'MY': 'H:rwrwrwrwrwrwrwrwrwrwrwrwr;R:n@0,0,.5,.5;C:y@.2,.25,.15;S:y@.33,.25,.1',
  'SG': 'H:rw;C:w@.2,.25,.16;C:r@.24,.25,.13;S:w@.32,.25,.05',
  'BN': 'H:y;C:r@.5,.5,.2',
  'ID': 'H:rw',
  'PH': 'H:nr;Y:w@0,0,.5,.5,0,1;S:y@.15,.5,.1',
  'TL': 'H:r;Y:y@0,0,.65,.5,0,1;Y:k@0,0,.4,.5,0,1;S:w@.14,.5,.08',
  'PG': 'H:k;Y:r@0,0,1,0,1,1;S:y@.75,.3,.14;S:w@.25,.7,.1',
  'AU': 'H:n;J@.5,.5;S:w@.25,.78,.11;S:w@.72,.3,.06;S:w@.84,.52,.06;S:w@.72,.76,.06;S:w@.62,.54,.04',
  'NZ': 'H:n;J@.5,.5;S:r@.75,.28,.07;S:r@.84,.5,.07;S:r@.66,.5,.07;S:r@.75,.8,.07',
  'FJ': 'H:l;J@.5,.5',
  'WS': 'H:r;R:n@0,0,.5,.5;S:w@.25,.25,.1',
  'TO': 'H:r;R:w@0,0,.4,.6;R:r@.17,.12,.06,.36;R:r@.1,.25,.2,.1',
  'SB': 'H:g;Y:b@0,0,1,0,0,1;Z:y@.1;S:w@.15,.2,.1',
  'TV': 'H:l;J@.5,.5;S:y@.65,.3,.07;S:y@.8,.55,.07;S:y@.65,.78,.07',
  'SA': 'H:d;R:w@.2,.62,.6,.05;R:w@.25,.25,.5,.1',
  'AE': 'H:gwk;R:r@0,0,.25,1',
  'QA': 'H:m;R:w@0,0,.28,1',
  'BH': 'H:r;R:w@0,0,.28,1',
  'KW': 'H:gwr;Y:k@0,0,.28,.33,.28,.67,0,1',
  'OM': 'H:wrd;R:r@0,0,.3,1',
  'YE': 'H:rwk',
  'IQ': 'H:rwk;R:d@.35,.45,.3,.1',
  'SY': 'H:rwk;S:d@.35,.5,.08;S:d@.65,.5,.08',
  'JO': 'H:kwg;Y:r@0,0,.5,.5,0,1;S:w@.17,.5,.09',
  'LB': 'H:r1w2r1;S:d@.5,.5,.2',
  'IL': 'H:w;R:b@0,.12,1,.1;R:b@0,.78,1,.1;S:b@.5,.5,.2',
  'PS': 'H:kwd;Y:r@0,0,.3,.5,0,1',
  'EG': 'H:rwk;S:y@.5,.5,.1',
  'LY': 'H:r1k2g1;C:w@.5,.5,.14;C:k@.54,.5,.12',
  'TN': 'H:r;C:w@.5,.5,.25;C:r@.5,.5,.18;C:w@.53,.5,.15',
  'DZ': 'V:wd;C:r@.5,.5,.2',
  'MA': 'H:r;S:d@.5,.5,.22',
  'MR': 'H:r1d6r1;C:y@.5,.5,.16',
  'SD': 'H:rwk;Y:g@0,0,.35,.5,0,1',
  'SS': 'H:k3w1r3w1g3;Y:b@0,0,.4,.5,0,1;S:y@.12,.5,.1',
  'ER': 'H:gb;Y:r@0,0,1,.5,0,1',
  'ET': 'H:gyr;C:b@.5,.5,.2;S:y@.5,.5,.12',
  'DJ': 'H:lg;Y:w@0,0,.45,.5,0,1;S:r@.15,.5,.1',
  'SO': 'H:l;S:w@.5,.5,.22',
  'KE': 'H:k4w1r4w1g4;C:m@.5,.5,.18',
  'UG': 'H:kyrkyr;C:w@.5,.5,.2;C:k@.5,.5,.1',
  'TZ': 'H:l;Y:g@0,0,1,0,0,1;Z:y@.4;Z:k@.28',
  'RW': 'H:l2y1g1;C:y@.82,.25,.13',
  'BI': 'H:g;Y:r@0,0,1,0,.5,.5;Y:r@0,1,1,1,.5,.5;X:w@.1;C:w@.5,.5,.2',
  'CD': 'H:l;Z:y@.22;Z:r@.15;S:y@.2,.2,.14',
  'CG': 'H:y;Y:g@0,0,.65,0,0,1;Y:r@1,0,1,1,.35,1',
  'CF': 'H:nwgy;R:r@.42,0,.16,1;S:y@.12,.12,.08',
  'GA': 'H:gyb',
  'CM': 'V:gry;S:y@.5,.5,.15',
  'GQ': 'H:gwr;Y:l@0,0,.25,.5,0,1',
  'TD': 'V:nyr',
  'NE': 'H:owd;C:o@.5,.5,.1',
  'NG': 'V:gwg',
  'BJ': 'H:yr;R:g@0,0,.4,1',
  'TG': 'H:gygyg;R:r@0,0,.4,.6;S:w@.2,.3,.14',
  'GH': 'H:ryg;S:k@.5,.5,.18',
  'CI': 'V:owg',
  'BF': 'H:rg;S:y@.5,.5,.18',
  'ML': 'V:gyr',
  'SN': 'V:gyr;S:d@.5,.5,.14',
  'GM': 'H:r3w1b2w1g3',
  'GW': 'H:yg;R:r@0,0,.33,1;S:k@.16,.5,.15',
  'GN': 'V:ryg',
  'SL': 'H:gwb',
  'LR': 'H:rwrwrwrwrwrwrwrwrwrwr;R:n@0,0,.3,.55;S:w@.15,.275,.16',
  'CV': 'H:n8w1r1w1n3',
  'ST': 'H:g1y2g1;Y:r@0,0,.3,.5,0,1;S:k@.5,.5,.1;S:k@.7,.5,.1',
  'AO': 'H:rk;C:y@.5,.5,.14',
  'ZM': 'H:d;R:r@.7,.5,.1,.5;R:k@.8,.5,.1,.5;R:o@.9,.5,.1,.5',
  'ZW': 'H:dyrkryd;Y:w@0,0,.4,.5,0,1;Y:k@0,.1,.28,.5,0,.9;S:r@.12,.5,.1',
  'MZ': 'H:d5w1k5w1y5;Y:r@0,0,.4,.5,0,1;S:y@.15,.5,.1',
  'MW': 'H:krd;C:r@.5,.16,.1',
  'NA': 'H:g;Y:b@0,0,1,0,0,1;Z:w@.36;Z:r@.22;S:y@.18,.2,.12',
  'BW': 'H:l6w1k4w1l6',
  'ZA': 'H:rn;Y:w@0,0,.45,.5,0,1;R:d@.3,.4,.7,.2;Y:d@0,.07,.4,.5,0,.93;Y:y@0,.2,.25,.5,0,.8;Y:k@0,.27,.18,.5,0,.73',
  'LS': 'H:b2w3g2;C:k@.5,.5,.12',
  'SZ': 'H:n1y.5r4y.5n1;R:k@.35,.4,.3,.2',
  'MG': 'H:rg;R:w@0,0,.33,1',
  'MU': 'H:rnyg',
  'SC': 'H:r;Y:n@0,1,0,0,.33,0;Y:y@0,1,.33,0,.66,0;Y:r@0,1,.66,0,1,0;Y:w@0,1,1,0,1,.5;Y:g@0,1,1,.5,1,1',
  'KM': 'H:y;R:g@0,.5,1,.25',
  'EH': 'H:kwg;Y:r@0,0,.4,.5,0,1',
  'CU': 'H:bwbwb;Y:r@0,0,.5,.5,0,1;S:w@.17,.5,.15',
  'DO': 'H:r;R:b@0,0,.5,.5;R:b@.5,.5,.5,.5;P:w@.5,.18',
  'HT': 'H:nr',
  'JM': 'H:k;Y:g@0,0,1,0,.5,.5;Y:g@0,1,1,1,.5,.5;X:y@.14',
  'BS': 'H:lyl;Y:k@0,0,.43,.5,0,1',
  'BB': 'V:nyn;R:k@.48,.3,.04,.4',
  'TT': 'H:r;W:w@.5;W:k@.34',
  'GD': 'H:r;Y:y@.14,.14,.86,.14,.5,.5;Y:y@.14,.86,.86,.86,.5,.5;Y:g@.14,.14,.5,.5,.14,.86;Y:g@.86,.14,.5,.5,.86,.86;C:r@.5,.5,.12;S:y@.5,.5,.09',
  'LC': 'H:l;Y:w@.5,.2,.72,.8,.28,.8;Y:k@.5,.3,.64,.74,.36,.74',
  'VC': 'V:nyg',
  'KN': 'H:r;Y:g@0,0,1,0,0,1;Z:y@.4;Z:k@.28;S:w@.35,.5,.1',
  'AG': 'H:r;Y:k@0,0,1,0,.5,.62;S:y@.5,.3,.14',
  'DM': 'H:d;P:w@.5,.28;P:k@.5,.2;P:y@.5,.12;C:r@.5,.5,.2',
  'BZ': 'H:r1n8r1;C:w@.5,.5,.3',
  'GT': 'V:lwl',
  'HN': 'H:nwn;S:n@.5,.5,.1',
  'SV': 'H:nwn',
  'NI': 'H:nwn',
  'CR': 'H:n1w1r2w1n1',
  'PA': 'H:w;R:r@.5,0,.5,.5;R:n@0,.5,.5,.5;S:n@.25,.25,.12;S:r@.75,.75,.12',
  'PR': 'H:rwrwr;Y:n@0,0,.5,.5,0,1;S:w@.17,.5,.12',
  'SR': 'H:g2w1r4w1g2;S:y@.5,.5,.2',
  'GY': 'H:g;Y:w@0,0,1,.5,0,1;Y:y@0,.06,.88,.5,0,.94;Y:k@0,0,.38,.5,0,1;Y:r@0,.12,.7,.5,0,.88',
  'PW': 'H:l;C:y@.45,.5,.3',
  'MH': 'H:n;Y:o@0,1,1,0,1,.6;S:w@.2,.25,.12',
  'FM': 'H:l;S:w@.5,.5,.1;S:w@.5,.2,.1;S:w@.3,.5,.1;S:w@.7,.5,.1;S:w@.5,.8,.1',
  'NR': 'H:n;R:y@0,.47,1,.06;S:w@.25,.72,.12',
  'VU': 'H:rg;Y:y@0,0,.55,.5,0,1;Y:k@0,.1,.4,.5,0,.9',
  'CW': 'H:n;R:y@0,.62,1,.08;S:w@.15,.18,.08',
  'AW': 'H:l;R:y@0,.6,1,.05;R:y@0,.7,1,.05;S:r@.17,.2,.1',
};

const Map<String, Color> _pal = {
  'r': Color(0xFFD21034), 'w': Color(0xFFFFFFFF), 'b': Color(0xFF0F47AF),
  'k': Color(0xFF151515), 'g': Color(0xFF16A34A), 'y': Color(0xFFFCD116),
  'o': Color(0xFFFF8200), 'l': Color(0xFF4FA3E0), 'n': Color(0xFF0B2A6F),
  'd': Color(0xFF007A3D), 'm': Color(0xFF8A1538), 'p': Color(0xFF6A2C91),
};

class _Layer {
  _Layer(this.type, this.body, this.args);
  final String type;
  final String body;
  final List<double> args;
}

class FlagArt {
  FlagArt._(this.layers, this.bands, this.weights, this.bandsVertical, this.known);
  final List<_Layer> layers;
  /// Colours used to paint this country's surface on the globe.
  final List<Color> bands;
  final List<double> weights;
  /// true: bands run left→right (vertical stripes); false: top→bottom.
  final bool bandsVertical;
  final bool known;

  static final Map<String, FlagArt> _cache = {};

  static FlagArt of(String iso) => _cache.putIfAbsent(iso, () => _build(iso));

  static FlagArt _build(String iso) {
    final spec = _flagSpecs[iso];
    if (spec == null) {
      final h = (iso.codeUnits.fold<int>(7, (a, b) => a * 31 + b) % 360).toDouble();
      final c = HSLColor.fromAHSL(1, h, 0.38, 0.42).toColor();
      return FlagArt._(const <_Layer>[], [c], [1.0], false, false);
    }
    final layers = [for (final part in spec.split(';')) _parse(part)];
    var bands = <Color>[];
    var weights = <double>[];
    var vertical = false;
    final first = layers.first;
    if (first.type == 'H' || first.type == 'V') {
      vertical = first.type == 'V';
      for (final (c, w) in _stripes(first.body)) {
        if (bands.isNotEmpty && bands.last == c) {
          weights[weights.length - 1] += w;
        } else {
          bands.add(c);
          weights.add(w);
        }
      }
      // Many-stripe flags (US, MY, LR…): collapse to their three dominant
      // colours, canton colour last, so the country keeps its identity.
      if (bands.length > 3) {
        final totals = <Color, double>{};
        final order = <Color>[];
        for (var i = 0; i < bands.length; i++) {
          totals.update(bands[i], (v) => v + weights[i], ifAbsent: () {
            order.add(bands[i]);
            return weights[i];
          });
        }
        final sum = totals.values.fold<double>(0, (a, b) => a + b);
        for (final l in layers.skip(1)) {
          if (l.type == 'R' || l.type == 'Y' || l.type == 'J') {
            final c = l.type == 'J' ? const Color(0xFF012169)
                : _pal[l.body.isEmpty ? 'w' : l.body[0]];
            if (c != null && !totals.containsKey(c)) {
              totals[c] = sum * 0.6;
              order.add(c);
            }
            break;
          }
        }
        order.sort((a, b) => totals[b]!.compareTo(totals[a]!));
        final keep = order.take(3).toSet();
        final firstSeen = [for (final c in order) if (keep.contains(c)) c];
        bands = firstSeen;
        weights = [for (final c in firstSeen) totals[c]!];
      }
      if (bands.length == 1) {
        for (final l in layers.skip(1)) {
          final code = l.body.isEmpty ? '' : l.body[0];
          final c = l.type == 'J' ? const Color(0xFFC8102E) : _pal[code];
          if (c != null && c != bands.first) {
            bands = [bands.first, c];
            weights = [0.72, 0.28];
            break;
          }
        }
      }
    }
    return FlagArt._(layers, bands, weights, vertical, true);
  }

  static _Layer _parse(String s) {
    final at = s.indexOf('@');
    final head = at < 0 ? s : s.substring(0, at);
    final args = at < 0
        ? <double>[]
        : s.substring(at + 1).split(',').map((e) => double.tryParse(e) ?? 0.0).toList();
    final colon = head.indexOf(':');
    final type = colon < 0 ? head : head.substring(0, colon);
    final body = colon < 0 ? '' : head.substring(colon + 1);
    return _Layer(type, body, args);
  }

  static List<(Color, double)> _stripes(String body) {
    final out = <(Color, double)>[];
    var number = '';
    void flush() {
      if (number.isNotEmpty && out.isNotEmpty) {
        final w = double.tryParse(number) ?? 1.0;
        out[out.length - 1] = (out.last.$1, w);
      }
      number = '';
    }
    for (var i = 0; i < body.length; i++) {
      final ch = body[i];
      final isNum = (ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) || ch == '.';
      if (isNum) {
        number += ch;
      } else {
        flush();
        out.add((_pal[ch] ?? const Color(0xFF888888), 1.0));
      }
    }
    flush();
    return out;
  }

  Color _c(_Layer l) => _pal[l.body.isEmpty ? 'w' : l.body[0]] ?? const Color(0xFFFFFFFF);

  /// Paints the flag filling [r] (clipped to a rounded rect of [radius]).
  void paint(Canvas canvas, Rect r, {double radius = 0}) {
    canvas.save();
    if (radius > 0) {
      canvas.clipRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)));
    } else {
      canvas.clipRect(r);
    }
    if (!known) {
      canvas.drawRect(r, Paint()..color = bands.first);
      canvas.restore();
      return;
    }
    final p = Paint()..isAntiAlias = true;
    double x(double f) => r.left + f * r.width;
    double y(double f) => r.top + f * r.height;
    final h = r.height;
    for (final l in layers) {
      final a = l.args;
      double arg(int i, [double d = 0]) => i < a.length ? a[i] : d;
      switch (l.type) {
        case 'H':
        case 'V':
          final st = _stripes(l.body);
          final total = st.fold<double>(0, (s, e) => s + e.$2);
          var acc = 0.0;
          for (final (c, w) in st) {
            final from = acc / total, to = (acc + w) / total;
            acc += w;
            final rect = l.type == 'H'
                ? Rect.fromLTRB(r.left, y(from) - 0.3, r.right, y(to) + 0.3)
                : Rect.fromLTRB(x(from) - 0.3, r.top, x(to) + 0.3, r.bottom);
            canvas.drawRect(rect, p..color = c);
          }
        case 'R':
          canvas.drawRect(Rect.fromLTWH(x(arg(0)), y(arg(1)), arg(2) * r.width, arg(3) * h), p..color = _c(l));
        case 'C':
          canvas.drawCircle(Offset(x(arg(0)), y(arg(1))), arg(2) * h, p..color = _c(l));
        case 'S':
          canvas.drawPath(_star(Offset(x(arg(0)), y(arg(1))), arg(2) * h), p..color = _c(l));
        case 'M':
          final mc = Offset(x(arg(0)), y(arg(1)));
          final big = Path()..addOval(Rect.fromCircle(center: mc, radius: arg(2) * h));
          final cut = Path()..addOval(Rect.fromCircle(
              center: mc + Offset(arg(2) * h * 0.35, 0), radius: arg(2) * h * 0.8));
          canvas.drawPath(Path.combine(PathOperation.difference, big, cut), p..color = _c(l));
        case 'P':
          final pt = arg(1) * h;
          p.color = _c(l);
          canvas.drawRect(Rect.fromLTWH(x(arg(0)) - pt / 2, r.top, pt, h), p);
          canvas.drawRect(Rect.fromLTWH(r.left, y(0.5) - pt / 2, r.width, pt), p);
        case 'Q':
          final qs = arg(2) * h, qt = qs / 3;
          final qc = Offset(x(arg(0)), y(arg(1)));
          p.color = _c(l);
          canvas.drawRect(Rect.fromCenter(center: qc, width: qt, height: qs), p);
          canvas.drawRect(Rect.fromCenter(center: qc, width: qs, height: qt), p);
        case 'X':
          final xs = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = arg(0) * h
            ..color = _c(l);
          canvas.drawLine(r.topLeft, r.bottomRight, xs);
          canvas.drawLine(r.bottomLeft, r.topRight, xs);
        case 'Z':
          canvas.drawLine(r.bottomLeft, r.topRight, Paint()
            ..style = PaintingStyle.stroke..strokeWidth = arg(0) * h..color = _c(l));
        case 'W':
          canvas.drawLine(r.topLeft, r.bottomRight, Paint()
            ..style = PaintingStyle.stroke..strokeWidth = arg(0) * h..color = _c(l));
        case 'T':
          canvas.drawPath(Path()
            ..moveTo(r.left, r.top)
            ..lineTo(x(arg(0, 0.5)), y(0.5))
            ..lineTo(r.left, r.bottom)..close(), p..color = _c(l));
        case 'Y':
          final poly = Path();
          for (var i = 0; i + 1 < a.length; i += 2) {
            final px = x(a[i]), py = y(a[i + 1]);
            if (i == 0) { poly.moveTo(px, py); } else { poly.lineTo(px, py); }
          }
          poly.close();
          canvas.drawPath(poly, p..color = _c(l));
        case 'D':
          final dc = r.center;
          canvas.drawPath(Path()
            ..moveTo(dc.dx - arg(0) * r.width, dc.dy)
            ..lineTo(dc.dx, dc.dy - arg(1) * h)
            ..lineTo(dc.dx + arg(0) * r.width, dc.dy)
            ..lineTo(dc.dx, dc.dy + arg(1) * h)..close(), p..color = _c(l));
        case 'J':
          _jack(canvas, Rect.fromLTWH(r.left, r.top, arg(0, 1) * r.width, arg(1, 1) * h));
      }
    }
    canvas.restore();
  }

  static Path _star(Offset c, double outer) {
    final path = Path();
    final inner = outer * 0.42;
    for (var i = 0; i < 10; i++) {
      final rad = i.isEven ? outer : inner;
      final ang = -math.pi / 2 + i * math.pi / 5;
      final pt = c + Offset(math.cos(ang) * rad, math.sin(ang) * rad);
      if (i == 0) { path.moveTo(pt.dx, pt.dy); } else { path.lineTo(pt.dx, pt.dy); }
    }
    return path..close();
  }

  static void _jack(Canvas canvas, Rect r) {
    canvas.save();
    canvas.clipRect(r);
    canvas.drawRect(r, Paint()..color = const Color(0xFF012169));
    Paint line(Color c, double w) => Paint()..style = PaintingStyle.stroke..strokeWidth = w..color = c;
    canvas.drawLine(r.topLeft, r.bottomRight, line(const Color(0xFFFFFFFF), r.height * 0.22));
    canvas.drawLine(r.bottomLeft, r.topRight, line(const Color(0xFFFFFFFF), r.height * 0.22));
    canvas.drawLine(r.topLeft, r.bottomRight, line(const Color(0xFFC8102E), r.height * 0.08));
    canvas.drawLine(r.bottomLeft, r.topRight, line(const Color(0xFFC8102E), r.height * 0.08));
    canvas.drawRect(Rect.fromCenter(center: r.center, width: r.width, height: r.height * 0.34),
        Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRect(Rect.fromCenter(center: r.center, width: r.width * 0.2, height: r.height),
        Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRect(Rect.fromCenter(center: r.center, width: r.width, height: r.height * 0.2),
        Paint()..color = const Color(0xFFC8102E));
    canvas.drawRect(Rect.fromCenter(center: r.center, width: r.width * 0.12, height: r.height),
        Paint()..color = const Color(0xFFC8102E));
    canvas.restore();
  }
}

/// A flag as a normal widget (3:2), with a hairline border and soft gloss.
class FlagIcon extends StatelessWidget {
  const FlagIcon(this.iso, {super.key, this.width = 30, this.radius = 4});
  final String iso;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: width * 2 / 3,
        child: CustomPaint(painter: _FlagPainter(iso, radius)),
      );
}

class _FlagPainter extends CustomPainter {
  _FlagPainter(this.iso, this.radius);
  final String iso;
  final double radius;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    FlagArt.of(iso).paint(canvas, rect, radius: radius);
    final rr = RRect.fromRectAndRadius(rect.deflate(0.4), Radius.circular(radius));
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0x55FFFFFF));
    canvas.drawRRect(rr, Paint()
      ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight,
          [const Color(0x30FFFFFF), const Color(0x00FFFFFF), const Color(0x22000000)], [0, 0.5, 1]));
  }

  @override
  bool shouldRepaint(covariant _FlagPainter old) => old.iso != iso || old.radius != radius;
}
