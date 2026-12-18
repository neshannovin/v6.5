import 'dart:convert';

import '../models/profile.dart';
import 'status.dart';

/// Deliberately omits subscription URLs, profile JSON, app lists and exit IP.
/// Redaction is defense-in-depth, not a guarantee for arbitrary third-party logs.
String supportBundle({
  required List<Profile> profiles,
  required Iterable<LogLine> logs,
  required EngineStatus status,
  required Map<String, dynamic> capabilities,
  required String mode,
}) {
  // Compile the literal-secret matcher once per capsule, not once per log line.
  final redactor = _SupportRedactor(profiles);
  final recent = logs.toList().reversed.take(200).toList().reversed;
  return const JsonEncoder.withIndent('  ').convert({
    'app': 'Sohrabi 2.1.2',
    'coreVersion': _bounded(status.coreVersion, 128),
    'state': _bounded(status.state, 32),
    'mode': _bounded(mode, 32),
    'profileCount': profiles.length,
    'profileKinds': profiles.map((p) => _bounded(p.protocol, 64)).toSet().toList(),
    'capabilities': capabilities.map((k, v) => MapEntry(
      _bounded(k, 64), v is bool ? v : '[omitted]')),
    'scope': 'Diagnostic summary; no OS-wide leak certification',
    'logs': recent.map((l) =>
      '${l.time.toIso8601String()} [${_bounded(l.level, 12)}] ${redactor.redact(l.text)}').toList(),
  });
}

String redactSupportText(String text, Iterable<Profile> profiles) =>
    _SupportRedactor(profiles).redact(text);

String _bounded(String value, int limit) =>
    value.length > limit ? value.substring(0, limit) : value;

class _SupportRedactor {
  _SupportRedactor(Iterable<Profile> profiles) {
    final tokens = <String>{};
    for (final p in profiles) {
      // One-character explicit secrets still count. Never repeatedly replace
      // them: replacement markers can themselves contain those characters.
      tokens.addAll([p.key, p.socksPass].where((v) => v.isNotEmpty));
      tokens.addAll([p.socksUser, p.shareLink, p.name, ...p.domains]
          .where((v) => v.length >= 3));
    }
    final sorted = tokens.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    _literalSecrets = sorted.isEmpty ? null :
        RegExp(sorted.map(RegExp.escape).join('|'));
  }

  RegExp? _literalSecrets;

  String redact(String text) {
    // Both source and output have hard bounds. A pathological line cannot make
    // a support export allocate recursively or grow without a ceiling.
    var result = _bounded(text, 2048);
    final matcher = _literalSecrets;
    result = result.replaceAll(RegExp(
      r'\b(?:https?|vmess|vless|trojan|ss|socks|hy2|hysteria2|wireguard|aether|sohrabi)://[^\s"<>]+',
      caseSensitive: false), '[link redacted]');
    result = result.replaceAll(RegExp(
      r'\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b',
      caseSensitive: false), '[id redacted]');
    result = result.replaceAll(RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b'), '[IP redacted]');
    result = result.replaceAll(RegExp(r'\b(?:[0-9a-f]{1,4}:){2,}[0-9a-f:]*\b',
      caseSensitive: false), '[IPv6 redacted]');
    result = result.replaceAllMapped(RegExp(
      r'''((?:password|passwd|token|secret|encryption_key|privatekey|uuid|key)["']?\s*[:=]\s*["']?)[^\s,"'}]+''',
      caseSensitive: false), (match) => '${match.group(1)}[redacted]');
    if (matcher != null) {
      result = result.replaceAll(matcher, '[redacted]');
    }
    return _bounded(result, 8192);
  }
}
