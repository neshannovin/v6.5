import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/bridge.dart';
import 'core/status.dart';
import 'data/geo.dart';
import 'data/presets.dart';
import 'data/source_catalog.dart';
import 'i18n/strings.dart';
import 'models/insight.dart';
import 'models/profile.dart';
import 'models/profile_health.dart';
import 'models/subscription.dart';
import 'theme/themes.dart';

/// Per-country aggregate for the globe and the country sheet.
class CountryStat {
  CountryStat(this.iso);
  final String iso;
  int total = 0, catalogued = 0, measured = 0, alive = 0, cdn = 0, leakSafe = 0;
  int _securitySum = 0, _reliabilitySum = 0;
  double _delaySum = 0;
  int bestDelay = 0;
  final Map<String, int> protocols = {};
  final List<Profile> members = [];
  int get avgDelay => alive == 0 ? 0 : (_delaySum / alive).round();
  int get security => total == 0 ? 0 : (_securitySum / total).round();
  int get reliability => measured == 0 ? 0 : (_reliabilitySum / measured).round();
  int get leakSafePct => total == 0 ? 0 : (leakSafe * 100 / total).round();
  /// 0..100 blend shown as the country's "confidence" ring.
  int get confidence {
    if (measured == 0) return 0;
    final speed = avgDelay == 0 ? 0.0 : (1 - (avgDelay - 150) / 2500).clamp(0.0, 1.0);
    return (100 * (0.45 * reliability / 100 + 0.30 * speed + 0.25 * security / 100)).round();
  }
}

class Suggestion {
  const Suggestion(this.id, this.titleFa, this.titleEn, this.bodyFa, this.bodyEn, this.action);
  final String id, titleFa, titleEn, bodyFa, bodyEn;
  final Future<void> Function() action;
}

class AppState extends ChangeNotifier {
  AppState(this.bridge);
  final CoreBridge bridge;
  late SharedPreferences _prefs;
  List<Profile> profiles = [];
  String? selectedId;
  String themeId = 'earth';
  String lang = 'fa';
  String mode = Platform.isAndroid ? 'vpn' : 'proxy';
  bool systemProxy = true;
  String splitMode = 'off';
  Set<String> splitApps = {};
  bool haptics = true;
  bool motion = true;
  bool batterySaver = false;
  bool autoRefresh = true;
  /// Connect button picks the fastest healthy path by default.
  bool autoBest = true;
  /// Race Cloudflare clean-IP edges for CDN-fronted configs.
  bool cleanIp = true;
  /// Quietly measure untested profiles while the app is open and DISCONNECTED.
  /// Off by default: a stopped client must cost nothing.
  bool scout = false;
  String operator = 'auto';
  Set<String> favorites = {};
  final Map<String, ProfileHealth> health = {};
  final Map<String, String> profileSources = {};
  final List<Subscription> subscriptions = [];
  final Set<String> pinging = {};
  final Set<String> refreshing = {};
  Map<String, dynamic> coreCapabilities = {};
  bool capabilitiesLoaded = false;
  Map<String, dynamic>? privacyResult;
  bool checkingPrivacy = false;
  String visiblePage = 'home';
  String? focusCountry;
  /// Suggestions the user already declined in this session.
  final Set<String> _dismissedSuggest = {};
  /// True when, after Disconnect, every local port is verifiably closed.
  bool idleSealed = false;
  DateTime? idleSealedAt;
  List<int> _lastPorts = const [10808, 10809];
  bool discovering = false;
  /// Local SOCKS port (HTTP bridge uses port+1). User-editable in Settings.
  int socksPort = 10078;
  /// Cheap TCP reachability radar: id → ms (-1 = unreachable). Memory only.
  final Map<String, int> tcpMs = {};
  bool _warming = false;
  int _epoch = 0;
  int _warmBudget = 18;

  EngineStatus status = EngineStatus.idle();
  static const historyLength = 90;
  final List<double> downHistory = List.filled(historyLength, 0, growable: true);
  final List<double> upHistory = List.filled(historyLength, 0, growable: true);
  final List<LogLine> logs = [];
  int _logSeq = 0;
  ScanStatus scan = ScanStatus({});
  String? lastMessage;
  String? _stickyStartError;
  bool busy = false;
  bool importing = false;
  bool bootstrappingSubscriptions = false;
  int bootstrapCompleted = 0;
  int bootstrapTotal = 0;
  String bootstrapSource = '';
  bool _bootstrapStarted = false;
  String? lastHealthyId;
  DateTime _lastActiveSample = DateTime.fromMillisecondsSinceEpoch(0);
  bool _foreground = true;
  bool _polling = false;
  bool _disposed = false;
  int _tick = 0;
  Timer? _timer;
  Duration _pollEvery = const Duration(seconds: 1);
  StreamSubscription<String>? _linkSub;
  Profile? _deleted;
  int _deletedIndex = 0;
  String? _deletedSource;
  bool _deletedFavorite = false;
  DateTime _lastScout = DateTime.fromMillisecondsSinceEpoch(0);
  int _scoutBudget = 400;
  int _version = 0;
  int _statsVersion = -1;
  Map<String, CountryStat> _stats = {};
  final Set<String> _dedupe = {};
  Timer? _saveTimer;
  bool _dirtyProfiles = false, _dirtyMeta = false, _flushing = false;
  bool _wasConnected = false;

  S get s => S(lang);
  SohrabiTheme get theme => themeById(themeId);
  bool get animate => motion && _foreground;
  bool get foreground => _foreground;
  String tr(String fa, String en) => s.isFa ? fa : en;
  bool available(Profile p) {
    if (p.isDns) return true;
    if (p.isAether) return coreCapabilities['aether'] == true;
    final protocol = p.protocol == 'hy2' ? 'hysteria2' : p.protocol;
    return coreCapabilities[protocol] == true ||
        (coreCapabilities[protocol] == null && coreCapabilities['xray'] == true &&
            protocol != 'serverless' && protocol != 'warp');
  }
  List<Profile> get availableProfiles => profiles.where(available).toList();
  Profile? get selected {
    final list = availableProfiles;
    if (status.isActive && status.profileId.isNotEmpty) {
      for (final p in list) {
        if (p.id == status.profileId) return p;
      }
    }
    for (final p in list) {
      if (p.id == selectedId) return p;
    }
    // Aether needs minutes to start: never the implicit default.
    return list.where((p) => !p.isAether).firstOrNull ?? (list.isEmpty ? null : list.first);
  }
  Profile? byId(String id) {
    for (final p in profiles) {
      if (p.id == id) return p;
    }
    return null;
  }
  ProfileInsight insight(Profile p) => ProfileInsight.of(p);

