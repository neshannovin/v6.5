/// Only completed core tunnel probes count as measurements. UI errors,
/// permissions and missing capabilities are not recorded as profile failures.
class ProfileHealth {
  ProfileHealth({this.delayMs, this.ewmaMs, this.jitterMs = 0, this.successes = 0,
    this.failures = 0, this.totalFailures = 0, this.firstFailure, this.measuredAt,
    this.country = '', this.exitIp = '', this.colo = ''});
  int? delayMs;
  double? ewmaMs;
  double jitterMs;
  int successes;
  int failures;
  int totalFailures;
  DateTime? firstFailure;
  DateTime? measuredAt;
  /// Measured exit country (ISO-3166 alpha-2), never guessed from a name.
  String country;
  String exitIp;
  String colo;

  void success(int delay, DateTime now, {String? country, String? exitIp, String? colo}) {
    final previous = ewmaMs;
    ewmaMs = previous == null ? delay.toDouble() : previous * 0.75 + delay * 0.25;
    if (previous != null) jitterMs = jitterMs * 0.75 + (delay - previous).abs() * 0.25;
    delayMs = delay;
    measuredAt = now;
    successes++;
    failures = 0;
    firstFailure = null;
    if (country != null && country.length == 2) this.country = country.toUpperCase();
    if (exitIp != null && exitIp.isNotEmpty) this.exitIp = exitIp;
    if (colo != null && colo.isNotEmpty) this.colo = colo;
  }

  void failure(DateTime now) {
    // A rapid test burst is one observation, not evidence of a dead server.
    if (measuredAt != null && now.difference(measuredAt!) < const Duration(minutes: 15)) return;
    firstFailure ??= now;
    measuredAt = now;
    failures++;
    totalFailures++;
    delayMs = null;
  }

  bool get alive => delayMs != null && failures == 0;
  /// 0..100 share of successful real probes.
  int get reliability {
    final total = successes + totalFailures;
    return total == 0 ? 0 : (successes * 100 / total).round();
  }

  bool canPrune(DateTime now) => failures >= 6 && firstFailure != null &&
      now.difference(firstFailure!) >= const Duration(days: 7);
  double get score => (ewmaMs ?? 100000.0) + jitterMs + failures * 1000;
  Map<String, dynamic> toJson() => {'delayMs': delayMs, 'ewmaMs': ewmaMs,
    'jitterMs': jitterMs, 'successes': successes, 'failures': failures,
    'totalFailures': totalFailures, 'firstFailure': firstFailure?.toIso8601String(),
    'measuredAt': measuredAt?.toIso8601String(),
    if (country.isNotEmpty) 'country': country, if (exitIp.isNotEmpty) 'exitIp': exitIp,
    if (colo.isNotEmpty) 'colo': colo};
  factory ProfileHealth.fromJson(Map<String, dynamic> j) => ProfileHealth(
    delayMs: (j['delayMs'] as num?)?.toInt(),
    ewmaMs: (j['ewmaMs'] as num?)?.toDouble(),
    jitterMs: (j['jitterMs'] as num?)?.toDouble() ?? 0,
    successes: (j['successes'] as num?)?.toInt() ?? 0,
    failures: (j['failures'] as num?)?.toInt() ?? 0,
    totalFailures: (j['totalFailures'] as num?)?.toInt() ?? (j['failures'] as num?)?.toInt() ?? 0,
    firstFailure: DateTime.tryParse('${j['firstFailure']}'),
    measuredAt: DateTime.tryParse('${j['measuredAt']}'),
    country: '${j['country'] ?? ''}', exitIp: '${j['exitIp'] ?? ''}', colo: '${j['colo'] ?? ''}');
}
