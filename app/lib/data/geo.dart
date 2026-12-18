import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

class Country {
  const Country(this.iso, this.fa, this.en, this.lat, this.lon);
  final String iso;
  final String fa;
  final String en;
  final double lat;
  final double lon;
  String get flag => String.fromCharCodes(iso.codeUnits.map((c) => 0x1F1E6 + c - 65));
  String name(bool isFa) => isFa ? fa : en;
}

const unknownCountry = Country('XX', 'نامشخص', 'Unknown', 0, 0);
const iranCountry = Country('IR', 'ایران', 'Iran', 32.4, 53.7);

const countries = <String, Country>{
  'US': Country('US', 'آمریکا', 'United States', 39.8, -98.6),
  'CA': Country('CA', 'کانادا', 'Canada', 56.1, -106.3),
  'MX': Country('MX', 'مکزیک', 'Mexico', 23.6, -102.5),
  'BR': Country('BR', 'برزیل', 'Brazil', -14.2, -51.9),
  'AR': Country('AR', 'آرژانتین', 'Argentina', -38.4, -63.6),
  'CL': Country('CL', 'شیلی', 'Chile', -35.7, -71.5),
  'CO': Country('CO', 'کلمبیا', 'Colombia', 4.6, -74.3),
  'PE': Country('PE', 'پرو', 'Peru', -9.2, -75.0),
  'GB': Country('GB', 'بریتانیا', 'United Kingdom', 54.0, -2.5),
  'IE': Country('IE', 'ایرلند', 'Ireland', 53.4, -8.2),
  'FR': Country('FR', 'فرانسه', 'France', 46.2, 2.2),
  'DE': Country('DE', 'آلمان', 'Germany', 51.2, 10.4),
  'NL': Country('NL', 'هلند', 'Netherlands', 52.1, 5.3),
  'BE': Country('BE', 'بلژیک', 'Belgium', 50.5, 4.5),
  'LU': Country('LU', 'لوکزامبورگ', 'Luxembourg', 49.8, 6.1),
  'CH': Country('CH', 'سوئیس', 'Switzerland', 46.8, 8.2),
  'AT': Country('AT', 'اتریش', 'Austria', 47.5, 14.6),
  'IT': Country('IT', 'ایتالیا', 'Italy', 41.9, 12.6),
  'ES': Country('ES', 'اسپانیا', 'Spain', 40.5, -3.7),
  'PT': Country('PT', 'پرتغال', 'Portugal', 39.4, -8.2),
  'SE': Country('SE', 'سوئد', 'Sweden', 60.1, 18.6),
  'NO': Country('NO', 'نروژ', 'Norway', 60.5, 8.5),
  'FI': Country('FI', 'فنلاند', 'Finland', 61.9, 25.7),
  'DK': Country('DK', 'دانمارک', 'Denmark', 56.3, 9.5),
  'IS': Country('IS', 'ایسلند', 'Iceland', 64.9, -19.0),
  'PL': Country('PL', 'لهستان', 'Poland', 51.9, 19.1),
  'CZ': Country('CZ', 'چک', 'Czechia', 49.8, 15.5),
  'SK': Country('SK', 'اسلواکی', 'Slovakia', 48.7, 19.7),
  'HU': Country('HU', 'مجارستان', 'Hungary', 47.2, 19.5),
  'RO': Country('RO', 'رومانی', 'Romania', 45.9, 25.0),
  'BG': Country('BG', 'بلغارستان', 'Bulgaria', 42.7, 25.5),
  'GR': Country('GR', 'یونان', 'Greece', 39.1, 21.8),
  'RS': Country('RS', 'صربستان', 'Serbia', 44.0, 21.0),
  'HR': Country('HR', 'کرواسی', 'Croatia', 45.1, 15.2),
  'SI': Country('SI', 'اسلوونی', 'Slovenia', 46.2, 14.9),
  'AL': Country('AL', 'آلبانی', 'Albania', 41.2, 20.2),
  'MD': Country('MD', 'مولداوی', 'Moldova', 47.4, 28.4),
  'UA': Country('UA', 'اوکراین', 'Ukraine', 48.4, 31.2),
  'BY': Country('BY', 'بلاروس', 'Belarus', 53.7, 27.9),
  'LT': Country('LT', 'لیتوانی', 'Lithuania', 55.2, 23.9),
  'LV': Country('LV', 'لتونی', 'Latvia', 56.9, 24.6),
  'EE': Country('EE', 'استونی', 'Estonia', 58.6, 25.0),
  'RU': Country('RU', 'روسیه', 'Russia', 61.5, 90.0),
  'CY': Country('CY', 'قبرس', 'Cyprus', 35.1, 33.4),
  'TR': Country('TR', 'ترکیه', 'Turkey', 39.0, 35.2),
  'IR': Country('IR', 'ایران', 'Iran', 32.4, 53.7),
  'IQ': Country('IQ', 'عراق', 'Iraq', 33.2, 43.7),
  'AM': Country('AM', 'ارمنستان', 'Armenia', 40.1, 45.0),
  'AZ': Country('AZ', 'آذربایجان', 'Azerbaijan', 40.1, 47.6),
  'GE': Country('GE', 'گرجستان', 'Georgia', 42.3, 43.4),
  'AE': Country('AE', 'امارات', 'UAE', 23.4, 53.8),
  'SA': Country('SA', 'عربستان', 'Saudi Arabia', 23.9, 45.1),
  'QA': Country('QA', 'قطر', 'Qatar', 25.4, 51.2),
  'BH': Country('BH', 'بحرین', 'Bahrain', 26.0, 50.6),
  'KW': Country('KW', 'کویت', 'Kuwait', 29.3, 47.5),
  'OM': Country('OM', 'عمان', 'Oman', 21.5, 55.9),
  'IL': Country('IL', 'اسرائیل', 'Israel', 31.0, 34.9),
  'JO': Country('JO', 'اردن', 'Jordan', 30.6, 36.2),
  'EG': Country('EG', 'مصر', 'Egypt', 26.8, 30.8),
  'KZ': Country('KZ', 'قزاقستان', 'Kazakhstan', 48.0, 66.9),
  'UZ': Country('UZ', 'ازبکستان', 'Uzbekistan', 41.4, 64.6),
  'AF': Country('AF', 'افغانستان', 'Afghanistan', 33.9, 67.7),
  'PK': Country('PK', 'پاکستان', 'Pakistan', 30.4, 69.3),
  'IN': Country('IN', 'هند', 'India', 20.6, 78.9),
  'BD': Country('BD', 'بنگلادش', 'Bangladesh', 23.7, 90.4),
  'LK': Country('LK', 'سریلانکا', 'Sri Lanka', 7.9, 80.8),
  'CN': Country('CN', 'چین', 'China', 35.9, 104.2),
  'HK': Country('HK', 'هنگ‌کنگ', 'Hong Kong', 22.3, 114.2),
  'TW': Country('TW', 'تایوان', 'Taiwan', 23.7, 121.0),
  'JP': Country('JP', 'ژاپن', 'Japan', 36.2, 138.3),
  'KR': Country('KR', 'کره جنوبی', 'South Korea', 35.9, 127.8),
  'MN': Country('MN', 'مغولستان', 'Mongolia', 46.9, 103.8),
  'VN': Country('VN', 'ویتنام', 'Vietnam', 14.1, 108.3),
  'TH': Country('TH', 'تایلند', 'Thailand', 15.9, 100.9),
  'KH': Country('KH', 'کامبوج', 'Cambodia', 12.6, 104.9),
  'MY': Country('MY', 'مالزی', 'Malaysia', 4.2, 101.9),
  'SG': Country('SG', 'سنگاپور', 'Singapore', 1.35, 103.8),
  'ID': Country('ID', 'اندونزی', 'Indonesia', -0.8, 113.9),
  'PH': Country('PH', 'فیلیپین', 'Philippines', 12.9, 121.8),
  'AU': Country('AU', 'استرالیا', 'Australia', -25.3, 133.8),
  'NZ': Country('NZ', 'نیوزیلند', 'New Zealand', -40.9, 174.9),
  'ZA': Country('ZA', 'آفریقای جنوبی', 'South Africa', -30.6, 22.9),
  'NG': Country('NG', 'نیجریه', 'Nigeria', 9.1, 8.7),
  'KE': Country('KE', 'کنیا', 'Kenya', -0.02, 37.9),
  'MA': Country('MA', 'مراکش', 'Morocco', 31.8, -7.1),
  'CM': Country('CM', 'کامرون', 'Cameroon', 7.4, 12.4),
  'TN': Country('TN', 'تونس', 'Tunisia', 33.9, 9.5),
  'DZ': Country('DZ', 'الجزایر', 'Algeria', 28.0, 1.7),
  'PA': Country('PA', 'پاناما', 'Panama', 8.5, -80.8),
  'CR': Country('CR', 'کاستاریکا', 'Costa Rica', 9.7, -83.8),
  'EC': Country('EC', 'اکوادور', 'Ecuador', -1.8, -78.2),
  'VE': Country('VE', 'ونزوئلا', 'Venezuela', 6.4, -66.6),
};

