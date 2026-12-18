import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sohrabi/app_state.dart';
import 'package:sohrabi/core/bridge.dart';
import 'package:sohrabi/core/status.dart';
import 'package:sohrabi/core/support_bundle.dart';
import 'package:sohrabi/models/profile.dart';
import 'package:sohrabi/models/profile_health.dart';
import 'package:sohrabi/models/subscription.dart';
import 'package:sohrabi/widgets/galaxy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all Go policy fields survive copying without sharing mutable lists', () {
    final p = Profile.blank()
      ..kind = 'vless'..shareLink = 'vless://id@example.org:443#Test'
      ..routing = 'custom'..customRules = ['direct:domain:example.ir']
      ..fragment = 'balanced'..network = 'cellular'
      ..killSwitch = false..blockIPv6 = true..blockSTUN = true;
    final back = p.copy();
    expect(back.toJson(), p.toJson());
    back.customRules.add('block:keyword:ads');
    expect(p.customRules, hasLength(1));
    expect(back.toLink(), p.shareLink);
  });

  test('legacy profiles default to DNS and conservative policy', () {
    final p = Profile.fromJson({'name': 'Legacy'});
    expect(p.kind, 'dns');
    expect(p.killSwitch, isFalse);
    expect(p.blockIPv6, isTrue);
    expect(p.blockSTUN, isTrue);
  });

  test('JSON links without kind are not DNS and URI aliases are canonical', () {
    final proxy = Profile.fromJson({'shareLink': 'vless://id@example.org:443'});
    expect(proxy.isDns, isFalse);
    expect(proxy.protocol, 'vless');
    final wg = Profile.fromJson({'shareLink': 'wg://key@example.org:51820'});
    expect(wg.protocol, 'wireguard');
    final socks = Profile.fromJson({'shareLink': 'socks5://example.org:1080'});
    expect(socks.protocol, 'socks');
  });

  test('the seeded Aether link is byte-for-byte exact', () {
    expect(Profile.aether().shareLink,
      'aether://?protocol=masque&scan=balanced&ip=v4&transport=h2&fingerprint=semi-python&psiphon=chain&psiphon_mode=auto&psiphon_bundled=0#Aether');
  });

  test('six rapid failures cannot prune; spaced failures require seven days', () {
    final start = DateTime.utc(2026, 1, 1);
    final h = ProfileHealth();
    for (var i = 0; i < 10; i++) { h.failure(start.add(Duration(seconds: i))); }
    expect(h.failures, 1);
    expect(h.canPrune(start.add(const Duration(days: 30))), isFalse);
    for (var i = 1; i <= 5; i++) { h.failure(start.add(Duration(days: i * 2))); }
    expect(h.canPrune(start.add(const Duration(days: 10))), isTrue);
    h.success(100, start.add(const Duration(days: 11)));
    expect(h.canPrune(start.add(const Duration(days: 30))), isFalse);
  });

  test('EWMA and jitter respond to real observations', () {
    final h = ProfileHealth();
    h.success(100, DateTime.utc(2026));
    h.success(200, DateTime.utc(2026, 1, 2));
    expect(h.ewmaMs, 125);
    expect(h.jitterMs, 25);
    expect(ProfileHealth.fromJson(h.toJson()).score, h.score);
  });

  test('subscription URLs require public HTTPS without embedded credentials', () {
    expect(SubscriptionClient.validateUrl('https://example.org/feed').host, 'example.org');
    for (final url in ['http://example.org', 'file:///etc/passwd',
      'https://user:pass@example.org', 'https://localhost/feed', 'https://router.local']) {
      expect(() => SubscriptionClient.validateUrl(url), throwsFormatException);
    }
  });

  test('support summary excludes profiles and masks known credentials', () {
    final p = Profile.blank()..name = 'Secret station'..key = 'very-secret'
      ..domains = ['hidden.example.org'];
    final text = supportBundle(profiles: [p],
      logs: [LogLine(1, DateTime.utc(2026), 'INFO',
        'key=very-secret hidden.example.org https://private.example/sub?token=abc 192.0.2.1')],
      status: EngineStatus.idle(), capabilities: {'aether': false}, mode: 'proxy');
    expect(text, isNot(contains('very-secret')));
    expect(text, isNot(contains('hidden.example.org')));
    expect(text, isNot(contains('private.example')));
    expect(text, isNot(contains('192.0.2.1')));
  });

  test('many one-character secrets cannot recursively expand support markers', () {
    final profiles = [
      for (final secret in ['a', 'e', 'd', 'r', 't', 'c'])
        Profile.blank()..key = secret..socksPass = secret,
    ];
    final text = redactSupportText(List.filled(40, 'redacted aether ').join(), profiles);
    expect(text.length, lessThan(8192));
    expect(text, isNot(contains('[r[redacted]')));
    expect(redactSupportText(List.filled(10000, 'a').join(), profiles).length,
      lessThanOrEqualTo(8192));
    final capsule = jsonDecode(supportBundle(profiles: profiles,
      logs: [for (var i = 0; i < 500; i++)
        LogLine(i, DateTime.utc(2026), 'INFO', 'aether redacted')],
      status: EngineStatus.idle(), capabilities: {}, mode: 'proxy')) as Map;
    expect(capsule['logs'], hasLength(200));
  });

  test('Android bridge matches import, ping, capability and leak-check contracts', () async {
    const channel = MethodChannel('app.sohrabi/core');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'importLinks' => jsonEncode([Profile.aether().toJson()]),
          'ping' => 143,
          'capabilities' => '{"aether":false,"xray":true}',
          'leakCheck' => '{"exitIp":"192.0.2.1","tunneled":true,"osWide":false}',
          _ => null,
        };
      });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null));
    final bridge = AndroidBridge();
    final p = (await bridge.importLinks('aether://…')).single;
    expect((calls.first.arguments as Map)['text'], 'aether://…');
    expect(await bridge.ping(p), 143);
    final ping = calls.firstWhere((c) => c.method == 'ping');
    expect(jsonDecode((ping.arguments as Map)['profile'] as String), p.toJson());
    expect((await bridge.capabilities())['aether'], isFalse);
    expect((await bridge.leakCheck())['osWide'], isFalse);
  });

  test('unavailable Aether stays first in storage but not in selection', () async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState(_FakeBridge());
    await state.load();
    addTearDown(state.dispose);
    expect(state.themeId, 'earth');
    expect(state.profiles.first.shareLink, Profile.defaultAetherLink);
    expect(state.availableProfiles, isEmpty);
    expect(state.selected, isNull);
    final dns = Profile.blank();
    state.upsertProfile(dns);
    expect(state.selected?.id, dns.id);
    expect(state.profiles.first.isAether, isTrue);
  });

  test('desktop API errors are structured instead of generic HttpException text', () {
    final error = CoreApiException(400, 'invalid proxy profile');
    expect(error.toString(), 'Core API HTTP 400: invalid proxy profile');
  });

  test('core configuration and loopback transport errors are readable', () {
    final config = EngineStatus({
      'state': 'error',
      'error': 'core config: engine rejected the generated configuration: bad resolver',
    });
    expect(config.displayError(true), contains('خطای پیکربندی هسته'));
    expect(config.displayError(false), contains('Core configuration error'));

    final transport = EngineStatus({
      'state': 'error',
      'error': 'Sohrabi Core connection failed: Connection refused',
    });
    expect(transport.displayError(true), contains('ارتباط برنامه با هسته ویندوز'));
  });

  test('explicit double-tap connection switches from the active profile', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = _SwitchBridge();
    final state = AppState(bridge);
    await state.load();
    addTearDown(state.dispose);
    state.coreCapabilities = {'xray': true};

    final first = Profile.blank()
      ..id = 'first-route'
      ..kind = 'vless'
      ..shareLink = 'vless://first@example.org:443#First';
    final second = Profile.blank()
      ..id = 'second-route'
      ..kind = 'vless'
      ..shareLink = 'vless://second@example.org:443#Second';
    state.upsertProfile(first);
    state.upsertProfile(second);
    state.status = EngineStatus({'state': 'connected', 'profile': first.id});

    await state.connect(only: second);

    expect(bridge.stopCalls, 1);
    expect(bridge.startedProfiles, hasLength(1));
    expect(bridge.startedProfiles.single.id, second.id);
  });

  test('desktop configuration errors do not become dead-profile evidence', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = _ProbeFailureBridge();
    final state = AppState(bridge);
    await state.load();
    addTearDown(state.dispose);
    final p = Profile.blank();
    state.upsertProfile(p);
    await state.ping(p);
    expect(state.health[p.id], isNull);
    bridge.message = 'probe_failed: tunneled HTTPS timeout';
    await state.ping(p);
    expect(state.health[p.id]?.failures, 1);
  });

  test('explicitly unsupported protocols cannot connect through xray fallback', () {
    final state = AppState(_FakeBridge());
    state.coreCapabilities = {'xray': true, 'hysteria2': false};
    final p = Profile.blank()..kind = 'hysteria2'..shareLink = 'hysteria2://p@example.org';
    expect(state.available(p), isFalse);
    state.dispose();
  });

  testWidgets('system reduced motion freezes the scene clock', (tester) async {
    var builds = 0;
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: CappedMotion(builder: (_, time) {
        builds++;
        return Text('$time', textDirection: TextDirection.ltr);
      }),
    )));
    final initial = builds;
    await tester.pump(const Duration(seconds: 1));
    expect(builds, initial);
    expect(find.text('0.0'), findsOneWidget);
  });
}

