/// Parsed engine status (mirror of Go `engine.Status`).
class ResolverInfo {
  ResolverInfo(this.raw);
  final Map<String, dynamic> raw;

  String get label => '${raw['label'] ?? ''}';
  String get domain => '${raw['domain'] ?? ''}';
  double get rttMs => _d(raw['rttMs']);
  double get lossPct => _d(raw['lossPct']);
  double get score => _d(raw['score']);
  double get kbps => _d(raw['kbps']);
  bool get active => raw['active'] == true;
  bool get standby => raw['standby'] == true;
  int get streams => _i(raw['streams']);
  String get tier => '${raw['tier'] ?? ''}';
}

class EngineStatus {
  EngineStatus(this.raw);
  factory EngineStatus.idle() => EngineStatus(<String, dynamic>{'state': 'idle'});

  final Map<String, dynamic> raw;

  String get state => '${raw['state'] ?? 'idle'}';
  bool get isConnected => state == 'connected';
  bool get isBusy =>
      state == 'connecting' || state == 'reconnecting' || state == 'stopping';
  bool get isActive => state != 'idle' && state != 'error';
  String get error => '${raw['error'] ?? ''}';

  /// User-facing diagnostics for common Windows/core startup failures.
  /// The raw message remains available in logs for precise debugging.
  String displayError(bool isFa) {
    final value = error.trim();
    if (value.isEmpty) return isFa ? 'خطای نامشخص در هسته' : 'Unknown core error';
    final lower = value.toLowerCase();
    if (lower.contains('engine setup failed') ||
        lower.contains('cannot write engine config') ||
        lower.contains('core config')) {
      final detail = value.replaceFirst(
        RegExp(r'^(core configuration rejected|core configuration error|engine setup failed|cannot write engine config|core config)\s*:?\s*',
            caseSensitive: false),
        '',
      );
      return isFa
          ? 'خطای پیکربندی هسته: $detail'
          : 'Core configuration error: $detail';
    }
    if (lower.contains('httpexception') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection closed') ||
        lower.contains('local api')) {
      return isFa
          ? 'ارتباط برنامه با هسته ویندوز قطع شده است. هسته را دوباره راه‌اندازی کنید. جزئیات: $value'
          : 'The app lost communication with the Windows core. Restart the core and retry. Details: $value';
    }
    if (lower.contains('timed out') || lower.contains('timeout')) {
      return isFa
          ? 'هسته در زمان مقرر پاسخ نداد. اتصال اینترنت و وضعیت سرویس را بررسی کنید.'
          : 'The core did not respond in time. Check connectivity and the sidecar process.';
    }
    return value;
  }

  /// Startup phase from the core (e.g. Aether scan / Psiphon), already localized.
  String get progress => '${raw['progress'] ?? ''}';
  String get preset => '${raw['preset'] ?? ''}';
  String get profileId => '${raw['profile'] ?? ''}';
  int get uptimeSec => _i(raw['uptimeSec']);
  int get restarts => _i(raw['restarts']);
  double get upRate => _d(raw['upRate']);
  double get downRate => _d(raw['downRate']);
  double get upBytes => _d(raw['upBytes']);
  double get downBytes => _d(raw['downBytes']);
  int get health => _i(raw['health']);
  double get avgRttMs => _d(raw['avgRttMs']);
  double get avgLossPct => _d(raw['avgLossPct']);
  String get socksAddr => '${raw['socksAddr'] ?? ''}';
  String get httpAddr => '${raw['httpAddr'] ?? ''}';
  int get logSeq => _i(raw['logSeq']);
  String get coreVersion => '${raw['coreVersion'] ?? ''}';
  Map<String, dynamic> get _exit =>
      (raw['exit'] is Map) ? Map<String, dynamic>.from(raw['exit'] as Map) : const {};
  /// Measured on the far side of the tunnel (Cloudflare trace / country.is).
  String get exitIp => '${_exit['ip'] ?? ''}';
  String get exitCountry => '${_exit['country'] ?? ''}';
  String get exitColo => '${_exit['colo'] ?? ''}';
  bool get warpExit => _exit['warp'] == 'on' || _exit['warp'] == 'plus';
  /// e.g. "clean-ip 188.114.99.0" when the optimizer swapped the CDN edge.
  String get path => '${raw['path'] ?? ''}';
  int get pool => _i(raw['pool']);
  int get switches => _i(raw['switches']);

  Map<String, dynamic> get _suggest =>
      (raw['suggest'] is Map) ? Map<String, dynamic>.from(raw['suggest'] as Map) : const {};
  /// A measured better path. The core NEVER switches by itself; the GUI asks.
  String get suggestId => '${_suggest['id'] ?? ''}';
  String get suggestName => '${_suggest['name'] ?? ''}';
  int get suggestDelayMs => _i(_suggest['delayMs']);
  int get suggestCurrentMs => _i(_suggest['currentMs']);
  String get suggestReason => '${_suggest['reason'] ?? ''}';

  Map<String, dynamic> get _engine =>
      (raw['engine'] is Map) ? Map<String, dynamic>.from(raw['engine'] as Map) : const {};
  Map<String, dynamic> get _dns =>
      (raw['dns'] is Map) ? Map<String, dynamic>.from(raw['dns'] as Map) : const {};

  int get uploadMtu => _i(_engine['uploadMtu']);
  int get downloadMtu => _i(_engine['downloadMtu']);
  int get activeResolvers => _i(_engine['activeResolvers']);
  int get totalResolvers => _i(_engine['totalResolvers']);

  int get dnsHits => _i(_dns['cacheHits']);
  int get dnsStale => _i(_dns['cacheStaleHits']);
  int get dnsMisses => _i(_dns['cacheMisses']);
  int get fakeMappings => _i(_dns['fakeMappings']);
  double get dnsHitRatio {
    final total = dnsHits + dnsStale + dnsMisses;
    return total == 0 ? 0 : (dnsHits + dnsStale) / total;
  }

  List<ResolverInfo> get resolvers => ((raw['resolvers'] as List?) ?? const [])
      .whereType<Map>()
      .map((m) => ResolverInfo(Map<String, dynamic>.from(m)))
      .toList();
}

class LogLine {
  LogLine(this.seq, this.time, this.level, this.text);
  final int seq;
  final DateTime time;
  final String level;
  final String text;

  factory LogLine.fromJson(Map<String, dynamic> j) => LogLine(
        _i(j['seq']),
        DateTime.fromMillisecondsSinceEpoch(_i(j['t'])),
        '${j['lvl'] ?? 'INFO'}',
        '${j['msg'] ?? ''}',
      );
}

class ScanResult {
  ScanResult(this.raw);
  final Map<String, dynamic> raw;
  String get resolver => '${raw['resolver'] ?? ''}';
  bool get ok => raw['ok'] == true;
  bool get standby => raw['standby'] == true;
  int get upMtu => _i(raw['upMtu']);
  int get downMtu => _i(raw['downMtu']);
  double get latencyMs => _d(raw['latencyMs']);
}

class ScanStatus {
  ScanStatus(this.raw);
  final Map<String, dynamic> raw;
  bool get running => raw['running'] == true;
  int get total => _i(raw['total']);
  String get error => '${raw['error'] ?? ''}';
  List<ScanResult> get results => ((raw['results'] as List?) ?? const [])
      .whereType<Map>()
      .map((m) => ScanResult(Map<String, dynamic>.from(m)))
      .toList();
}

double _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

String formatBytes(double b) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 || i == 0 ? 0 : 1)} ${units[i]}';
}

String formatRate(double bps) => '${formatBytes(bps)}/s';

String formatDuration(int sec) {
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}