  /// Measured exit country first, then the name hint.
  String countryCodeOf(Profile p) {
    final measured = health[p.id]?.country ?? '';
    if (measured.length == 2) return measured;
    return insight(p).nameCountry ?? 'XX';
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void _changed() { _version++; }

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    var catalogMigrationPending = false;
    try {
      profiles = ((jsonDecode(_prefs.getString('profiles') ?? '[]')) as List)
          .whereType<Map>().map((j) => Profile.fromJson(Map<String, dynamic>.from(j))).toList();
      final meta = jsonDecode(_prefs.getString('observatory') ?? '{}') as Map;
      for (final e in (meta['health'] as Map? ?? {}).entries) {
        if (e.value is Map) health['${e.key}'] = ProfileHealth.fromJson(Map<String, dynamic>.from(e.value as Map));
      }
      for (final e in (meta['sources'] as Map? ?? {}).entries) {
        profileSources['${e.key}'] = '${e.value}';
      }
      subscriptions.addAll((meta['subscriptions'] as List? ?? []).whereType<Map>()
          .map((j) => Subscription.fromJson(Map<String, dynamic>.from(j))));
    } catch (_) {
      lastMessage = tr('بخشی از داده‌های ذخیره‌شده خوانده نشد؛ قبل از تغییر، نسخه پشتیبان بگیرید.',
          'Some saved data could not be read. Back it up before making changes.');
    }
    if (_prefs.getBool('aetherSeeded') != true) {
      final existing = profiles.where((p) => p.shareLink == Profile.defaultAetherLink).toList();
      if (existing.isEmpty) {
        profiles.insert(0, Profile.aether());
      } else {
        profiles.remove(existing.first);
        profiles.insert(0, existing.first);
      }
      await _prefs.setBool('aetherSeeded', true);
      _dirtyProfiles = true;
    }
    // Catalog seed v3 reconciles defaults for existing Android installs too.
    // Earlier builds could persist the seed marker before the subscription list
    // was fully written; checking only the marker left those installs empty.
    if ((_prefs.getInt('catalogSeeded') ?? 0) < 3) {
      seedDefaultSubscriptions(subscriptions);
      catalogMigrationPending = true;
      _dirtyMeta = true;
    }
    selectedId = _prefs.getString('selected');
    lastHealthyId = _prefs.getString('lastHealthy');
    themeId = _prefs.getString('theme') ?? themeId;
    lang = _prefs.getString('lang') ?? lang;
    mode = _prefs.getString('mode') ?? mode;
    systemProxy = _prefs.getBool('systemProxy') ?? systemProxy;
    splitMode = _prefs.getString('splitMode') ?? splitMode;
    splitApps = (_prefs.getStringList('splitApps') ?? <String>[]).toSet();
    favorites = (_prefs.getStringList('favorites') ?? <String>[]).toSet();
    haptics = _prefs.getBool('haptics') ?? haptics;
    motion = _prefs.getBool('motion') ?? motion;
    batterySaver = _prefs.getBool('batterySaver') ?? batterySaver;
    autoRefresh = _prefs.getBool('autoRefresh') ?? autoRefresh;
    autoBest = _prefs.getBool('autoBest') ?? autoBest;
    cleanIp = _prefs.getBool('cleanIp') ?? cleanIp;
    scout = _prefs.getBool('scoutV2') ?? scout;
    socksPort = (_prefs.getInt('socksPortV2') ?? socksPort).clamp(1024, 65534);
    operator = _prefs.getString('operator') ?? operator;
    if (!bridge.supportsVpn) mode = 'proxy';
    for (final p in profiles) {
      _dedupe.add(insight(p).dedupe);
    }
    try {
      await bridge.init();
      await refreshCapabilities();
      final link = await bridge.takeIncomingLink();
      if (link != null && link.isNotEmpty) await importText(link);
    } catch (e) {
      lastMessage = '$e';
    }
    _linkSub = bridge.incomingLinks.listen((text) => unawaited(importText(text)));
    await _save();
    // Commit the migration marker only after the reconciled source list has
    // reached SharedPreferences; a process death cannot strand a half-seed.
    if (catalogMigrationPending) await _prefs.setInt('catalogSeeded', 3);
    _restartTimer();
    // Start catalog hydration after local state and capabilities are ready.
    // The UI is already mounted by the time the first network result arrives.
    unawaited(_bootstrapInitialSubscriptions());
    notifyListeners();
  }

  /// First-run catalog hydration. It deliberately runs even when periodic
  /// auto-refresh is disabled: a fresh install otherwise has no usable nodes
  /// and cannot establish the tunnel needed to fetch blocked subscriptions.
  Future<void> _bootstrapInitialSubscriptions() async {
    await _refreshDefaultCatalog(force: false);
  }

  /// Manual recovery action used by the empty-state card.
  Future<void> refreshDefaultCatalog() async {
    await _refreshDefaultCatalog(force: true);
  }

