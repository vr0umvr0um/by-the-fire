import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// The players' key handler covers the whole screen. Reachable with the
// arrows, it won over the next button of the bar: → from +10 s left the
// bar instead of reaching the tracks. It must skip traversal, as here.
void main() {
  testWidgets('→ goes from button to button in the player bar', (tester) async {
    final play = FocusNode(debugLabel: 'play');
    final fwd = FocusNode(debugLabel: 'fwd');
    final subs = FocusNode(debugLabel: 'subs');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Focus(
            autofocus: true,
            skipTraversal: true,
            onKeyEvent: (n, e) => KeyEventResult.ignored,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back),
                              onPressed: () {},
                            ),
                            const Expanded(child: Text('Titre')),
                          ],
                        ),
                        const Spacer(),
                        ExcludeFocus(
                          child: Slider(value: 0.5, onChanged: (_) {}),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              iconSize: 32,
                              icon: const Icon(Icons.replay_10),
                              onPressed: () {},
                            ),
                            IconButton(
                              focusNode: play,
                              iconSize: 48,
                              icon: const Icon(Icons.pause_circle),
                              onPressed: () {},
                            ),
                            IconButton(
                              iconSize: 32,
                              focusNode: fwd,
                              icon: const Icon(Icons.forward_10),
                              onPressed: () {},
                            ),
                            const SizedBox(width: 24),
                            IconButton(
                              focusNode: subs,
                              tooltip: 'Pistes audio et sous-titres',
                              icon: const Icon(Icons.subtitles_outlined),
                              onPressed: () {},
                            ),
                          ],
                        ),
                        const Center(child: Text('hint')),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    play.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(fwd.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(subs.hasPrimaryFocus, isTrue);
  });
}
