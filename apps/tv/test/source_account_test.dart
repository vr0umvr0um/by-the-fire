import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/source_account.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 6, 12);

  XtreamAccount ending(DateTime end, {String status = 'Active'}) =>
      XtreamAccount(status: status, expiresAt: end);

  test('the card says until when the subscription runs', () {
    expect(
      accountLine(ending(DateTime(2027, 3, 12)), now),
      'Abonnement jusqu’au 12/3/2027',
    );
    expect(accountEndsSoon(ending(DateTime(2027, 3, 12)), now), isFalse);
  });

  test('a week before the end, it warns', () {
    final soon = ending(DateTime(2026, 12, 9, 13));
    expect(accountLine(soon, now), startsWith('Abonnement : plus que 3 jours'));
    expect(accountEndsSoon(soon, now), isTrue);
  });

  test('an ended or blocked subscription says so', () {
    expect(
      accountLine(ending(DateTime(2026, 12, 1)), now),
      'Abonnement expiré le 1/12/2026',
    );
    final banned = ending(DateTime(2027, 1, 1), status: 'Banned');
    expect(accountLine(banned, now), 'Abonnement banned');
    expect(accountEndsSoon(banned, now), isTrue);
  });

  test('no end date: nothing to say', () {
    expect(accountLine(const XtreamAccount(status: 'Active'), now), isNull);
  });

  test('only what is shown is kept, never the password', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    keepAccount(store, 1, {
      'user_info': {
        'username': 'u',
        'password': 'secret',
        'status': 'Active',
        'exp_date': '1796083200',
      },
    });
    expect(store.setting('source.account.1'), isNot(contains('secret')));
    expect(storedAccount(store, 1)!.expiresAt, isNotNull);
  });
}
