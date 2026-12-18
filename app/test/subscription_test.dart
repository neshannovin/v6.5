import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sohrabi/models/subscription.dart';

void main() {
  group('SubscriptionClient Android-safe DNS selection', () {
    test('discards private answers without discarding public answers', () {
      final safe = SubscriptionClient.publicAddresses([
        InternetAddress('192.168.1.10'),
        InternetAddress('10.0.0.8'),
        InternetAddress('1.1.1.1'),
      ]);

      expect(safe.map((address) => address.address), ['1.1.1.1']);
    });

    test('prefers IPv4 when both address families are public', () {
      final safe = SubscriptionClient.publicAddresses([
        InternetAddress('2606:4700:4700::1111'),
        InternetAddress('1.1.1.1'),
        InternetAddress('8.8.8.8'),
      ]);

      expect(safe.map((address) => address.address).toList(), [
        '1.1.1.1',
        '8.8.8.8',
        '2606:4700:4700::1111',
      ]);
    });

    test('accepts RFC 6052 well-known NAT64 only for public embedded IPv4', () {
      final safe = SubscriptionClient.publicAddresses([
        InternetAddress('64:ff9b::808:808'),
        InternetAddress('64:ff9b::a00:1'),
      ]);

      expect(safe.map((address) => address.address), ['64:ff9b::808:808']);
    });

    test('rejects loopback, link-local, documentation and reserved addresses', () {
      final safe = SubscriptionClient.publicAddresses([
        InternetAddress('127.0.0.1'),
        InternetAddress('169.254.10.20'),
        InternetAddress('192.0.2.10'),
        InternetAddress('198.18.0.1'),
        InternetAddress('203.0.113.20'),
        InternetAddress('2001:db8::1'),
        InternetAddress('fe80::1'),
      ]);

      expect(safe, isEmpty);
    });
  });
}
