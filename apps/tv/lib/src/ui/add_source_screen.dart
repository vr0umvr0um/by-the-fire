import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../data/source_setup.dart';
import '../data/source_transfer.dart';
import 'source_transfer_screens.dart';

/// Adds an Xtream account or an M3U playlist (or changes [source]: new
/// address, login or password), checks it, then starts the import in the
/// background.
class AddSourceScreen extends ConsumerStatefulWidget {
  const AddSourceScreen({super.key, this.source, this.pending});

  /// The source to change, or null to add one.
  final CatalogSource? source;

  /// A source of another device to add here: same name, same server, and
  /// its favorites, progress and edits follow once added.
  final PendingSource? pending;

  @override
  ConsumerState<AddSourceScreen> createState() => _AddSourceScreenState();
}

class _AddSourceScreenState extends ConsumerState<AddSourceScreen> {
  SourceKind _kind = SourceKind.xtream;
  final _name = TextEditingController();
  final _server = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _showPassword = false;
  final _m3u = TextEditingController();
  final _guideUrl = TextEditingController();
  final _userAgent = TextEditingController();
  final _referer = TextEditingController();
  final _proxy = TextEditingController();
  bool _guideFull = false;
  bool _liveHls = false;
  bool _busy = false;

  /// Moves the guide of the source (null: the playlist's `tvg-shift`).
  int? _shiftHours;
  String? _error;

  CatalogSource? get _editing => widget.source;

