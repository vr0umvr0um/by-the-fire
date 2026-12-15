import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/ui/intro_skip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Duration s(int seconds) => Duration(seconds: seconds);

  test('the end of the credits is remembered for the whole series', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    expect(introEndOf(store, 'lost'), isNull);
    rememberIntroEnd(
      store,
      'lost',
      const Duration(seconds: 94, milliseconds: 600),
    );
    expect(introEndOf(store, 'lost'), s(94));
    expect(introEndOf(store, 'other'), isNull);
  });

  test('unknown credits: the end can be marked in the first minutes', () {
    expect(introOffer(s(5), null), IntroOffer.none);
    expect(introOffer(s(60), null), IntroOffer.mark);
    expect(introOffer(s(11 * 60), null), IntroOffer.none);
  });

  test('known credits: skipped until their end, marked again after', () {
    expect(introOffer(s(1), s(90)), IntroOffer.none);
    expect(introOffer(s(30), s(90)), IntroOffer.skip);
    expect(introOffer(s(89), s(90)), IntroOffer.mark);
    expect(introOffer(s(120), s(90)), IntroOffer.mark);
  });
}
