import 'package:flutter_test/flutter_test.dart';
import 'package:sohrabi/data/flags.dart';
import 'package:sohrabi/data/geo.dart';

void main() {
  group('Vector flags', () {
    test('every country the atlas knows has a real flag', () {
      for (final iso in countries.keys) {
        expect(FlagArt.of(iso).known, isTrue, reason: '$iso has no flag spec');
      }
    });

    test('striped flags expose their colours for the globe surface', () {
      final fr = FlagArt.of('FR');
      expect(fr.bandsVertical, isTrue);
      expect(fr.bands.length, 3);
      final de = FlagArt.of('DE');
      expect(de.bandsVertical, isFalse);
      expect(de.bands.length, 3);
    });

    test('a symbol-on-field flag keeps its field and adds the accent', () {
      final jp = FlagArt.of('JP');
      expect(jp.bands.length, 2);
    });

    test('unknown territories get a stable fallback colour, not a crash', () {
      final a = FlagArt.of('ZZ');
      final b = FlagArt.of('ZZ');
      expect(a.known, isFalse);
      expect(identical(a, b), isTrue);
      expect(a.bands.length, 1);
    });
  });
}
