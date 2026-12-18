import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/profile.dart';
import 'status.dart';

class InstalledApp {
  InstalledApp(this.package, this.label);
  final String package;
  final String label;
}

/// A structured error returned by the local Windows/macOS/Linux sidecar.
/// Keeping API errors separate from socket errors prevents restarting a
/// healthy engine when it correctly rejects an invalid profile.
class CoreApiException extends HttpException {
  CoreApiException(this.statusCode, String message, {Uri? uri})
      : super(message, uri: uri);
  final int statusCode;

  @override
  String toString() => 'Core API HTTP $statusCode: $message';
}

String _desktopErrorText(Object error) {
  if (error is CoreApiException) {
    final detail = error.message.trim();
    if (error.statusCode == 400) return 'Core configuration rejected: $detail';
    return 'Core API returned HTTP ${error.statusCode}: $detail';
  }
  if (error is SocketException) {
    return 'Sohrabi Core connection failed: ${error.message}';
  }
  if (error is HttpException) {
    return 'Sohrabi Core HTTP transport failed: ${error.message}';
  }
  if (error is TimeoutException) {
    return 'Sohrabi Core did not respond before the request timed out.';
  }
  if (error is StateError) return error.message.toString();
  return error.toString();
}

/// Platform-neutral access to the Sohrabi engine.
abstract class CoreBridge {
  static CoreBridge create() =>
      Platform.isAndroid ? AndroidBridge() : DesktopBridge();

  bool get supportsVpn;
  bool get supportsSystemProxy;
  bool get supportsSplitTunnel;

  Future<void> init();
  Future<void> openVpnSettings() async {}
  Future<List<Profile>> importLinks(String text);
  Future<int> ping(Profile profile);
  /// Delay plus measured exit country/IP. Falls back to [ping] on old cores.
  Future<Map<String, dynamic>> pingInfo(Profile profile, {bool geo = true}) async =>
      {'delayMs': await ping(profile)};
  Future<Map<String, dynamic>> capabilities();
  Future<Map<String, dynamic>> leakCheck();
  Future<bool> prepareVpn();
  Future<String?> start(
    Profile p, {
    required String mode,
    bool systemProxy = false,
    String splitMode = 'off',
    List<String> apps = const [],
  });
  Future<void> stop();
  Future<EngineStatus> status();
  Future<List<LogLine>> logs(int after, {int max = 500});
  Future<void> clearLogs();
  Future<String?> scanStart(Profile p);
  Future<ScanStatus> scanStatus();
  Future<void> scanStop();
  Future<List<InstalledApp>> installedApps() async => const [];
  Future<String?> takeIncomingLink() async => null;
  Stream<String> get incomingLinks => const Stream.empty();
  Future<void> shutdown() async {}
}

// ------------------------------------------------------------------ Android

class AndroidBridge extends CoreBridge {
  static const _ch = MethodChannel('app.sohrabi/core');
  final _links = StreamController<String>.broadcast();

  @override
  bool get supportsVpn => true;
  @override
  bool get supportsSystemProxy => false;
  @override
  bool get supportsSplitTunnel => true;

