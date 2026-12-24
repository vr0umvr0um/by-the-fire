import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'poster.dart';
import 'work_screen.dart';

/// A work as a poster with its title: opens its sheet; held down, puts it
/// in « À voir ». A mark says when it is already in the library.
class WorkCard extends ConsumerWidget {
  const WorkCard({
    super.key,
    required this.kind,
    required this.work,
    this.subtitle,
    this.width = 110,
    this.onHide,
  });

  final TmdbKind kind;
  final TmdbCandidate work;

  /// Under the title: a role, a year…
  final String? subtitle;
  final double width;

  /// « Pas intéressé »: offered in the menu when given.
  final VoidCallback? onHide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final kept = store.libraryEntry(kind, work.id);
    final seen =
        kind == TmdbKind.movie &&
        (store.watchState(WatchTarget.movie(work.id)) ?? false);
    final line = subtitle ?? (work.year == null ? null : '${work.year}');
    return SizedBox(
      width: width,
      child: MoreActions(
        onActions: () => _menu(context, ref, kept != null),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WorkScreen(
                kind: kind,
                id: work.id,
                title: work.title,
                candidate: work,
              ),
            ),
          ),
          onLongPress: () => _menu(context, ref, kept != null),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Poster(work.poster, width: width),
                  if (kept != null || seen)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: CircleAvatar(
                        radius: 12,
                        backgroundColor: BtfColors.violet,
                        child: Icon(
                          seen ? Icons.check : Icons.bookmark,
                          size: 14,
                          color: Colors.white,
                          semanticLabel: seen ? 'Vu' : 'Dans ta liste',
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                work.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, height: 1.2),
              ),
              if (line != null)
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: BtfColors.blush),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, bool kept) =>
      showModalBottomSheet<void>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(work.title)),
              ListTile(
                leading: const Icon(Icons.star_border),
                title: const Text('Noter'),
                onTap: () {
                  Navigator.pop(sheet);
                  rateWork(context, ref, kind, work.id);
                },
              ),
              if (!kept)
                ListTile(
                  leading: const Icon(Icons.bookmark_add_outlined),
                  title: const Text('Ajouter à ma liste'),
                  onTap: () {
                    Navigator.pop(sheet);
                    ref
                        .read(trackerProvider)
                        .put(
                          kind,
                          work.id,
                          status: LibraryStatus.watchlist,
                          title: work.title,
                          originalTitle: work.originalTitle,
                          year: work.year,
                          poster: work.poster,
                        );
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text('« ${work.title} » est dans ta liste.'),
                        ),
                      );
                  },
                ),
              if (onHide != null)
                ListTile(
                  leading: const Icon(Icons.visibility_off_outlined),
                  title: const Text('Pas intéressé'),
                  onTap: () {
                    Navigator.pop(sheet);
                    onHide!();
                  },
                ),
            ],
          ),
        ),
      );
}

/// A titled row of posters, scrolled sideways.
class WorkRow extends StatelessWidget {
  const WorkRow({
    super.key,
    required this.title,
    required this.kind,
    required this.works,
    this.onHide,
  });

  final String title;
  final TmdbKind kind;
  final List<TmdbCandidate> works;
  final void Function(TmdbCandidate work)? onHide;

  @override
  Widget build(BuildContext context) {
    if (works.isEmpty) return const SizedBox.shrink();
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: BtfColors.rose),
          ),
        ),
        SizedBox(
          height: 110 * 1.5 + 44 * scale,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: works.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) => WorkCard(
              kind: kind,
              work: works[i],
              onHide: onHide == null ? null : () => onHide!(works[i]),
            ),
          ),
        ),
      ],
    );
  }
}

/// Right click, or the menu key (Shift+F10) on the focused tile: the same
/// actions as a long press, for a mouse and a keyboard (computer).
class MoreActions extends StatelessWidget {
  const MoreActions({super.key, required this.onActions, required this.child});

  final VoidCallback? onActions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final on = onActions;
    if (on == null) return child;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.contextMenu): on,
        const SingleActivator(LogicalKeyboardKey.f10, shift: true): on,
      },
      // Otherwise announced as a button without a name, doing nothing.
      child: GestureDetector(
        excludeFromSemantics: true,
        onSecondaryTap: on,
        child: child,
      ),
    );
  }
}
