import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'sync_controller.dart';

/// A small cloud saying how the synchronisation is doing: running, done
/// (and when), or in trouble. Nothing when it is not set up. A tap
/// synchronises now.
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key, this.size = 22});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncControllerProvider);
    if (!status.available || !status.connected) return const SizedBox.shrink();
    final (icon, color, tip) = syncIndicatorLook(status);
    return IconButton(
      tooltip: tip,
      onPressed: status.running
          ? null
          : ref.read(syncControllerProvider.notifier).sync,
      icon: status.running
          ? SizedBox.square(
              dimension: size * 0.8,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: size, color: color),
    );
  }
}

/// Icon, colour and words of the indicator for [status].
(IconData, Color?, String) syncIndicatorLook(SyncStatus status) {
  if (status.running) {
    return (Icons.cloud_sync, null, 'Synchronisation en cours…');
  }
  if (status.error case final e?) {
    return (Icons.cloud_off, Colors.redAccent, 'Synchronisation : $e');
  }
  if (status.last case final last?) {
    return (
      Icons.cloud_done_outlined,
      BtfColors.blush,
      'Synchronisé à ${formatClock(last)}. Toucher pour synchroniser.',
    );
  }
  return (Icons.cloud_queue, BtfColors.blush, 'Pas encore synchronisé.');
}
