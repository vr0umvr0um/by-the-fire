import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';

/// Adds an Xtream account or an M3U playlist (or changes [source]: new
/// address, login or password), checks it, then starts the import in the
/// background.
class AddSourceScreen extends ConsumerStatefulWidget {
  const AddSourceScreen({super.key, this.source});

  /// The source to change, or null to add one.
  final CatalogSource? source;

  @override
  ConsumerState<AddSourceScreen> createState() => _AddSourceScreenState();
}

class _AddSourceScreenState extends ConsumerState<AddSourceScreen> {
  SourceKind _kind = SourceKind.xtream;
  final _name = TextEditingController();
  final _server = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _m3u = TextEditingController();
  bool _busy = false;
  String? _error;

  CatalogSource? get _editing => widget.source;

  @override
  void initState() {
    super.initState();
    final source = _editing;
    if (source == null) return;
    _kind = source.kind;
    _name.text = source.name;
    final secrets = ref.read(sourceSecretsProvider);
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
    for (final c in [_name, _server, _username, _password, _m3u]) {
      c.dispose();
    }
    super.dispose();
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
      final secrets = ref.read(sourceSecretsProvider);
      final int id;
      if (_kind == SourceKind.xtream) {
        final credentials = XtreamCredentials(
          server: _server.text,
          username: _username.text.trim(),
          password: _password.text,
        );
        if (credentials.username.isEmpty || credentials.password.isEmpty) {
          throw const _FormError('Identifiant et mot de passe requis.');
        }
        final client = XtreamClient(credentials, retries: 1);
        try {
          await client.accountInfo();
        } on XtreamException catch (e) {
          throw _FormError(
            e.isAuthError
                ? 'Identifiant ou mot de passe refusé par le serveur.'
                : 'Le serveur répond mal : ${e.message}',
          );
        } on Exception {
          throw const _FormError('Serveur injoignable. Vérifie l’adresse.');
        } finally {
          client.close();
        }
        id = _save(
          SourceKind.xtream,
          _nameOr(credentials.server.host),
          credentials.server.toString(),
        );
        await secrets.saveXtream(id, credentials);
      } else {
        final location = _m3u.text.trim();
        if (location.isEmpty) {
          throw const _FormError('Adresse ou fichier M3U requis.');
        }
        final uri = Uri.tryParse(location);
        final remote = uri != null && uri.hasScheme && uri.host.isNotEmpty;
        id = _save(
          SourceKind.m3u,
          _nameOr(remote ? uri.host : location.split(RegExp(r'[/\\]')).last),
          // The link may hold a password: only the host goes to the catalog.
          remote ? '${uri.scheme}://${uri.host}' : 'fichier local',
        );
        await secrets.saveM3u(id, location);
      }
      ref.invalidate(xtreamCredentialsProvider(id));
      ref.read(catalogRevisionProvider.notifier).bump();
      ref.read(activeSourceProvider.notifier).select(id);
      ref.read(importControllerProvider.notifier).refresh(id);
      if (mounted) Navigator.of(context).pop();
    } on _FormError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Adds the source, or updates the one being changed. Returns its id.
  int _save(SourceKind kind, String name, String url) {
    final store = ref.read(catalogStoreProvider);
    final source = _editing;
    if (source == null) {
      return store.addSource(kind: kind, name: name, url: url);
    }
    store.updateSource(source.id, name: name, url: url);
    return source.id;
  }

  String _nameOr(String fallback) {
    final name = _name.text.trim();
    return name.isEmpty ? fallback : name;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _editing == null ? 'Ajouter une source' : 'Modifier la source',
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (_editing == null)
                SegmentedButton<SourceKind>(
                  segments: const [
                    ButtonSegment(
                      value: SourceKind.xtream,
                      label: Text('Xtream Codes'),
                    ),
                    ButtonSegment(value: SourceKind.m3u, label: Text('M3U')),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (s) => setState(() => _kind = s.first),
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
        obscureText: obscure,
        onChanged: onChanged,
        keyboardType: keyboard,
        autocorrect: false,
        enableSuggestions: !obscure,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

class _FormError implements Exception {
  const _FormError(this.message);
  final String message;
}