  @override
  void initState() {
    super.initState();
    final pending = widget.pending;
    if (pending != null) {
      _kind = pending.kind;
      _name.text = pending.name;
      _server.text = pending.server ?? '';
    }
    final source = _editing;
    if (source == null) return;
    _kind = source.kind;
    _name.text = source.name;
    final store = ref.read(catalogStoreProvider);
    _liveHls = store.sourceLiveHls(source.id);
    _userAgent.text = store.sourceUserAgent(source.id) ?? '';
    _referer.text = store.sourceReferer(source.id) ?? '';
    _proxy.text = store.sourceProxy(source.id) ?? '';
    if (store.hasOwnGuideShift(source.id)) {
      _shiftHours = store.guideShift(source.id).inHours;
    }
    final secrets = ref.read(sourceSecretsProvider);
    secrets.guide(source.id).then((g) {
      if (!mounted) return;
      _guideUrl.text = g.url ?? '';
      setState(() => _guideFull = g.full);
    });
    if (source.kind == SourceKind.xtream) {
      secrets.xtream(source.id).then((c) {
        if (c == null || !mounted) return;
        _server.text = c.server.toString();
        _username.text = c.username;
        _password.text = c.password;
      });
    } else {
      secrets.m3uLocation(source.id).then((l) {
        if (l != null && mounted) _m3u.text = l;
      });
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _server,
      _username,
      _password,
      _m3u,
      _guideUrl,
      _userAgent,
      _referer,
      _proxy,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// « Selon la liste », with the offset the playlist gives if any.
  String _listShiftLabel(int sourceId) {
    final hours = ref.read(catalogStoreProvider).playlistGuideShift(sourceId);
    if (hours == null || hours == Duration.zero) return 'Selon la liste';
    final h = hours.inMinutes / 60;
    final text = h == h.roundToDouble() ? '${h.round()}' : '$h';
    return 'Selon la liste (${h > 0 ? '+' : ''}$text h)';
  }

  /// A pasted Xtream M3U link fills the three Xtream fields.
  void _onServerChanged(String text) {
    final credentials = XtreamCredentials.fromM3uLink(text);
    if (credentials == null) return;
    _server.text = credentials.server.toString();
    _username.text = credentials.username;
    _password.text = credentials.password;
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(sourceSetupProvider)
          .save(
            SourceDraft(
              kind: _kind,
              name: _name.text,
              uid: widget.pending?.uid,
              server: _server.text,
              username: _username.text,
              password: _password.text,
              m3u: _m3u.text,
              guideUrl: _guideUrl.text,
              guideFull: _guideFull,
              userAgent: _userAgent.text,
              referer: _referer.text,
              proxy: _proxy.text,
              liveHls: _liveHls,
            ),
            editing: _editing,
          );
      if (_editing case final source?) {
        ref
            .read(catalogStoreProvider)
            .setGuideShift(
              source.id,
              _shiftHours == null ? null : Duration(hours: _shiftHours!),
            );
        ref.read(guideRevisionProvider.notifier).bump();
      }
      if (mounted) Navigator.of(context).pop();
    } on SourceSetupException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _editing != null
              ? 'Modifier la source'
              : widget.pending != null
              ? 'Ajouter « ${widget.pending!.name} » ici'
              : 'Ajouter une source',
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (widget.pending != null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: Text(
                    'Cette source vient d’un autre appareil. Ses identifiants '
                    'n’y sont jamais envoyés : saisis-les ici.',
                  ),
                ),
              // Step 9: the phone sends it; nothing to type with the remote.
              if (_editing == null &&
                  !ref.watch(formFactorProvider).isMobile) ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_2),
                  label: const Text('Depuis mon téléphone'),
                  onPressed: () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute<void>(
                      builder: (_) => const ReceiveSourceScreen(),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Ou saisis-la ici :',
                  style: TextStyle(color: BtfColors.blush),
                ),
                const SizedBox(height: 16),
              ],
              if (_editing == null && widget.pending == null)
                SegmentedButton<SourceKind>(
                  segments: const [
                    ButtonSegment(
                      value: SourceKind.xtream,
                      label: Text('Xtream Codes'),
                    ),
                    ButtonSegment(value: SourceKind.m3u, label: Text('M3U')),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (s) => setState(() {
                    _kind = s.first;
                    _error = null; // It was about the other form.
                  }),
                ),
              const SizedBox(height: 24),
              _field(_name, 'Nom (facultatif)'),
              if (_kind == SourceKind.xtream) ...[
                _field(
                  _server,
                  'Serveur (ou lien M3U Xtream complet)',
                  hint: 'http://exemple.com:8080',
                  onChanged: _onServerChanged,
                  keyboard: TextInputType.url,
                ),
                _field(_username, 'Identifiant'),
                _field(_password, 'Mot de passe', obscure: true),
              ] else
                _field(
                  _m3u,
                  'Adresse ou chemin du fichier M3U',
                  hint: 'https://… ou C:\\…\\liste.m3u',
                  keyboard: TextInputType.url,
                ),
              const SizedBox(height: 8),
              Text(
                'Guide des programmes',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              if (_kind == SourceKind.xtream)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _guideFull,
                  onChanged: (v) => setState(() => _guideFull = v),
                  title: const Text('Guide complet du fournisseur'),
                  subtitle: const Text(
                    'Plusieurs jours de programmes pour toutes les chaînes, '
                    'lu en arrière-plan. Sinon, seuls les prochains '
                    'programmes sont demandés, chaîne par chaîne.',
                  ),
                ),
              _field(
                _guideUrl,
                'Adresse d’un guide XMLTV (facultatif)',
                hint: _kind == SourceKind.xtream
                    ? 'https://…/guide.xml.gz'
                    : 'Sinon, celle indiquée dans la liste M3U',
                keyboard: TextInputType.url,
              ),
              Text('Avancé', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              if (_kind == SourceKind.xtream)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _liveHls,
                  onChanged: (v) => setState(() => _liveHls = v),
                  title: const Text('Chaînes en HLS (m3u8)'),
                  subtitle: const Text(
                    'Si les chaînes ne démarrent pas ou coupent souvent en '
                    'MPEG-TS, le format habituel.',
                  ),
                ),
              _field(
                _userAgent,
                'User-Agent (facultatif)',
                hint:
                    'Si le fournisseur n’accepte qu’un lecteur, ex. VLC/3.0.20',
              ),
              _field(
                _referer,
                'Referer (facultatif)',
                keyboard: TextInputType.url,
              ),
              _field(
                _proxy,
                'Proxy HTTP (facultatif)',
                hint: 'adresse:port, ex. 192.168.1.20:8080',
                keyboard: TextInputType.url,
              ),
              // Kept per source: shown once the source exists.
              if (_editing case final source?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Décalage du guide'),
                  subtitle: const Text(
                    'Si les programmes sont en avance ou en retard sur les '
                    'chaînes.',
                  ),
                  trailing: DropdownButton<int?>(
                    value: _shiftHours,
                    items: [
                      DropdownMenuItem(child: Text(_listShiftLabel(source.id))),
                      for (var h = -12; h <= 12; h++)
                        DropdownMenuItem(
                          value: h,
                          child: Text(
                            h == 0 ? 'Aucun' : '${h > 0 ? '+' : ''}$h h',
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _shiftHours = v),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          _editing == null
                              ? 'Vérifier et ajouter'
                              : 'Vérifier et enregistrer',
                        ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Les identifiants restent sur cet appareil, dans le coffre '
                'sécurisé du système.',
                style: TextStyle(color: BtfColors.blush, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool obscure = false,
    ValueChanged<String>? onChanged,
    TextInputType? keyboard,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        obscureText: obscure && !_showPassword,
        onChanged: onChanged,
        keyboardType: keyboard,
        autocorrect: false,
        enableSuggestions: !obscure,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          // Typed with a remote, a password needs checking.
          suffixIcon: obscure
              ? IconButton(
                  tooltip: _showPassword
                      ? 'Masquer le mot de passe'
                      : 'Afficher le mot de passe',
                  icon: Icon(
                    _showPassword ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                )
              : null,
        ),
      ),
    );
  }
}
