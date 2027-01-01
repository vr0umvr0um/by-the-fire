import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'src/data/providers.dart';
import 'src/platform/form_factor.dart';
import 'src/ui/focus_tile.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/keyboard_help.dart';
import 'src/ui/reminder_watcher.dart';
import 'src/ui/remote_focus.dart';
import 'src/ui/settings_screen.dart' show reduceMotionKey;
import 'src/ui/tv_screen.dart';
import 'src/ui/watch_link.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android plays with ExoPlayer: its APK carries no libmpv.
  if (Platform.isWindows) MediaKit.ensureInitialized();
  final formFactor = await detectFormFactor();
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  CrashLog.install(File('${dir.path}${Platform.pathSeparator}errors.log'));
  runApp(
    ProviderScope(
      overrides: [
        formFactorProvider.overrideWithValue(formFactor),
        dbPathProvider.overrideWithValue(
          '${dir.path}${Platform.pathSeparator}catalog.db',
        ),
      ],
      child: const ByTheFireTvApp(),
    ),
  );
}

/// Back to the previous screen (or closes the dialog in front).
class BackIntent extends Intent {
  const BackIntent();
}

/// Shows the keyboard shortcuts.
class HelpIntent extends Intent {
  const HelpIntent();
}

final _navigator = GlobalKey<NavigatorState>();

/// A screen comes at once (« Réduire les animations »).
class NoPageTransition extends PageTransitionsBuilder {
  const NoPageTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

class ByTheFireTvApp extends ConsumerWidget {
  const ByTheFireTvApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final tv = ref.watch(formFactorProvider).isTv;
    final reduceMotion = store.setting(reduceMotionKey) == 'true';
    // The part not seen yet stays quiet, the same everywhere.
    var theme = BtfTheme.dark().copyWith(
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        linearTrackColor: Colors.white24,
      ),
    );
    if (tv) {
      theme = theme.copyWith(
        textButtonTheme: TextButtonThemeData(style: focusRing),
        // Violet: on the rose of a full button, the border would not show.
        filledButtonTheme: FilledButtonThemeData(
          style: focusRing.copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? null
                  : BtfColors.violet,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.disabled) ? null : Colors.white,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(style: focusRing),
        iconButtonTheme: IconButtonThemeData(style: focusRing),
        chipTheme: theme.chipTheme.copyWith(
          side: WidgetStateBorderSide.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? focusSide
                : const BorderSide(color: BtfColors.dusk),
          ),
        ),
        // List lines, switches and menus: no border of their own.
        focusColor: BtfColors.rose.withValues(alpha: 0.35),
      );
    }
    return MaterialApp(
      title: 'By The Fire TV',
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        pageTransitionsTheme: PageTransitionsTheme(
          builders: {
            for (final MapEntry(:key, :value)
                in const PageTransitionsTheme().builders.entries)
              key: switch (reduceMotion ? const NoPageTransition() : value) {
                final t => tv ? InsetTransitions(t) : t,
              },
          },
        ),
      ),
      navigatorKey: _navigator,
      // The app speaks French: so do the texts Flutter writes itself
      // (tooltips, copy and paste menu, dialogs).
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        // The OK button of Android TV remotes activates the focused element.
        const SingleActivator(LogicalKeyboardKey.select):
            const ActivateIntent(),
        // Escape goes back on every screen, as Back does on a remote; it
        // still closes dialogs and menus first (they are routes too).
        const SingleActivator(LogicalKeyboardKey.escape): const BackIntent(),
        const SingleActivator(LogicalKeyboardKey.browserBack):
            const BackIntent(),
        // F1: the keys of the app.
        const SingleActivator(LogicalKeyboardKey.f1): const HelpIntent(),
      },
      actions: {
        ...WidgetsApp.defaultActions,
        BackIntent: _BackAction(),
        HelpIntent: CallbackAction<HelpIntent>(
          onInvoke: (_) {
            final context = _navigator.currentState?.overlay?.context;
            if (context != null) showKeyboardHelp(context);
            return null;
          },
        ),
      },
      // The mouse's back button too.
      builder: (context, child) => Listener(
        onPointerDown: (event) {
          if (event.buttons & kBackMouseButton != 0) {
            _navigator.currentState?.maybePop();
          }
        },
        // Up and down leave a text field for the field or button above or
        // below: with a remote there is no other way out. Placed here, they
        // come before Flutter's text shortcuts (which would keep the focus
        // in a one-line field); left and right still move the cursor.
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
              TraversalDirection.up,
              ignoreTextFields: false,
            ),
            SingleActivator(
              LogicalKeyboardKey.arrowDown,
            ): DirectionalFocusIntent(
              TraversalDirection.down,
              ignoreTextFields: false,
            ),
          },
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) => _onBackKey(event),
            child: MediaQuery(
              data:
                  (tv
                          ? tvMedia(
                              MediaQuery.of(context),
                              textSize: store.setting(textSizeKey),
                              margins: store.setting(marginsKey) == 'true',
                            )
                          : MediaQuery.of(context))
                      .copyWith(
                        disableAnimations:
                            reduceMotion ||
                            MediaQuery.disableAnimationsOf(context),
                      ),
              child: ReminderWatcher(
                navigator: _navigator,
                child: tv ? RevealFocus(child: child!) : child!,
              ),
            ),
          ),
        ),
      ),
      home: const HomeScreen(),
      // « Regarder » in the tracker app (Android link).
      onGenerateRoute: watchLinkRoute,
    );
  }
}

final _backKeys = {
  LogicalKeyboardKey.escape,
  LogicalKeyboardKey.browserBack,
  LogicalKeyboardKey.goBack,
};

/// The remote's Back, answered at once by the app rather than after a
/// round trip through Android (which felt slow on a TV box). The app owns
/// the whole press: let through, its release would reach Android once the
/// screen is closed, and Android, seeing the first screen, would leave the
/// app. On the first screen the app leaves itself.
///
/// Held down, Back repeats: each repeat would close one more screen. One
/// press, one screen (Escape too).
///
/// Reached only by the keys no screen took (the players answer Back
/// themselves).
KeyEventResult _onBackKey(KeyEvent event) {
  final key = event.logicalKey;
  if (!_backKeys.contains(key)) return KeyEventResult.ignored;
  if (event is KeyRepeatEvent) return KeyEventResult.handled;
  if (key != LogicalKeyboardKey.goBack) return KeyEventResult.ignored;
  if (event is KeyDownEvent) {
    final navigator = _navigator.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.maybePop();
    } else {
      leaveOnSecondBack(DateTime.now());
    }
  }
  return KeyEventResult.handled;
}

/// When Back was last pressed on the first screen.
DateTime? _firstBack;

/// On the first screen, a first Back only says how to leave: a second one
/// within two seconds leaves the app.
@visibleForTesting
void leaveOnSecondBack(DateTime now) {
  final first = _firstBack;
  if (first != null && now.difference(first) < const Duration(seconds: 2)) {
    _firstBack = null;
    SystemNavigator.pop();
    return;
  }
  _firstBack = now;
  final context = _navigator.currentContext;
  if (context == null) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text('Appuie encore sur Retour pour quitter'),
        duration: Duration(seconds: 2),
      ),
    );
}

/// Escape and the browser's Back close the screen or dialog in front; on
/// the first screen they do nothing.
class _BackAction extends Action<BackIntent> {
  @override
  bool isEnabled(BackIntent intent) =>
      _navigator.currentState?.canPop() ?? false;

  @override
  Object? invoke(BackIntent intent) => _navigator.currentState?.maybePop();
}
