import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'work_card.dart';

/// An actor or a director, with their films and series; null offline or
/// without a TMDB key.
final personProvider = FutureProvider.family<TmdbPersonSheet?, int>((
  ref,
  id,
) async {
  try {
    return await withTmdb<TmdbPersonSheet?>(ref, (c) => c.person(id));
  } on Object {
    return null;
  }
});

/// The films and series of a person, the newest first.
class PersonScreen extends ConsumerStatefulWidget {
  const PersonScreen({super.key, required this.id, required this.name});

  final int id;
  final String name;

  @override
  ConsumerState<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends ConsumerState<PersonScreen> {
  /// Null: films and series.
  TmdbKind? _kind;
  bool _fullBio = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(personProvider(widget.id));
    final sheet = async.value;
    // Newest first; undated (announced) ones at the end.
    final credits =
        [
          for (final c in sheet?.credits ?? const <TmdbCredit>[])
            if (_kind == null || c.kind == _kind) c,
        ]..sort((a, b) {
          final da = a.work.released, db = b.work.released;
          return switch ((da, db)) {
            (final x?, final y?) => y.compareTo(x),
            (null, null) => 0,
            (null, _) => 1,
            (_, null) => -1,
          };
        });
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: sheet == null
          ? Center(
              child: async.isLoading
                  ? const CircularProgressIndicator()
                  : const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Impossible de lire cette fiche : vérifie ta '
                        'connexion et ta clé TMDB (Réglages).',
                        textAlign: TextAlign.center,
                      ),
                    ),
            )
          : CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _header(sheet)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final (kind, label) in const [
                          (null, 'Tout'),
                          (TmdbKind.movie, 'Films'),
                          (TmdbKind.tv, 'Séries'),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: _kind == kind,
                            onSelected: (_) => setState(() => _kind = kind),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 120,
                      mainAxisExtent:
                          120 * 1.5 +
                          48 * MediaQuery.textScalerOf(context).scale(1),
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: credits.length,
                    itemBuilder: (context, i) {
                      final c = credits[i];
                      return LayoutBuilder(
                        builder: (context, box) => WorkCard(
                          kind: c.kind,
                          work: c.work,
                          width: box.maxWidth,
                          subtitle: [
                            if (c.work.year != null) '${c.work.year}',
                            ?c.role,
                          ].join(' · '),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _header(TmdbPersonSheet sheet) {
    final person = sheet.person;
    final bio = sheet.biography;
    final birthday = DateTime.tryParse(sheet.birthday ?? '');
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 44,
                backgroundColor: BtfColors.dusk,
                foregroundImage: person.photoUrl == null
                    ? null
                    : NetworkImage(person.photoUrl!),
                child: const Icon(Icons.person, color: BtfColors.blush),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      person.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (birthday != null)
                      Text(
                        'Naissance : ${formatDay(birthday)}',
                        style: const TextStyle(color: BtfColors.blush),
                      ),
                    Text(
                      '${sheet.credits.length} films et séries',
                      style: const TextStyle(color: BtfColors.blush),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (bio != null) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: () => setState(() => _fullBio = !_fullBio),
              child: Text(
                bio,
                maxLines: _fullBio ? null : 4,
                overflow: _fullBio ? null : TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
