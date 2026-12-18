import 'dart:convert';

import '../data/geo.dart';
import 'profile.dart';

/// Cheap, offline facts about a profile, cached per profile id.
class ProfileInsight {
  ProfileInsight({required this.protocol, required this.transport, required this.security,
    required this.host, required this.port, required this.sni, required this.cdn,
    required this.nameCountry, required this.dedupe, required this.insecure});

  final String protocol;
  final String transport;
  final String security; // reality | tls | none
  final String host;
  final int port;
  final String sni;
  final bool cdn;
  final bool insecure;
  final String? nameCountry;
  final String dedupe;

  /// 0..100: transport encryption and authenticity, not speed.
  int get securityScore {
    if (insecure) return 30;
    switch (protocol) {
      case 'aether':
      case 'warp':
        return 88;
      case 'wireguard':
        return 82;
      case 'serverless':
        return 40;
      case 'hysteria2':
        return 72;
      case 'ss':
        return 62;
      case 'socks':
        return 15;
    }
    if (security == 'reality') return 96;
    if (security == 'tls') return protocol == 'vmess' ? 82 : 88;
    if (protocol == 'vmess') return 50; // own AEAD, but metadata visible
    return 18; // plaintext transport
  }

  /// Exposure of traffic metadata / identity on the path.
  String get leakRisk {
    final s = securityScore;
    if (protocol == 'serverless') return 'high';
    return s >= 80 ? 'low' : s >= 55 ? 'medium' : 'high';
  }

  static final _cache = <String, ProfileInsight>{};
  static void forget(String id) => _cache.remove(id);
  static void clearCache() => _cache.clear();

  static ProfileInsight of(Profile p) => _cache[p.id] ??= _parse(p);

  static ProfileInsight _parse(Profile p) {
    final link = p.shareLink.trim();
    final protocol = p.protocol;
    var transport = 'tcp', security = 'none', host = '', sni = '';
    var port = 0;
    var insecure = false;
    var dedupe = link.split('#').first;
    if (protocol == 'vmess' && !link.split('?').first.contains('@')) {
      try {
        var b = link.substring(8).split('#').first.trim();
        b = b.padRight(b.length + (4 - b.length % 4) % 4, '=');
        final m = Map<String, dynamic>.from(jsonDecode(utf8.decode(base64.decode(b.replaceAll('-', '+').replaceAll('_', '/')))) as Map);
        transport = '${m['net'] ?? 'tcp'}';
        security = '${m['tls'] ?? ''}'.isEmpty ? 'none' : '${m['tls']}';
        host = '${m['add'] ?? ''}';
        port = int.tryParse('${m['port']}') ?? 0;
        sni = '${m['sni'] ?? m['host'] ?? ''}';
        insecure = '${m['allowInsecure'] ?? m['insecure'] ?? ''}' == '1';
        m.remove('ps');
        final keys = m.keys.toList()..sort();
        dedupe = 'vmess:${keys.map((k) => '$k=${m[k]}').join('&')}';
      } catch (_) {}
    } else {
      final uri = Uri.tryParse(link.split('#').first);
      if (uri != null) {
        host = uri.host;
        port = uri.hasPort ? uri.port : 443;
        final q = uri.queryParameters;
        transport = q['type'] ?? 'tcp';
        security = q['security'] ?? ((protocol == 'trojan' || protocol == 'hysteria2') ? 'tls' : 'none');
        sni = q['sni'] ?? q['host'] ?? '';
        insecure = q['allowInsecure'] == '1' || q['insecure'] == '1';
      }
    }
    final cdnTransport = const {'ws', 'grpc', 'xhttp', 'splithttp', 'httpupgrade'}.contains(transport);
    final cdn = security == 'tls' && cdnTransport &&
        (sni.endsWith('.workers.dev') || sni.endsWith('.pages.dev') || _cloudflareIp(host));
    return ProfileInsight(protocol: protocol, transport: transport, security: security, host: host,
      port: port, sni: sni, cdn: cdn, nameCountry: countryFromName(p.name), dedupe: dedupe,
      insecure: insecure);
  }

  static bool _cloudflareIp(String h) => const ['104.16.', '104.17.', '104.18.', '104.19.', '104.2',
    '172.64.', '172.65.', '172.66.', '172.67.', '188.114.9', '162.158.', '162.159.', '190.93.2',
    '141.101.', '108.162.', '173.245.', '103.21.24', '103.22.20', '103.31.', '198.41.', '131.0.72.']
      .any(h.startsWith);
}