Country countryOf(String? iso) => countries[iso] ?? unknownCountry;

const _aliases = <String, String>{
  'united kingdom': 'GB',
  'united states': 'US',
  'south africa': 'ZA',
  'deutschland': 'DE',
  'netherlands': 'NL',
  'los angeles': 'US',
  'switzerland': 'CH',
  'philippines': 'PH',
  'kazakhstan': 'KZ',
  'luxembourg': 'LU',
  'singapore': 'SG',
  'hong kong': 'HK',
  'australia': 'AU',
  'indonesia': 'ID',
  'frankfurt': 'DE',
  'amsterdam': 'NL',
  'stockholm': 'SE',
  'lithuania': 'LT',
  'argentina': 'AR',
  'emirates': 'AE',
  'hongkong': 'HK',
  'helsinki': 'FI',
  'istanbul': 'TR',
  'new york': 'US',
  'bulgaria': 'BG',
  'thailand': 'TH',
  'malaysia': 'MY',
  'cameroon': 'CM',
  'portugal': 'PT',
  'america': 'US',
  'england': 'GB',
  'britain': 'GB',
  'germany': 'DE',
  'holland': 'NL',
  'finland': 'FI',
  'türkiye': 'TR',
  'turkiye': 'TR',
  'vietnam': 'VN',
  'albania': 'AL',
  'seattle': 'US',
  'chicago': 'US',
  'toronto': 'CA',
  'austria': 'AT',
  'romania': 'RO',
  'ukraine': 'UA',
  'estonia': 'EE',
  'armenia': 'AM',
  'georgia': 'GE',
  'bahrain': 'BH',
  'ireland': 'IE',
  'belgium': 'BE',
  'denmark': 'DK',
  'hungary': 'HU',
  'moldova': 'MD',
  'iceland': 'IS',
  'france': 'FR',
  'sweden': 'SE',
  'norway': 'NO',
  'poland': 'PL',
  'russia': 'RU',
  'turkey': 'TR',
  'taiwan': 'TW',
  'canada': 'CA',
  'london': 'GB',
  'warsaw': 'PL',
  'moscow': 'RU',
  'dallas': 'US',
  'sydney': 'AU',
  'latvia': 'LV',
  'brazil': 'BR',
  'mexico': 'MX',
  'israel': 'IL',
  'greece': 'GR',
  'serbia': 'RS',
  'cyprus': 'CY',
  'dubai': 'AE',
  'japan': 'JP',
  'tokyo': 'JP',
  'korea': 'KR',
  'india': 'IN',
  'china': 'CN',
  'paris': 'FR',
  'miami': 'US',
  'spain': 'ES',
  'italy': 'IT',
  'saudi': 'SA',
  'qatar': 'QA',
  'czech': 'CZ',
  'chile': 'CL',
  'iran': 'IR',
  'usa': 'US',
  'uae': 'AE',
  'uk': 'GB',
};