  @override
  Future<void> init() async {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onLink' && call.arguments is String) {
        _links.add(call.arguments as String);
      }
      return null;
    });
  }


  @override
  Future<List<Profile>> importLinks(String text) async {
    final raw = await _ch.invokeMethod<String>('importLinks', {'text': text});
    return _decodeProfiles(raw == null ? const [] : jsonDecode(raw));
  }

  @override
  Future<int> ping(Profile profile) async {
    final delay = await _ch.invokeMethod<int>('ping',
        {'profile': jsonEncode(profile.toJson())});
    if (delay == null || delay < 0) throw const FormatException('Delay unavailable');
    return delay;
  }

  @override
  Future<Map<String, dynamic>> pingInfo(Profile profile, {bool geo = true}) async {
    try {
      final raw = await _ch.invokeMethod<String>('pingInfo',
          {'profile': jsonEncode(profile.toJson()), 'geo': geo});
      final m = _decodeObject(raw);
      if (m['delayMs'] is! num || (m['delayMs'] as num) < 0) throw const FormatException('Delay unavailable');
      return m;
    } on MissingPluginException {
      return {'delayMs': await ping(profile)};
    }
  }

  @override
  Future<Map<String, dynamic>> capabilities() async =>
      _decodeObject(await _ch.invokeMethod<String>('capabilities'));

  @override
  Future<Map<String, dynamic>> leakCheck() async =>
      _decodeObject(await _ch.invokeMethod<String>('leakCheck'));

  @override
  Stream<String> get incomingLinks => _links.stream;

  @override
  Future<String?> takeIncomingLink() async =>
      await _ch.invokeMethod<String>('takeLink');

  @override
  Future<void> openVpnSettings() async {
    await _ch.invokeMethod<bool>('openVpnSettings');
  }

  @override
  Future<bool> prepareVpn() async =>
      (await _ch.invokeMethod<bool>('prepareVpn')) ?? false;

  @override
  Future<String?> start(Profile p,
      {required String mode,
      bool systemProxy = false,
      String splitMode = 'off',
      List<String> apps = const []}) async {
    try {
      await _ch.invokeMethod('start', <String, dynamic>{
        'profile': jsonEncode(p.toJson()),
        'mode': mode,
        'splitMode': splitMode,
        'apps': apps,
      });
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
  }

  @override
  Future<void> stop() async => _ch.invokeMethod('stop');

  @override
  Future<EngineStatus> status() async {
    final raw = await _ch.invokeMethod<String>('status');
    if (raw == null || raw.isEmpty) return EngineStatus.idle();
    return EngineStatus(Map<String, dynamic>.from(jsonDecode(raw) as Map));
  }

  @override
  Future<List<LogLine>> logs(int after, {int max = 500}) async {
    final raw = await _ch.invokeMethod<String>(
        'logs', <String, dynamic>{'after': after, 'max': max});
    if (raw == null) return const [];
    return (jsonDecode(raw) as List)
        .whereType<Map>()
        .map((m) => LogLine.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  Future<void> clearLogs() async => _ch.invokeMethod('clearLogs');

  @override
  Future<String?> scanStart(Profile p) async {
    try {
      await _ch.invokeMethod(
          'scanStart', <String, dynamic>{'profile': jsonEncode(p.toJson())});
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
  }

  @override
  Future<ScanStatus> scanStatus() async {
    final raw = await _ch.invokeMethod<String>('scanStatus');
    return ScanStatus(raw == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map));
  }

  @override
  Future<void> scanStop() async => _ch.invokeMethod('scanStop');

  @override
  Future<List<InstalledApp>> installedApps() async {
    final list = await _ch.invokeMethod<List<dynamic>>('apps') ?? const [];
    final apps = list
        .whereType<Map>()
        .map((m) => InstalledApp('${m['pkg']}', '${m['label']}'))
        .toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return apps;
  }
}

// ------------------------------------------------------------------ Desktop

/// Talks to the bundled `sohrabi-core` sidecar over a token-protected
/// loopback API. The sidecar exits by itself if this app disappears.
class DesktopBridge extends CoreBridge {
  Process? _proc;
  int _port = 0;
  String _token = '';
  String _stderrTail = '';
  HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..idleTimeout = const Duration(seconds: 12);
  Future<void>? _starting;
  Future<void>? _restarting;
  // The sidecar only lives while a tunnel is up (or briefly after use). When
  // the user disconnects it is shut down completely: zero processes, zero RAM.
  bool _connected = false;
  DateTime _lastUse = DateTime.now();
  Timer? _sleepTimer;

  void _armSleep() {
    _sleepTimer?.cancel();
    if (_connected) return;
    _sleepTimer = Timer(const Duration(seconds: 12), () {
      if (_connected) return;
      if (DateTime.now().difference(_lastUse) >= const Duration(seconds: 10)) {
        unawaited(_sleepNow());
      } else {
        _armSleep();
      }
    });
  }

  Future<void> _sleepNow() async {
    final proc = _proc;
    if (proc == null || _connected) return;
    try {
      await _requestOnce('POST', '/v1/quit', timeout: const Duration(seconds: 2));
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_connected) return;
    if (identical(_proc, proc)) {
      proc.kill();
      _proc = null;
      _port = 0;
      _token = '';
      _client.close(force: true);
      _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5)
        ..idleTimeout = const Duration(seconds: 12);
    }
  }

  @override
  bool get supportsVpn => false;
  @override
  bool get supportsSystemProxy => Platform.isWindows;
  @override
  bool get supportsSplitTunnel => false;

  String get _exeName => Platform.isWindows ? 'sohrabi-core.exe' : 'sohrabi-core';

  @override
  Future<void> init() async {
    await _ensure();
    _armSleep();
  }

  Future<void> _ensure() {
    if (_proc != null && _port > 0) return Future<void>.value();
    return _starting ??= _launch();
  }

  void _rememberStderr(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    _stderrTail = '$_stderrTail\n$trimmed';
    if (_stderrTail.length > 3500) {
      _stderrTail = _stderrTail.substring(_stderrTail.length - 3500);
    }
  }

  Future<void> _launch() async {
    final ready = Completer<int>();
    try {
      _stderrTail = '';
      final dir = File(Platform.resolvedExecutable).parent.path;
      final exe = '$dir${Platform.pathSeparator}$_exeName';
      if (!await File(exe).exists()) {
        throw StateError('Sohrabi Core executable is missing: $exe');
      }
      final support = await getApplicationSupportDirectory();
      await Directory(support.path).create(recursive: true);
      final random = Random.secure();
      _token = List.generate(48, (_) => random.nextInt(16).toRadixString(16)).join();
      final proc = await Process.start(
        exe,
        ['-token', _token, '-data', support.path],
        workingDirectory: dir,
        runInShell: false,
      );
      _proc = proc;

      proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        final match = RegExp(r'SOHRABI_API_READY\s+(\d+)').firstMatch(line);
        if (match != null && !ready.isCompleted) {
          final port = int.tryParse(match.group(1)!);
          if (port != null && port > 0 && port <= 65535) {
            ready.complete(port);
          } else {
            ready.completeError(StateError('Sohrabi Core announced an invalid local API port.'));
          }
        }
      }, onError: (Object error) {
        if (!ready.isCompleted) ready.completeError(error);
      });

      proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_rememberStderr, onError: (Object error) {
        _rememberStderr('stderr stream: $error');
      });

      unawaited(proc.exitCode.then((code) {
        if (identical(_proc, proc)) {
          _proc = null;
          _port = 0;
        }
        if (!ready.isCompleted) {
          final tail = _stderrTail.trim();
          ready.completeError(StateError(
            'Sohrabi Core exited before the local API became ready (exit $code).'
            '${tail.isEmpty ? '' : '\n$tail'}',
          ));
        }
      }));

      _port = await ready.future.timeout(
        const Duration(seconds: 18),
        onTimeout: () => throw TimeoutException(
          'Sohrabi Core did not announce its local API port.'
          '${_stderrTail.trim().isEmpty ? '' : '\n$_stderrTail'}',
        ),
      );
      if (!identical(_proc, proc)) {
        _port = 0;
        throw StateError('Sohrabi Core exited during startup.');
      }
    } catch (error) {
      _proc?.kill();
      _proc = null;
      _port = 0;
      _token = '';
      final detail = _stderrTail.trim();
      throw StateError(
        'Could not start Sohrabi Core: ${_desktopErrorText(error)}'
        '${detail.isEmpty ? '' : '\n$detail'}',
      );
    } finally {
      _starting = null;
    }
  }

  Future<void> _restartAfterTransportFailure() async {
    final running = _restarting;
    if (running != null) {
      await running;
      return;
    }
    final restart = _restartSidecarNow();
    _restarting = restart;
    try {
      await restart;
    } finally {
      if (identical(_restarting, restart)) _restarting = null;
    }
  }

  Future<void> _restartSidecarNow() async {
    final old = _proc;
    _proc = null;
    _port = 0;
    _token = '';
    if (old != null) {
      old.kill();
      try {
        await old.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _client.close(force: true);
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..idleTimeout = const Duration(seconds: 12);
    await _ensure();
  }

  Future<dynamic> _requestOnce(String method, String path,
      {Object? body, Map<String, String>? query,
      Duration timeout = const Duration(seconds: 25)}) async {
    final port = _port;
    final token = _token;
    if (port <= 0 || token.isEmpty) {
      throw const SocketException('Sohrabi Core local API is not ready');
    }
    final uri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: path,
      queryParameters: query,
    );
    final request = await _client.openUrl(method, uri);
    request.headers.set('X-Sohrabi-Token', token);
    request.headers.set(HttpHeaders.connectionHeader, 'close');
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(body is String ? body : jsonEncode(body));
    }
    final response = await request.close().timeout(timeout);
    final responseText = await response.transform(utf8.decoder).join().timeout(timeout);
    dynamic decoded;
    if (responseText.isNotEmpty) {
      try {
        decoded = jsonDecode(responseText);
      } on FormatException {
        if (response.statusCode < 400) {
          throw FormatException(
            'Sohrabi Core returned invalid JSON (${responseText.length} characters).',
          );
        }
        decoded = responseText;
      }
    }
    if (response.statusCode >= 400) {
      final message = decoded is Map
          ? '${decoded['error'] ?? decoded['message'] ?? responseText}'
          : '$decoded';
      throw CoreApiException(response.statusCode, message, uri: uri);
    }
    return decoded;
  }

  Future<dynamic> _call(String method, String path,
      {Object? body, Map<String, String>? query,
      Duration timeout = const Duration(seconds: 25)}) async {
    _lastUse = DateTime.now();
    await _ensure();
    try {
      return await _requestOnce(method, path, body: body, query: query,
          timeout: timeout).timeout(timeout);
    } on CoreApiException {
      rethrow;
    } catch (error) {
      // A transient loopback socket failure usually means the Windows sidecar
      // exited or its listener was reset. Recreate it once and retry the
      // request. HTTP 4xx/5xx responses are not transport failures and never
      // trigger a restart.
      final transportFailure = error is SocketException || error is HttpException;
      if (!transportFailure || path == '/v1/quit') rethrow;
      await _restartAfterTransportFailure();
      return _requestOnce(method, path, body: body, query: query,
          timeout: timeout).timeout(timeout);
    }
  }

  @override
  Future<List<Profile>> importLinks(String text) async =>
      _decodeProfiles(await _call('POST', '/v1/import', body: {'text': text}));

  @override
  Future<int> ping(Profile profile) async {
    final result = await _call('POST', '/v1/ping',
        body: profile.toJson(),
        timeout: profile.isAether
            ? const Duration(minutes: 8)
            : const Duration(seconds: 25));
    if (result is! Map || result['delayMs'] is! num ||
        (result['delayMs'] as num) < 0) {
      throw const FormatException('Delay unavailable');
    }
    return (result['delayMs'] as num).toInt();
  }

  @override
  Future<Map<String, dynamic>> pingInfo(Profile profile, {bool geo = true}) async {
    final result = await _call('POST', '/v1/ping',
        body: profile.toJson(), query: geo ? {'geo': '1'} : null,
        timeout: profile.isAether ? const Duration(minutes: 8) : const Duration(seconds: 32));
    if (result is! Map || result['delayMs'] is! num || (result['delayMs'] as num) < 0) {
      throw const FormatException('Delay unavailable');
    }
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<Map<String, dynamic>> capabilities() async =>
      _decodeObject(await _call('GET', '/v1/capabilities'));

  @override
  Future<Map<String, dynamic>> leakCheck() async =>
      _decodeObject(await _call('GET', '/v1/leak-check'));

  @override
  Future<bool> prepareVpn() async => true;

  @override
  Future<String?> start(Profile p,
      {required String mode,
      bool systemProxy = false,
      String splitMode = 'off',
      List<String> apps = const []}) async {
    try {
      _sleepTimer?.cancel();
      final result = await _call('POST', '/v1/start',
          body: p.toJson(), query: systemProxy ? {'sysproxy': '1'} : null);
      _connected = true;
      if (result is Map && result['warning'] != null) return '${result['warning']}';
      return null;
    } catch (error) {
      _armSleep();
      return _desktopErrorText(error);
    }
  }

  @override
  Future<void> stop() async {
    try {
      if (_proc != null) await _call('POST', '/v1/stop');
    } finally {
      _connected = false;
      _lastUse = DateTime.now();
      _armSleep();
    }
  }

  @override
  Future<EngineStatus> status() async {
    // Never wake a sleeping sidecar just to learn that nothing is running.
    if (_proc == null && !_connected && _starting == null) return EngineStatus.idle();
    try {
      final result = await _call('GET', '/v1/status');
      if (result is Map && result['status'] is Map) {
        final map = Map<String, dynamic>.from(result['status'] as Map);
        map['systemProxy'] = result['systemProxy'];
        return EngineStatus(map);
      }
      return EngineStatus.idle();
    } catch (error) {
      return EngineStatus({
        'state': 'error',
        'error': _desktopErrorText(error),
      });
    }
  }

  @override
  Future<List<LogLine>> logs(int after, {int max = 500}) async {
    final result = await _call('GET', '/v1/logs',
        query: {'after': '$after', 'max': '$max'});
    if (result is! List) return const [];
    return result
        .whereType<Map>()
        .map((m) => LogLine.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  Future<void> clearLogs() async => _call('DELETE', '/v1/logs');

  @override
  Future<String?> scanStart(Profile p) async {
    try {
      await _call('POST', '/v1/scan', body: p.toJson());
      return null;
    } catch (error) {
      return _desktopErrorText(error);
    }
  }

  @override
  Future<ScanStatus> scanStatus() async {
    final result = await _call('GET', '/v1/scan');
    return ScanStatus(result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{});
  }

  @override
  Future<void> scanStop() async => _call('DELETE', '/v1/scan');

  @override
  Future<void> shutdown() async {
    _sleepTimer?.cancel();
    try {
      if (_proc != null) await _call('POST', '/v1/quit').timeout(const Duration(seconds: 3));
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 450));
    _proc?.kill();
    _proc = null;
    _port = 0;
    _token = '';
    _client.close(force: true);
  }
}


List<Profile> _decodeProfiles(dynamic raw) {
  if (raw is! List) throw const FormatException('Expected a profile array');
  return raw.whereType<Map>()
      .map((m) => Profile.fromJson(Map<String, dynamic>.from(m))).toList();
}

Map<String, dynamic> _decodeObject(dynamic raw) {
  if (raw is String) raw = jsonDecode(raw);
  if (raw is! Map) throw const FormatException('Expected an object');
  return Map<String, dynamic>.from(raw);
}