class _FakeBridge extends CoreBridge {
  @override
  bool get supportsVpn => false;
  @override
  bool get supportsSystemProxy => false;
  @override
  bool get supportsSplitTunnel => false;
  @override
  Future<void> init() async {}
  @override
  Future<Map<String, dynamic>> capabilities() async => {'aether': false, 'xray': true};
  @override
  Future<List<Profile>> importLinks(String text) async => [];
  @override
  Future<int> ping(Profile profile) async => 123;
  @override
  Future<Map<String, dynamic>> leakCheck() async => {'tunneled': false};
  @override
  Future<bool> prepareVpn() async => true;
  @override
  Future<String?> start(Profile p, {required String mode, bool systemProxy = false,
    String splitMode = 'off', List<String> apps = const []}) async => null;
  @override
  Future<void> stop() async {}
  @override
  Future<EngineStatus> status() async => EngineStatus.idle();
  @override
  Future<List<LogLine>> logs(int after, {int max = 500}) async => [];
  @override
  Future<void> clearLogs() async {}
  @override
  Future<String?> scanStart(Profile p) async => null;
  @override
  Future<ScanStatus> scanStatus() async => ScanStatus({});
  @override
  Future<void> scanStop() async {}
}


class _SwitchBridge extends _FakeBridge {
  int stopCalls = 0;
  final List<Profile> startedProfiles = [];

  @override
  Future<String?> start(Profile p, {required String mode, bool systemProxy = false,
      String splitMode = 'off', List<String> apps = const []}) async {
    startedProfiles.add(p.copy());
    return null;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _ProbeFailureBridge extends _FakeBridge {
  String message = 'unsupported transport configuration';
  @override
  Future<int> ping(Profile profile) async => throw HttpException(message);
}