/// Country hint from a profile name: flag emoji, ISO token, English or
/// Persian name. A measured exit country always overrides this hint.
String? countryFromName(String name) {
  final runes = name.runes.toList(growable: false);
  for (var i = 0; i + 1 < runes.length; i++) {
    final a = runes[i], b = runes[i + 1];
    if (a >= 0x1F1E6 && a <= 0x1F1FF && b >= 0x1F1E6 && b <= 0x1F1FF) {
      var iso = String.fromCharCodes([a - 0x1F1E6 + 65, b - 0x1F1E6 + 65]);
      if (iso == 'UK') iso = 'GB';
      if (countries.containsKey(iso)) return iso;
    }
  }
  for (final m in _isoToken.allMatches(name)) {
    var iso = m.group(1)!;
    if (iso == 'UK') iso = 'GB';
    if (countries.containsKey(iso) && !_ambiguous.contains(iso)) return iso;
  }
  final lower = name.toLowerCase();
  for (final e in _aliases.entries) {
    if (lower.contains(e.key)) return e.value;
  }
  for (final c in countries.values) {
    if (name.contains(c.fa)) return c.iso;
  }
  return null;
}

final _isoToken = RegExp(r'(?<![A-Za-z])([A-Z]{2})(?![A-Za-z])');
const _ambiguous = {'IN', 'IS', 'IT', 'AM', 'ID', 'NO', 'OM', 'TO', 'CM'};

