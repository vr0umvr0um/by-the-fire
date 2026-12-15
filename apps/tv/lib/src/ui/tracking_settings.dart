import 'package:btf_tracker/btf_tracker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../platform/android_apps.dart';

/// Whether the episode reminders are the Tracker's: while it is installed
/// too, both apps would show each of them.
final remindersByTrackerProvider = FutureProvider<bool>(
  (ref) => trackerInstalled(),
);

/// Plans the episode reminders of this phone, unless the Tracker does.
Future<void> startReminders(WidgetRef ref) async {
  if (!ref.read(formFactorProvider).isMobile) return;
  final container = ProviderScope.containerOf(ref.context);
  if (await ref.read(remindersByTrackerProvider.future)) return;
  container.read(notificationSchedulerProvider);
}

/// Réglages: the tracker's own, on the phone and the PC.
class TrackingSettings extends ConsumerWidget {
  const TrackingSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final byTracker = ref.watch(remindersByTrackerProvider).value ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Suivi', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (ref.watch(formFactorProvider).isMobile)
          if (byTracker)
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Notifications de sortie'),
              subtitle: Text(
                'By The Fire Tracker s’en charge tant qu’elle est installée '
                'sur ce téléphone.',
              ),
            )
          else
            const NotifyTile(),
        const SpecialsTile(),
        const SizedBox(height: 32),
        const TransferTile(),
      ],
    );
  }
}
