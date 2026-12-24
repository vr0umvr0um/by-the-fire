import 'dart:io';

import 'package:btf_tracker/src/poster.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a poster missed without network is asked for again', (
    tester,
  ) async {
    var requests = 0;
    debugNetworkImageHttpClientProvider = () {
      requests++;
      throw const SocketException('offline');
    };
    try {
      await tester.pumpWidget(const MaterialApp(home: Poster('/a.jpg')));
      await tester.pump();
      expect(requests, 1);
      expect(find.byIcon(Icons.movie_outlined), findsOneWidget);

      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(requests, 2);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
      expect(requests, 2);
    } finally {
      debugNetworkImageHttpClientProvider = null;
    }
  });
}
