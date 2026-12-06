import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../data/reminders.dart';
import 'player_screen.dart';

/// Tells, wherever the user is in the app, that a programme they asked to
/// be reminded of is starting, and offers to watch it.
class ReminderWatcher extends ConsumerStatefulWidget {
  const ReminderWatcher({
    super.key,
    required this.navigator,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  ConsumerState<ReminderWatcher> createState() => _ReminderWatcherState();
}

class _ReminderWatcherState extends ConsumerState<ReminderWatcher> {
  bool _showing = false;

  void _check(DateTime now) {
    if (_showing || ref.read(remindersProvider).isEmpty) return;
    final due = ref.read(remindersProvider.notifier).takeDue(now);
    if (due.isNotEmpty) _show(due.first);
  }

  Future<void> _show(Reminder r) async {
    final context = widget.navigator.currentState?.overlay?.context;
    if (context == null) return;
    _showing = true;
    final watch = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.alarm, color: BtfColors.rose),
        title: Text(r.title),
        content: Text(
          '${r.start.isAfter(DateTime.now()) ? 'Commence' : 'A commencé'} '
          'à ${formatClock(r.start)} sur ${r.channel}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Plus tard'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Regarder'),
          ),
        ],
      ),
    );
    _showing = false;
    if (watch != true) return;
    final item = ref.read(catalogStoreProvider).item(r.itemId);
    final navigator = widget.navigator.currentState;
    if (item == null || navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PlayerScreen(playlist: LivePlaylist.of([item]), index: 0),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    // Reminders missed while the app was closed, if still worth it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _check(DateTime.now());
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(clockProvider, (_, now) => _check(now));
    return widget.child;
  }
}
