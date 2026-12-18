import 'package:flutter_test/flutter_test.dart';
import 'package:sohrabi/data/source_catalog.dart';
import 'package:sohrabi/models/subscription.dart';

void main() {
  test('catalog migration fills missing defaults without duplicates', () {
    final subscriptions = <Subscription>[
      Subscription(
        id: 'already-there',
        url: catalogSources.first.url,
        name: catalogSources.first.name,
      ),
    ];

    final changed = seedDefaultSubscriptions(subscriptions);
    expect(changed, isTrue);

    for (final source in catalogSources.where((item) => item.defaultOn)) {
      expect(
        subscriptions.where((saved) => saved.url == source.url),
        hasLength(1),
      );
    }

    expect(seedDefaultSubscriptions(subscriptions), isFalse);
  });
}