  Future<void> _refreshDefaultCatalog({required bool force}) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (bootstrappingSubscriptions || (_bootstrapStarted && !force) || _disposed) return;
    _bootstrapStarted = true;
    final builtIns = catalogSources.where((c) => c.defaultOn).toList()
      ..sort((a, b) {
        int priority(CatalogSource c) {
          if (c.url == userPanelUrl) return 0;
          if (c.url.endsWith('/top100.txt')) return 1;
          if (c.url.endsWith('/verified/configs.txt')) return 2;
          if (c.url.endsWith('/fast/configs.txt')) return 3;
          if (c.name.toLowerCase().contains('super subscription')) return 4;
          if (c.name.toLowerCase() == 'vless') return 5;
          return 6;
        }
        return priority(a).compareTo(priority(b));
      });
    final targets = <Subscription>[];
    for (final item in builtIns) {
      final source = subscriptions.where((v) => v.url == item.url).firstOrNull;
      if (source == null) continue;
      final now = DateTime.now();
      final stale = source.refreshedAt == null ||
          now.difference(source.refreshedAt!) >= const Duration(hours: 6) ||
          (source.lastError.isNotEmpty &&
              now.difference(source.refreshedAt!) >= const Duration(minutes: 2));
      if (force || source.refreshedAt == null || (profiles.isEmpty && source.count == 0) || stale) targets.add(source);
    }
    if (targets.isEmpty) {
      if (autoRefresh) unawaited(refreshDueSubscriptions());
      return;
    }
    bootstrappingSubscriptions = true;
    bootstrapCompleted = 0;
    bootstrapTotal = targets.length;
    bootstrapSource = '';
    notifyListeners();
    // Three concurrent feeds balance first-result latency against socket/RAM
    // pressure. Each bootstrap fetch has a short total budget and falls back
    // through its configured direct/tunnel/mirror routes.
    // First run: take only the first 120 profiles of each source so the first
    // results (and the first connection) are not stuck behind a huge parse; the
    // remainder is filled in quietly afterwards.
    final capped = <Subscription>[];
    for (var i = 0; i < targets.length && !_disposed; i += 3) {
      final batch = targets.skip(i).take(3).toList();
      await Future.wait(batch.map((source) async {
        bootstrapSource = source.label;
        notifyListeners();
        final first = source.refreshedAt == null;
        const cap = 120;
        final ok = await refreshSubscription(source,
            timeout: const Duration(seconds: 28), cap: first ? cap : null);
        if (ok && first && source.count >= cap) capped.add(source);
        bootstrapCompleted++;
        notifyListeners();
        unawaited(_fastWarmup()); // radar + first real probes while others download
      }));
    }
    bootstrappingSubscriptions = false;
    bootstrapSource = '';
    if (profiles.isEmpty) {
      lastMessage = tr(
        'منابع بررسی شدند اما هنوز کانفیگ قابل استفاده دریافت نشده؛ اتصال اینترنت را بررسی و دوباره تلاش کنید.',
        'Sources were checked but no usable configs were received. Check the network and retry.');
    }
    _schedule(meta: true);
    notifyListeners();
    if (autoRefresh) unawaited(refreshDueSubscriptions());
    // One-time, bounded warm-up so the atlas is not empty on first launch.
    unawaited(_fastWarmup());
    if (capped.isNotEmpty) unawaited(_fullFill(capped));
  }

  Future<void> _fullFill(List<Subscription> sources) async {
    await Future<void>.delayed(const Duration(seconds: 10));
    for (final s in sources) {
      if (_disposed || refreshing.contains(s.id)) continue;
      s..etag = ''..modified = '';
      await refreshSubscription(s);
    }
    unawaited(_fastWarmup());
  }

  static bool _tcpCapable(Profile p) => !p.isDns && !p.isAether &&
      !const {'hysteria2', 'hy2', 'wireguard', 'warp', 'serverless'}.contains(p.protocol);

  Future<void> _tcpProbe(Profile p) async {
    final ins = insight(p);
    if (ins.host.isEmpty || ins.port <= 0) return;
    final sw = Stopwatch()..start();
    try {
      final s = await Socket.connect(ins.host, ins.port, timeout: const Duration(milliseconds: 1800));
      s.destroy();
      tcpMs[p.id] = math.max(1, sw.elapsedMilliseconds);
    } catch (_) {
      tcpMs[p.id] = -1;
    }
  }

  /// Bounded (2.2 s) radar used right before the very first connection.
  Future<void> _quickRadar() async {
    final targets = availableProfiles
        .where((p) => _tcpCapable(p) && !tcpMs.containsKey(p.id)).take(120).toList();
    if (targets.isEmpty) return;
    try {
      await Future.wait(targets.map(_tcpProbe)).timeout(const Duration(milliseconds: 2200));
    } catch (_) {}
    _changed();
  }

  /// Raw TCP connect to many servers at once (no proxy process, almost free).
  /// Orders the candidate list so the very first connection tries live hosts.
  Future<void> _radar(List<Profile> list) async {
    final targets = list.where((p) => _tcpCapable(p) && !tcpMs.containsKey(p.id)).take(200).toList();
    for (var i = 0; i < targets.length && !_disposed; i += 40) {
      await Future.wait(targets.skip(i).take(40).map(_tcpProbe));
    }
    if (targets.isNotEmpty) _changed();
  }

  /// Runs while sources are still downloading: radar → a few real probes of the
  /// best candidates, so countries and a proven fast path exist by the time the
  /// user taps Connect. Never connects by itself.
  Future<void> _fastWarmup() async {
    if (_warming || _disposed) return;
    _warming = true;
    try {
      await _radar(availableProfiles);
      if (status.isActive || busy || !_foreground) return;
      final alive = availableProfiles.where((p) => health[p.id]?.alive == true).length;
      if (alive >= 6 || _warmBudget <= 0) return;
      final picks = ranked().where((p) => health[p.id] == null && (tcpMs[p.id] ?? 0) >= 0)
          .take(math.min(6, _warmBudget)).toList();
      _warmBudget -= picks.length;
      final width = Platform.isAndroid ? 2 : 3;
      for (var i = 0; i < picks.length && !_disposed && !status.isActive && !busy; i += width) {
        await Future.wait(picks.skip(i).take(width).map((p) => ping(p)));
      }
    } finally {
      _warming = false;
    }
  }

  Future<void> refreshCapabilities() async {
    try {
      coreCapabilities = await bridge.capabilities();
      capabilitiesLoaded = true;
    } catch (_) {
      // Fail closed for optional engines; a missing Aether never connects.
      coreCapabilities = {};
      capabilitiesLoaded = false;
    }
    _changed();
    notifyListeners();
  }

  // ------------------------------------------------------------ persistence

  /// Profiles and health are large; they are written debounced and only
  /// when changed, so a probe never re-serialises thousands of profiles.
  void _schedule({bool profiles = false, bool meta = false, Duration delay = const Duration(seconds: 2)}) {
    _dirtyProfiles |= profiles;
    _dirtyMeta |= meta;
    if (_saveTimer?.isActive == true) return;
    _saveTimer = Timer(delay, () => unawaited(_flush()));
  }

  Future<void> _flush() async {
    if (_flushing) { _schedule(); return; }
    _flushing = true;
    try {
      if (_dirtyProfiles) {
        _dirtyProfiles = false;
        await _prefs.setString('profiles', jsonEncode(profiles.map((p) => p.toJson()).toList()));
      }
      if (_dirtyMeta) {
        _dirtyMeta = false;
        await _prefs.setString('observatory', jsonEncode({
          'health': health.map((k, v) => MapEntry(k, v.toJson())),
          'sources': profileSources,
          'subscriptions': subscriptions.map((v) => v.toJson()).toList(),
        }));
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> _save() async {
    _saveTimer?.cancel();
    if (selectedId != null) {
      await _prefs.setString('selected', selectedId!);
    } else {
      await _prefs.remove('selected');
    }
    for (final entry in {'theme': themeId, 'lang': lang, 'mode': mode, 'splitMode': splitMode,
      'operator': operator}.entries) {
      await _prefs.setString(entry.key, entry.value);
    }
    for (final entry in {'systemProxy': systemProxy, 'haptics': haptics, 'motion': motion,
      'batterySaver': batterySaver, 'autoRefresh': autoRefresh, 'autoBest': autoBest,
      'cleanIp': cleanIp, 'scoutV2': scout}.entries) {
      await _prefs.setBool(entry.key, entry.value);
    }
    await _prefs.setInt('socksPortV2', socksPort);
    await _prefs.setStringList('splitApps', splitApps.toList());
    await _prefs.setStringList('favorites', favorites.toList());
    await _flush();
  }

  // ------------------------------------------------------------ polling

  void setForeground(bool value) {
    _foreground = value;
    _restartTimer();
    if (value) {
      unawaited(_poll());
      unawaited(refreshDueSubscriptions());
    } else {
      unawaited(_flush());
    }
    notifyListeners();
  }

  void setVisiblePage(String page) {
    if (visiblePage == page) return;
    visiblePage = page;
    _restartTimer();
    if (page == 'logs') unawaited(_pullLogs());
  }

  /// 1 s only while the live dashboard/logs are visible; slower elsewhere.
  /// Android stops entirely in the background (the VPN service runs alone).
  void _restartTimer() {
    // Android in the background: the foreground service owns the tunnel and its
    // notification, so the app stops polling altogether (zero wakeups).
    if (!_foreground && Platform.isAndroid) {
      _timer?.cancel();
      _timer = null;
      _pollEvery = Duration.zero;
      return;
    }
    final Duration every;
    if (!_foreground) {
      every = const Duration(seconds: 8);
    } else if (visiblePage == 'home' || visiblePage == 'logs' || busy || status.isBusy) {
      every = batterySaver ? const Duration(seconds: 2) : const Duration(seconds: 1);
    } else if (!status.isActive) {
      every = const Duration(seconds: 5); // nothing is running: barely poll
    } else {
      every = const Duration(seconds: 3);
    }
    if (_timer != null && every == _pollEvery) return;
    _pollEvery = every;
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => _poll());
  }

  Future<void> _poll() async {
    if (_polling || _disposed || (!_foreground && Platform.isAndroid)) return;
    _polling = true;
    try {
      _tick++;
      final previous = status;
      final epoch = _epoch;
      final fresh = await bridge.status();
      // A poll that started before Connect/Disconnect must not overwrite the result.
      if (epoch != _epoch) return;
      status = fresh;
      if (status.state == 'error' && status.error.isNotEmpty) _stickyStartError = status.error;
      if (status.state == 'idle' && _stickyStartError != null) {
        status = EngineStatus({'state': 'error', 'error': _stickyStartError});
      } else if (status.state != 'idle' && status.state != 'error') {
        _stickyStartError = null;
      }
      if (status.isConnected || previous.isConnected) {
        downHistory..removeAt(0)..add(status.downRate);
        upHistory..removeAt(0)..add(status.upRate);
      }
      if (status.isConnected) _learnFromStatus();
      if (status.logSeq != _logSeq && (visiblePage == 'logs' || status.state == 'error')) {
        await _pullLogs(reset: status.logSeq < _logSeq);
      }
      if (scan.running || (visiblePage == 'scanner' && _tick % 5 == 0)) scan = await bridge.scanStatus();
      if (_foreground && _tick % 120 == 0) unawaited(refreshDueSubscriptions());
      _maybeScout();
      if (previous.state != status.state) _restartTimer();
      if (_foreground) notifyListeners();
    } catch (_) {
      // Core owns network-change detection, reconnect, and health failover.
    } finally {
      _polling = false;
    }
  }

  void _learnFromStatus() {
    final id = status.profileId;
    final country = status.exitCountry;
    final now = DateTime.now();
    if (id.isNotEmpty && country.length == 2) {
      final h = health.putIfAbsent(id, () => ProfileHealth());
      if (h.country != country || h.exitIp != status.exitIp) {
        h.country = country;
        h.exitIp = status.exitIp;
        h.colo = status.exitColo;
        _changed();
        _schedule(meta: true, delay: const Duration(seconds: 10));
      }
    }
    if (id.isNotEmpty && status.avgRttMs > 0 &&
        now.difference(_lastActiveSample) >= const Duration(seconds: 20)) {
      final h = health.putIfAbsent(id, () => ProfileHealth());
      h.success(status.avgRttMs.round(), now,
          country: country.length == 2 ? country : null,
          exitIp: status.exitIp.isEmpty ? null : status.exitIp,
          colo: status.exitColo.isEmpty ? null : status.exitColo);
      lastHealthyId = id;
      _lastActiveSample = now;
      _changed();
      _schedule(meta: true, delay: const Duration(seconds: 8));
      unawaited(_prefs.setString('lastHealthy', id).then<void>((_) {}));
    }
    if (!_wasConnected) {
      _wasConnected = true;
      // A fresh tunnel is the best moment to fetch blocked subscriptions.
      unawaited(refreshDueSubscriptions(retryFailed: true));
    }
  }

  Future<void> _pullLogs({bool reset = false}) async {
    if (reset) { logs.clear(); _logSeq = 0; }
    final lines = await bridge.logs(_logSeq, max: 800);
    if (lines.isEmpty) return;
    logs.addAll(lines);
    _logSeq = lines.last.seq;
    if (logs.length > 2000) logs.removeRange(0, logs.length - 2000);
  }
  Future<void> clearLogs() async {
    try { await bridge.clearLogs(); logs.clear(); _logSeq = 0; }
    catch (e) { lastMessage = '$e'; }
    notifyListeners();
  }
  void haptic() { if (haptics) unawaited(HapticFeedback.mediumImpact()); }

  // ------------------------------------------------------------ connect

  Future<void> toggleConnect() async {
    if (busy) return;
    if (status.isActive) { await disconnect(); } else { await connect(); }
  }

  double _rank(Profile v) {
    final h = health[v.id];
    if (h == null || h.successes == 0) {
      final tcp = tcpMs[v.id];
      final base = tcp == null ? (v.id == lastHealthyId ? 4300.0 : 5000.0)
          : tcp < 0 ? 9000.0 : 700.0 + 2.2 * tcp; // a TCP RTT predicts tunnel RTT well
      return base + (h?.failures ?? 0) * 4000;
    }
    // A small tie-breaker for the last proven-good route; measured latency and
    // jitter still dominate, so a genuinely faster node wins.
    return h.score + (100 - insight(v).securityScore) * 2 -
        (v.id == lastHealthyId && h.alive ? 35.0 : 0.0);
  }

  /// Best-first candidate list; unknown profiles follow measured ones.
  List<Profile> ranked({String? country, String? excludeId}) {
    final list = availableProfiles.where((v) => !v.isDns && !v.isAether && v.id != excludeId &&
        (country == null || countryCodeOf(v) == country)).toList();
    final scores = {for (final v in list) v.id: _rank(v)};
    list.sort((a, b) => scores[a.id]!.compareTo(scores[b.id]!));
    return list;
  }

  Profile? bestProfile({String? country}) {
    final list = ranked(country: country);
    if (list.isNotEmpty) return list.first;
    return country == null ? selected : null;
  }

  Future<void> connect({bool? fastest, String? country, Profile? only}) async {
    if (busy) return;
    // Double-tapping another profile is an explicit switch request. Stop the
    // current path cleanly before starting the requested profile.
    if (status.isActive) {
      if (only == null || status.profileId == only.id) return;
      await disconnect();
      if (busy || status.isActive) return;
    }
    _epoch++;
    // Fresh install: configs are still downloading. Wait (max 9 s) for the first
    // usable batch instead of failing, then go straight to the race.
    if (only == null && availableProfiles.where((p) => !p.isAether).isEmpty) {
      busy = true;
      notifyListeners();
      final until = DateTime.now().add(const Duration(seconds: 9));
      while (!_disposed && DateTime.now().isBefore(until) &&
          availableProfiles.where((p) => !p.isAether).length < 6 &&
          (bootstrappingSubscriptions || !_bootstrapStarted)) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      busy = false;
    }
    final smart = only == null && (fastest ?? autoBest);
    final cold = !health.values.any((h) => h.alive);
    if (smart && cold) await _quickRadar();
    Profile? p = only?.copy();
    if (p == null && smart) p = bestProfile(country: country)?.copy();
    p ??= selected?.copy();
    if (p != null && p.isAether && only == null && bootstrappingSubscriptions) {
      lastMessage = tr('کانفیگها هنوز در حال دریافتاند؛ چند ثانیه صبر کنید',
          'Configs are still loading; wait a few seconds');
      notifyListeners();
      return;
    }
    if (p == null) { lastMessage = s.t('noProfile'); notifyListeners(); return; }
    if (only != null && profiles.any((profile) => profile.id == only.id) &&
        selectedId != only.id) {
      selectedId = only.id;
      unawaited(_save());
    }
    // An explicitly requested profile carries its own route/guard policy;
    // smart auto-connect keeps the user's currently selected policy.
    final policy = only ?? selected ?? p;
    p..routing = policy.routing..customRules = List.of(policy.customRules)
      ..fragment = policy.fragment..network = policy.network
      ..blockIPv6 = policy.blockIPv6..blockSTUN = policy.blockSTUN..killSwitch = policy.killSwitch;
    p.advanced
      ..remove('raceProfiles')
      ..remove('suggestProfiles')
      ..['cleanIp'] = cleanIp
      ..['batterySaver'] = batterySaver;
    p..socksPort = socksPort..httpPort = socksPort < 65534 ? socksPort + 1 : socksPort - 1;
    _lastPorts = [p.socksPort, p.httpPort];
    if (smart && !p.isDns) {
      final primaryId = p.id;
      var raceList = ranked(country: country, excludeId: primaryId);
      if (cold) {
        // Mix every protocol family: reachable TCP hosts first, plus a few
        // UDP-style engines (WARP, Hysteria2, WireGuard, Serverless) that a TCP
        // radar cannot see but that often work when TCP is filtered.
        final tcp = raceList.where((v) => _tcpCapable(v) && (tcpMs[v.id] ?? 0) >= 0).toList();
        final udp = raceList.where((v) => !_tcpCapable(v)).take(4).toList();
        raceList = [...tcp.take(9), ...udp, ...tcp.skip(9)];
      }
      p.advanced['raceProfiles'] = raceList
          .take(batterySaver ? 10 : 24).map((v) {
        final copy = v.copy()..advanced.remove('raceProfiles');
        return copy.toJson();
      }).toList();
    }
    if (!smart && !p.isDns && !p.isAether) {
      // The chosen config is LOCKED. Alternatives are only measured in the
      // background when it turns slow, and offered to the user to confirm.
      p.advanced['suggestProfiles'] = ranked(excludeId: p.id)
          .where((v) => health[v.id]?.alive == true)
          .take(batterySaver ? 4 : 8)
          .map((v) {
        final copy = v.copy()..advanced.remove('raceProfiles')..advanced.remove('suggestProfiles');
        return copy.toJson();
      }).toList();
    }
    _stickyStartError = null;
    idleSealed = false;
    haptic();
    busy = true;
    _restartTimer();
    notifyListeners();
    try {
      if (mode == 'vpn' && bridge.supportsVpn && !await bridge.prepareVpn()) {
        lastMessage = s.t('vpnDenied');
        return;
      }
      final error = await bridge.start(p, mode: mode,
        systemProxy: systemProxy && bridge.supportsSystemProxy,
        splitMode: splitMode, apps: splitApps.toList());
      if (error != null) {
        lastMessage = error;
        _stickyStartError = error;
        status = EngineStatus({'state': 'error', 'error': error});
      } else {
        _stickyStartError = null;
        status = EngineStatus({'state': 'connecting', 'profile': p.id});
      }
    } catch (e) {
      lastMessage = '$e';
      _stickyStartError = '$e';
      status = EngineStatus({'state': 'error', 'error': '$e'});
    } finally {
      busy = false;
      _restartTimer();
      notifyListeners();
    }
  }
  Future<void> disconnect() async {
    if (busy) return;
    haptic(); busy = true; _epoch++; notifyListeners();
    try {
      await bridge.stop();
      status = EngineStatus.idle();
      _wasConnected = false;
      _stickyStartError = null;
      _dismissedSuggest.clear();
      for (var i = 0; i < downHistory.length; i++) { downHistory[i] = 0; upHistory[i] = 0; }
      unawaited(_verifyIdle());
    }
    catch (e) { lastMessage = '$e'; }
    finally { busy = false; _restartTimer(); notifyListeners(); }
  }

  /// "Zero-footprint seal": after Disconnect, prove that nothing is listening.
  Future<void> _verifyIdle() async {
    idleSealed = false;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (_disposed || status.isActive || busy) return;
    var closed = true;
    for (final port in _lastPorts) {
      if (port <= 0) continue;
      try {
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, port,
            timeout: const Duration(milliseconds: 500));
        socket.destroy();
        closed = false;
      } catch (_) {}
    }
    idleSealed = closed;
    idleSealedAt = DateTime.now();
    notifyListeners();
  }

  // ---- path suggestions: measured, shown, NEVER applied without a tap.
  bool get hasPathSuggestion => status.isConnected && status.suggestId.isNotEmpty &&
      !_dismissedSuggest.contains(status.suggestId) && byId(status.suggestId) != null;

  Future<void> acceptSuggestion() async {
    final target = byId(status.suggestId);
    if (target == null || busy) return;
    await disconnect();
    await connect(only: target);
  }

  void dismissSuggestion() {
    if (status.suggestId.isNotEmpty) _dismissedSuggest.add(status.suggestId);
    notifyListeners();
  }

  /// One bounded, user-triggered sweep that spreads probes over countries so
  /// the globe fills in. Runs only while disconnected.
  Future<void> discoverSample({int limit = 36}) async {
    if (discovering || status.isActive || busy) return;
    discovering = true;
    notifyListeners();
    try {
      final picks = <Profile>[];
      final seen = <String>{};
      bool fresh(Profile p) {
        final h = health[p.id];
        return h == null || (h.successes == 0 && h.failures == 0);
      }
      for (final p in availableProfiles) {
        if (p.isDns || p.isAether || !fresh(p)) continue;
        if (seen.add(countryCodeOf(p))) picks.add(p);
        if (picks.length >= limit) break;
      }
      for (final p in availableProfiles) {
        if (picks.length >= limit) break;
        if (p.isDns || p.isAether || !fresh(p) || picks.contains(p)) continue;
        picks.add(p);
      }
      final width = Platform.isAndroid ? 2 : 3;
      for (var i = 0; i < picks.length && !_disposed && !status.isActive && _foreground; i += width) {
        await Future.wait(picks.skip(i).take(width).map((p) => ping(p)));
      }
    } finally {
      discovering = false;
      notifyListeners();
    }
  }
  void select(String id) {
    if (status.isActive || busy || !availableProfiles.any((p) => p.id == id)) return;
    selectedId = id; unawaited(_save()); notifyListeners();
  }
  void upsertProfile(Profile p) {
    final i = profiles.indexWhere((e) => e.id == p.id);
    if (i >= 0) { profiles[i] = p; } else { profiles.add(p); }
    ProfileInsight.forget(p.id);
    _dedupe.add(insight(p).dedupe);
    selectedId ??= p.id;
    _changed();
    _schedule(profiles: true); unawaited(_save()); notifyListeners();
  }
  void deleteProfile(String id) {
    if (status.isActive || busy) return;
    final i = profiles.indexWhere((p) => p.id == id);
    if (i < 0) return;
    _deletedIndex = i; _deleted = profiles.removeAt(i);
    _dedupe.remove(insight(_deleted!).dedupe);
    _deletedSource = profileSources.remove(id);
    _deletedFavorite = favorites.remove(id);
    if (selectedId == id) selectedId = null;
    _changed();
    _schedule(profiles: true, meta: true); unawaited(_save()); notifyListeners();
  }
  void undoDelete() {
    final p = _deleted;
    if (p == null || profiles.any((v) => v.id == p.id)) return;
    profiles.insert(_deletedIndex.clamp(0, profiles.length).toInt(), p);
    _dedupe.add(insight(p).dedupe);
    if (_deletedSource != null) profileSources[p.id] = _deletedSource!;
    if (_deletedFavorite) favorites.add(p.id);
    _deleted = null; _changed();
    _schedule(profiles: true, meta: true); unawaited(_save()); notifyListeners();
  }
  void duplicateProfile(Profile p) => upsertProfile(p.copy()..id = Profile.newId()..name = '${p.name} ✦');
  void toggleFavorite(String id) {
    if (!favorites.remove(id)) favorites.add(id);
    unawaited(_save()); notifyListeners();
  }

  // ------------------------------------------------------------ import

  Future<bool> importText(String text) async {
    final trimmed = text.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri?.scheme == 'https' && !trimmed.contains('\n')) return addSubscription(trimmed);
    if (importing) return false;
    importing = true; notifyListeners();
    try {
      if (text.length > SubscriptionClient.maxBytes) throw const FormatException('Import exceeds 8 MiB');
      final imported = await _parse(text);
      if (imported.isEmpty) throw FormatException(s.t('importFail'));
      var count = 0;
      Profile? last;
      for (final p in imported) {
        if (profiles.length >= 6000) break;
        if (!_admit(p)) continue;
        profiles.add(p); count++;
        last = p;
      }
      if (last != null && available(last) && !status.isActive) selectedId = last.id;
      lastMessage = '${s.t('imported')}: ${s.n(count)}';
      _changed();
      _schedule(profiles: true);
      await _save();
      return true;
    } catch (e) { lastMessage = '$e'; return false; }
    finally { importing = false; notifyListeners(); }
  }

  /// Deduplicates by server identity (not by display name) and keeps ids unique.
  bool _admit(Profile p) {
    final key = insight(p).dedupe;
    if (_dedupe.contains(key) || (p.shareLink.isNotEmpty && profiles.any((v) => v.shareLink == p.shareLink))) {
      ProfileInsight.forget(p.id);
      return false;
    }
    if (profiles.any((v) => v.id == p.id)) {
      ProfileInsight.forget(p.id);
      p.id = Profile.newId();
    }
    _dedupe.add(insight(p).dedupe);
    return true;
  }

  Future<List<Profile>> _parse(String text) async {
    Object? coreError;
    try {
      final list = await bridge.importLinks(text);
      if (list.isNotEmpty) return list;
    } catch (error) {
      coreError = error;
    }
    final local = Profile.tryImport(text);
    if (local != null) return [local];
    if (coreError != null) throw coreError;
    return [];
  }

  /// Adds a ready-made technique (Serverless, WARP, MASQUE…) as a profile.
  Future<Profile?> addLink(String link, {bool connectNow = false}) async {
    try {
      final list = await bridge.importLinks(link);
      if (list.isEmpty) return null;
      final p = list.first;
      final existing = profiles.where((v) => v.shareLink == p.shareLink).toList();
      final target = existing.isNotEmpty ? existing.first : p;
      if (existing.isEmpty) {
        if (profiles.any((v) => v.id == p.id)) p.id = Profile.newId();
        profiles.add(p);
        _dedupe.add(insight(p).dedupe);
        _changed();
        _schedule(profiles: true);
      }
      if (connectNow) {
        if (status.isActive) await disconnect();
        await connect(only: target);
      }
      notifyListeners();
      return target;
    } catch (e) {
      lastMessage = '$e';
      notifyListeners();
      return null;
    }
  }

  bool presetAvailable(TechniquePreset t) => t.needs.isEmpty || coreCapabilities[t.needs] == true;
  List<TechniquePreset> get presetsForOperator => techniquePresets.where((t) =>
      t.operators.isEmpty || operator == 'auto' || t.operators.contains(operator)).toList();

  /// Adds all usable presets of a group so the race can pick the winner.
  Future<int> addPresetGroup(String group) async {
    var added = 0;
    for (final t in presetsForOperator.where((t) => t.group == group && presetAvailable(t))) {
      if (profiles.any((v) => v.shareLink.split('#').first == t.link.split('#').first)) continue;
      if (await addLink(t.link) != null) added++;
    }
    return added;
  }

  Future<void> addWarpChain(Profile hop, {bool connectNow = true}) async {
    if (hop.isDns || hop.isAether || hop.protocol == 'warp' || hop.protocol == 'serverless') {
      lastMessage = tr('زنجیرهٔ WARP به یک کانفیگ سرور‌دار نیاز دارد', 'WARP chain needs a server-based config');
      notifyListeners();
      return;
    }
    await addLink(warpChainLink(hop.shareLink, hop.name), connectNow: connectNow);
  }

  /// WireGuard (e.g. Proton VPN free) dialed through public WARP.
  void setChainViaWarp(Profile p, bool enabled) {
    final copy = p.copy();
    if (enabled) {
      copy.advanced['chainVia'] = warpHopLink;
    } else {
      copy.advanced.remove('chainVia');
    }
    upsertProfile(copy);
  }

  // ------------------------------------------------------------ probes

  Future<void> ping(Profile p, {bool geo = true}) async {
    final limit = Platform.isAndroid ? 2 : 4;
    if (!available(p) || pinging.contains(p.id) || pinging.length >= limit) return;
    pinging.add(p.id); notifyListeners();
    try {
      final info = await bridge.pingInfo(p, geo: geo).timeout(p.isAether
          ? const Duration(minutes: 8, seconds: 10)
          : const Duration(seconds: 34));
      health.putIfAbsent(p.id, () => ProfileHealth()).success((info['delayMs'] as num).toInt(),
          DateTime.now(), country: info['country'] as String?, exitIp: info['exitIp'] as String?,
          colo: info['colo'] as String?);
    } catch (e) {
      // Missing bridge/plugin and malformed responses are not real probe evidence.
      if (e is TimeoutException ||
          (e is HttpException && e.message.contains('probe_failed:')) ||
          (e is PlatformException && e.code == 'PROBE_FAILED')) {
        health.putIfAbsent(p.id, () => ProfileHealth()).failure(DateTime.now());
      }
      if (visiblePage != 'home') lastMessage = '${p.name}: $e';
    } finally {
      pinging.remove(p.id);
      _changed();
      _schedule(meta: true, delay: const Duration(seconds: 12));
      notifyListeners();
    }
  }
  Future<void> pingAll() async {
    final list = availableProfiles.where((p) => !p.isAether).toList();
    final width = Platform.isAndroid ? 3 : 4;
    for (var i = 0; i < list.length && !_disposed && _foreground; i += width) {
      await Future.wait(list.skip(i).take(width).map(ping));
    }
  }

  /// Smart scout: a few real tunnel probes at a time, unmeasured profiles
  /// first and spread across countries, so the globe fills in and the next
  /// connect already knows the fastest paths. Bounded per app session.
  void _maybeScout() {
    // Never probe while a tunnel is up or starting: user traffic comes first and
    // every probe is a whole extra proxy instance in RAM.
    if (!scout || !_foreground || busy || status.isActive || pinging.isNotEmpty || _scoutBudget <= 0) return;
    if (visiblePage != 'home' && visiblePage != 'profiles') return;
    final activeTunnel = false;
    final every = batterySaver ? const Duration(seconds: 120)
        : activeTunnel
            ? (Platform.isAndroid ? const Duration(seconds: 45) : const Duration(seconds: 28))
            : (Platform.isAndroid ? const Duration(seconds: 16) : const Duration(seconds: 10));
    final now = DateTime.now();
    if (now.difference(_lastScout) < every) return;
    _lastScout = now;
    // Do not compete with user traffic: one background probe while connected.
    final width = batterySaver || activeTunnel ? 1 : (Platform.isAndroid ? 2 : 3);
    final fresh = <Profile>[];
    final stale = <Profile>[];
    final seenCountries = <String>{};
    for (final p in availableProfiles) {
      if (p.isDns || p.isAether) continue;
      final h = health[p.id];
      if (h == null || (h.successes == 0 && h.failures == 0)) {
        final c = countryCodeOf(p);
        if (seenCountries.add(c)) fresh.insert(0, p); else fresh.add(p);
      } else if (h.measuredAt != null && now.difference(h.measuredAt!) > const Duration(hours: 3) && h.failures < 3) {
        stale.add(p);
      }
      if (fresh.length > 64) break;
    }
    final picks = [...fresh, ...stale].take(width).toList();
    if (picks.isEmpty) return;
    _scoutBudget -= picks.length;
    unawaited(Future.wait(picks.map((p) => ping(p))));
  }

  // ------------------------------------------------------------ countries

  Map<String, CountryStat> get countryStats {
    if (_statsVersion == _version) return _stats;
    final out = <String, CountryStat>{};
    for (final p in availableProfiles) {
      if (p.isDns) continue;
      final iso = countryCodeOf(p);
      final st = out.putIfAbsent(iso, () => CountryStat(iso));
      final ins = insight(p);
      final h = health[p.id];
      st.catalogued++;
      if (h != null && (h.successes + h.totalFailures) > 0) {
        st.measured++;
        st._reliabilitySum += h.reliability;
      }
      // The atlas is a live network map, not a directory of untested or dead
      // endpoints. A node appears only after a successful tunneled HTTPS probe.
      if (h?.alive != true || h?.delayMs == null) continue;
      st.total++;
      st.alive++;
      st.members.add(p);
      st._securitySum += ins.securityScore;
      if (ins.leakRisk == 'low') st.leakSafe++;
      if (ins.cdn) st.cdn++;
      st.protocols.update(ins.protocol, (v) => v + 1, ifAbsent: () => 1);
      st._delaySum += h!.delayMs!;
      if (st.bestDelay == 0 || h.delayMs! < st.bestDelay) st.bestDelay = h.delayMs!;
    }
    _stats = out;
    _statsVersion = _version;
    return out;
  }

  List<CountryStat> get rankedCountries {
    final list = countryStats.values.where((c) => c.iso != 'XX' && c.alive > 0).toList()
      ..sort((a, b) {
        final byAlive = b.alive.compareTo(a.alive);
        return byAlive != 0 ? byAlive : b.confidence.compareTo(a.confidence);
      });
    return list;
  }

  int get healthyProfileCount =>
      rankedCountries.fold<int>(0, (sum, country) => sum + country.alive);

  void focus(String? iso) { focusCountry = iso; notifyListeners(); }

  /// Context-aware next steps shown after (and before) the first connection.
  List<Suggestion> get suggestions {
    final out = <Suggestion>[];
    final active = status.isConnected ? byId(status.profileId) : null;
    if (active != null) {
      final best = ranked(excludeId: active.id).where((v) => health[v.id]?.alive == true).firstOrNull;
      final cur = health[active.id]?.ewmaMs;
      final alt = best == null ? null : health[best.id]?.ewmaMs;
      if (best != null && cur != null && alt != null && alt < cur * 0.7) {
        out.add(Suggestion('faster', 'مسیر سریع‌تر پیدا شد', 'Faster path found',
          '${best.name} · ${alt.round()}ms', '${best.name} · ${alt.round()}ms', () async {
            await disconnect(); await connect(only: best);
          }));
      }
      final ins = insight(active);
      if (!active.isAether && ins.protocol != 'warp' && ins.protocol != 'serverless' && coreCapabilities['warp'] == true) {
        out.add(Suggestion('warpchain', 'زنجیرهٔ WARP روی همین کانفیگ', 'WARP chain on this config',
          'آی‌پی خروجی تمیز Cloudflare برای سایت‌هایی که آی‌پی دیتاسنتر را می‌بندند',
          'Clean Cloudflare exit IP for sites that block datacenter IPs', () => addWarpChain(active)));
      }
      if (ins.cdn && !cleanIp) {
        out.add(Suggestion('cleanip', 'تقویت آی‌پی تمیز CDN', 'CDN clean-IP booster',
          'لبه‌های سالم Cloudflare را هم مسابقه می‌دهد', 'Also races healthy Cloudflare edges',
          () async => setCleanIp(true)));
      }
    }
    if (!profiles.any((p) => p.protocol == 'serverless') && coreCapabilities['serverless'] == true) {
      out.add(Suggestion('serverless', 'Serverless-for-Iran', 'Serverless-for-Iran',
        'بدون سرور، برای گوگل/یوتیوب با تکه‌تکه‌سازی TLS', 'No server: TLS fragmentation for Google/YouTube',
        () async { await addPresetGroup('serverless'); }));
    }
    if (!profiles.any((p) => p.shareLink.contains('transport=h2') && p.shareLink.contains('sni=')) &&
        coreCapabilities['aether'] == true) {
      out.add(Suggestion('masque', 'MASQUE-h2 با SNI فریبنده', 'MASQUE-h2 with decoy SNI',
        'ایرانسل: chatgpt.com · همراه اول: grok.com', 'Irancell: chatgpt.com · MCI: grok.com',
        () async { await addPresetGroup('masque'); }));
    }
    if (!profiles.any((p) => p.protocol == 'warp') && coreCapabilities['warp'] == true) {
      out.add(Suggestion('warp', 'WARP عمومی', 'Public WARP', 'ثبت خودکار و چند درگاه برای مسابقه',
        'Auto-registration and several ports to race', () async { await addPresetGroup('warp'); }));
    }
    return out;
  }

  // ------------------------------------------------------------ subscriptions

  Future<bool> addSubscription(String url, {String name = '', String group = '', int limit = 400}) async {
    try {
      final uri = SubscriptionClient.validateUrl(url);
      if (subscriptions.length >= 200) throw const FormatException('Maximum 200 subscriptions');
      final existing = subscriptions.where((s) => s.url == uri.toString()).toList();
      if (existing.isNotEmpty) return refreshSubscription(existing.first);
      final source = Subscription(id: Profile.newId(), url: uri.toString(), name: name, group: group, limit: limit);
      subscriptions.add(source);
      final ok = await refreshSubscription(source);
      if (!ok) subscriptions.remove(source);
      _schedule(meta: true);
      notifyListeners();
      return ok;
    } catch (e) { lastMessage = '$e'; notifyListeners(); return false; }
  }

  bool isSubscribed(String url) => subscriptions.any((s) => s.url == url);

  Future<void> toggleCatalog(CatalogSource c, bool on) async {
    if (on) {
      await addSubscription(c.url, name: c.name, group: c.group, limit: c.limit);
    } else {
      final s = subscriptions.where((v) => v.url == c.url).firstOrNull;
      if (s != null) removeSubscription(s.id, dropProfiles: true);
    }
  }

  Future<void> refreshDueSubscriptions({bool force = false, bool retryFailed = false}) async {
    if ((!autoRefresh && !force) || !_foreground || _disposed) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return; // no network in unit tests
    final every = batterySaver ? const Duration(hours: 12) : const Duration(hours: 6);
    final now = DateTime.now();
    final retryAfter = batterySaver ? const Duration(minutes: 15) : const Duration(minutes: 2);
    final due = subscriptions.where((s) => force || s.refreshedAt == null ||
        (s.lastError.isNotEmpty && now.difference(s.refreshedAt!) >= retryAfter) ||
        now.difference(s.refreshedAt!) >= every ||
        (retryFailed && s.lastError.isNotEmpty)).toList();
    // Three at a time: fast, but never a burst of dozens of sockets.
    for (var i = 0; i < due.length && !_disposed; i += 3) {
      await Future.wait(due.skip(i).take(3).map(refreshSubscription));
    }
  }

  Future<bool> refreshSubscription(Subscription source,
      {Duration timeout = const Duration(seconds: 50), int? cap}) async {
    if (refreshing.contains(source.id)) return false;
    refreshing.add(source.id); source.lastError = ''; notifyListeners();
    try {
      final proxy = status.isConnected ? status.httpAddr : '';
      final result = await SubscriptionClient().fetch(
        source,
        tunnelProxy: proxy,
        maxDuration: timeout,
        attemptTimeout: timeout <= const Duration(seconds: 30)
            ? const Duration(seconds: 9)
            : const Duration(seconds: 20),
      );
      final now = DateTime.now();
      if (result.text != null) {
        final imported = await _parse(result.text!);
        if (imported.isEmpty) throw const FormatException('No supported profiles; existing profiles preserved');
        final links = imported.map((p) => p.shareLink).where((v) => v.isNotEmpty).toSet();
        var added = 0;
        for (final p in imported) {
          if (profiles.length >= 6000 || added >= (cap ?? source.limit)) break;
          if (capabilitiesLoaded && !available(p)) continue; // never store what cannot connect
          if (!_admit(p)) continue;
          profiles.add(p); profileSources[p.id] = source.id; added++;
        }
        // Never prune a currently advertised, favorite, selected or active profile.
        final doomed = profiles.where((p) => profileSources[p.id] == source.id &&
          !links.contains(p.shareLink) && p.id != selected?.id &&
          p.id != status.profileId && !favorites.contains(p.id) &&
          (health[p.id]?.canPrune(now) ?? false)).map((p) => p.id).toSet();
        profiles.removeWhere((p) {
          if (!doomed.contains(p.id)) return false;
          _dedupe.remove(insight(p).dedupe);
          ProfileInsight.forget(p.id);
          return true;
        });
        for (final id in doomed) { profileSources.remove(id); health.remove(id); }
        source.count = profileSources.values.where((v) => v == source.id).length;
        _changed();
        _schedule(profiles: true);
      }
      source..etag = result.etag..modified = result.modified..refreshedAt = now..via = result.via;
      _schedule(meta: true);
      return true;
    } catch (e) {
      // Avoid retry storms on a failing subscription; manual refresh stays available.
      source..lastError = '$e'..refreshedAt = DateTime.now();
      if (visiblePage != 'home') {
        lastMessage = '${tr('به‌روزرسانی ناموفق؛ پروفایل‌ها حفظ شدند', 'Refresh failed; profiles preserved')}: ${source.label}';
      }
      _schedule(meta: true);
      return false;
    } finally { refreshing.remove(source.id); notifyListeners(); }
  }
  void removeSubscription(String id, {bool dropProfiles = false}) {
    subscriptions.removeWhere((s) => s.id == id);
    if (dropProfiles) {
      final ids = profileSources.entries.where((e) => e.value == id).map((e) => e.key).toSet()
        ..remove(status.profileId)..removeAll(favorites);
      profiles.removeWhere((p) {
        if (!ids.contains(p.id)) return false;
        _dedupe.remove(insight(p).dedupe);
        ProfileInsight.forget(p.id);
        health.remove(p.id);
        return true;
      });
      _changed();
      _schedule(profiles: true);
    }
    profileSources.removeWhere((_, v) => v == id); // keep user profiles
    _schedule(meta: true); notifyListeners();
  }

  // ------------------------------------------------------------ privacy & scan

  Future<void> checkPrivacy() async {
    if (checkingPrivacy) return;
    checkingPrivacy = true; privacyResult = null; notifyListeners();
    try { privacyResult = await bridge.leakCheck(); }
    catch (e) { privacyResult = {'error': '$e', 'tunneled': false}; }
    finally { checkingPrivacy = false; notifyListeners(); }
  }
  Future<String?> startScan(Profile p) async {
    if (!p.isDns) return tr('اسکن ریزالور فقط برای DNS است', 'Resolver scan is DNS-only');
    try {
      final error = await bridge.scanStart(p);
      scan = ScanStatus({'running': error == null, 'total': p.resolverCount});
      notifyListeners(); return error;
    } catch (e) { return '$e'; }
  }
  Future<void> stopScan() async {
    try { await bridge.scanStop(); } catch (e) { lastMessage = '$e'; notifyListeners(); }
  }

  // ------------------------------------------------------------ settings

  void setTheme(String id) { themeId = id; haptic(); unawaited(_save()); notifyListeners(); }
  void setLang(String value) { lang = value; unawaited(_save()); notifyListeners(); }
  void setMode(String value) { if (status.isActive) return; mode = value; unawaited(_save()); notifyListeners(); }
  void setSystemProxy(bool value) { systemProxy = value; unawaited(_save()); notifyListeners(); }
  void setSplit(String value, Set<String> apps) { splitMode = value; splitApps = apps; unawaited(_save()); notifyListeners(); }
  void setHaptics(bool value) { haptics = value; unawaited(_save()); notifyListeners(); }
  void setMotion(bool value) { motion = value; unawaited(_save()); notifyListeners(); }
  void setBatterySaver(bool value) { batterySaver = value; _restartTimer(); unawaited(_save()); notifyListeners(); }
  void setAutoRefresh(bool value) { autoRefresh = value; unawaited(_save()); notifyListeners(); }
  void setAutoBest(bool value) { autoBest = value; unawaited(_save()); notifyListeners(); }
  void setCleanIp(bool value) { cleanIp = value; unawaited(_save()); notifyListeners(); }
  /// Returns an error text, or null when the port was accepted.
  String? setSocksPort(String text) {
    final v = int.tryParse(text.trim());
    if (status.isActive || busy) return tr('اول اتصال را قطع کنید', 'Disconnect first');
    if (v == null || v < 1024 || v > 65534) {
      return tr('عددی بین ۱۰۲۴ و ۶۵۵۳۴ وارد کنید', 'Enter a number between 1024 and 65534');
    }
    socksPort = v;
    unawaited(_save());
    notifyListeners();
    return null;
  }
  void setScout(bool value) { scout = value; if (value) _scoutBudget = math.max(_scoutBudget, 200); unawaited(_save()); notifyListeners(); }
  void setOperator(String value) { operator = value; unawaited(_save()); notifyListeners(); }
  String? takeMessage() { final value = lastMessage; lastMessage = null; return value; }
  Future<void> shutdown() async {
    _timer?.cancel(); await _linkSub?.cancel(); await _save(); await bridge.shutdown();
  }
  @override
  void dispose() { _disposed = true; _timer?.cancel(); _saveTimer?.cancel(); _linkSub?.cancel(); super.dispose(); }
}

/// Unused-import guard for countryOf in callers that only need stats.
Country countryFor(CountryStat s) => countryOf(s.iso);