/// Unit vectors of land dots on a 9000-point Fibonacci sphere (Natural Earth
/// 110m land, rasterised offline). Stored as cosLat, sinLat, cosLon, sinLon.
class GlobeGeometry {
  GlobeGeometry._(this.points, this.count);
  final Float32List points;
  final int count;
  static final GlobeGeometry land = _build();

  static GlobeGeometry _build() {
    final bits = base64.decode(_landMask);
    const n = 9000;
    final ga = math.pi * (3 - math.sqrt(5));
    final out = <double>[];
    for (var i = 0; i < n; i++) {
      if ((bits[i >> 3] >> (i & 7)) & 1 == 0) continue;
      final y = 1 - (i + 0.5) / n * 2;
      final r = math.sqrt(1 - y * y);
      final th = ga * i;
      final x = math.cos(th) * r, z = math.sin(th) * r;
      final lat = math.asin(y), lon = math.atan2(z, x);
      out..add(math.cos(lat))..add(math.sin(lat))..add(math.cos(lon))..add(math.sin(lon));
    }
    return GlobeGeometry._(Float32List.fromList(out), out.length ~/ 4);
  }
}

const _landMask = 'AAAAAICQEJJCBkJICggIIUMg5gAMhIADMnIAJszMkJhxEvN2ZlNee4t/f+Xt7/2dv7329v73ytp9f3t/f+2tvL2Vt/v3Vt7Oyln5Oysz5+ak3J2VlTNzWmbOyMm5OSE75+70zJyQnzNzen5OzM25OTk35+b03JyWm3Nzem5Oze25OTUn5+b0nJyak3Nzek5Oze25OTUnp+b23Jyak3Nzam5Ozci5OT0nJ2bUnJyYkzMyek5Pzag5GTGn5ubUnJyYU3NyYkZNyKk5OTGnZsTknJiQUzNiYkZNyYkZMTGnZuTEjJyQkTNiakZMyOgZOSWjZ8TUjJiQUTNiSkZPiKkZMSWjJsSUjJ6SUXNiSkZNyCk5NSWnpsSUnJqSU3NqSk5BiSk5JSWnpMSUnJISU3NKSk5BqSkpJSWjoJSUnJISU1BKSk5BKSkoJSWipJQUnJJSUVJKCkxJKSkoJYWippQUkJJSQ0FKCgxJKSkgNYWCpJQUmJJSQUBqCgwJKSkgJYWCgNQUEBJSQUBKCg8BqSkgJIWCgNQUEIJSUkBoCgkBqSkgFIWAgNAUFoJSQkAoCgkBKSggBIWEgBAUEgJSQEAoCgsBIaAgBIWEgpAQEgJSUlEoKgkBIaEgBKSEghBQEgpSUkEIKAkFIaAoBJSEghBQEApSUkEIKAlFIaAgBJSEggBQEAoKUEEAKEhFBaAgABSAggBQEIoKUEEAKEgFBaAgEBWgggBQEIoKQFEgKkAFAaAgFBWggkBUAAoKQEEgKkJFBaAAFBWggkJUAAqKQAEhKkJFRaCAFBShAkJQAIqKQAEhKABFxaCAFBSBAmJQQAqKQAEhKAAHxaiAFBSBAmJQQAqKQAEhKgBFhKCAFBSAAmJQAAoKQAEpKAAFhKAAFBSAAkJQAAoKQAEpKAAFhKAIFBSBIlJQAAoIQFEoKAAFhKAAFBSBIlBQAIoIQFEoKAJFpaAIFBGBolBQAIoIQBEoIgJFIaAIFBGBolBABIoIQBEoIgJFIagIFBGBIlBEBIoCUBEoIgJFoIgIFAWhIlBEBIoCUBEoAkJFoIgIFAWhIlAEBIrAEREoAkJFoAgIFAEhIlAEBIpAEREoAkJFoAgIFAEjIlAEBIpAERAoAkJEoAgIFAEjIFAEhIhAERAoAEZAoAAIEAAiIFAAhIBAARAgAARAgAAIAAACIEAACAAAARAgAARAgAAIAAACIEAACAAAARAAAAQCAAAQAAACAAAACAAAABAAAAQCAAAQAAACIAAACAAAAAAAAAQAAAAQAAAAACAACAAAACAAAAAAAAAQAAAAQAAACAAAACAAAAAAAAAQAAAAQAAAAAAAACAAAAAAAAAAAAAAQAAAAAAAACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQEAAACkBISSkRISUkJJSUnpKS2vpKS295aX0/J6f9/N7ft7P6/t5vb/n9/f+//7/';
