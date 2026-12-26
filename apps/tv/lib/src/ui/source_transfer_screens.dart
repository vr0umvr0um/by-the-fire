import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../data/source_setup.dart';
import '../data/source_transfer.dart';

/// Starting a receiver: replaced in the tests (no network there).
final sourceReceiverStarterProvider =
    Provider<Future<SourceReceiver> Function()>((ref) => SourceReceiver.start);

/// On the TV (or the PC): « Depuis mon téléphone ». A QR code with the
/// address, a one-time code and a key; the phone sends the source, which
/// is checked and added here. Listens only while this screen is shown.
class ReceiveSourceScreen extends ConsumerStatefulWidget {
  const ReceiveSourceScreen({super.key});

  @override
  ConsumerState<ReceiveSourceScreen> createState() =>
      _ReceiveSourceScreenState();
}

class _ReceiveSourceScreenState extends ConsumerState<ReceiveSourceScreen> {
  SourceReceiver? _receiver;
  String? _checking;
  String? _error;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void dispose() {
    _receiver?.close();
    super.dispose();
  }

  Future<void> _listen() async {
    await _receiver?.close();
    setState(() {
      _receiver = null;
      _checking = null;
    });
    final SourceReceiver receiver;
    try {
      receiver = await ref.read(sourceReceiverStarterProvider)();
    } on TransferException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    } on Object {
      if (mounted) {
        setState(() => _error = 'L’écoute n’a pas pu démarrer. Réessaie.');
      }
      return;
    }
    if (!mounted) {
      await receiver.close();
      return;
    }
    setState(() {
      _receiver = receiver;
      _error = null;
    });
    final SourceDraft draft;
    try {
      draft = await receiver.received;
    } on TransferException catch (e) {
      if (mounted && identical(_receiver, receiver)) {
        setState(() => _error = e.message);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _checking = draft.name.isEmpty ? 'la source' : draft.name);
    try {
      await ref.read(sourceSetupProvider).save(draft);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('« $_checking » ajoutée : import en cours.')),
      );
      Navigator.of(context).popUntil((r) => r.isFirst);
    } on SourceSetupException catch (e) {
      if (mounted) {
        setState(() {
          _checking = null;
          _error = '${e.message} Corrige-la sur le téléphone, puis renvoie-la.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = _receiver?.offer;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Depuis mon téléphone')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_checking != null) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('Vérification de « $_checking »…'),
                ] else if (offer != null) ...[
                  Container(
                    color: Colors.white,
                    child: QrImageView(
                      data: offer.toUri(),
                      size: 260,
                      backgroundColor: Colors.white,
                      semanticsLabel: 'QR code à scanner',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Sur ton téléphone, dans By The Fire TV : Réglages, '
                    'touche « Envoyer » sur une source, puis scanne ce code.',
                    textAlign: TextAlign.center,
                    style: text.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Les deux appareils doivent être sur le même Wi-Fi. '
                    'L’envoi est chiffré avec une clé qui n’existe que dans '
                    'ce code ; rien ne passe par Internet. Une seule source '
                    'est acceptée, puis l’écoute s’arrête.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                ] else if (_error == null)
                  const CircularProgressIndicator(),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: BtfColors.error),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    autofocus: true,
                    onPressed: _listen,
                    child: const Text('Nouveau QR code'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// On the phone: « Envoyer » on a source. Scans the QR code of the other
/// device and sends it the source, encrypted.
class SendSourceScreen extends ConsumerStatefulWidget {
  const SendSourceScreen({super.key, required this.source});

  final CatalogSource source;

  @override
  ConsumerState<SendSourceScreen> createState() => _SendSourceScreenState();
}

class _SendSourceScreenState extends ConsumerState<SendSourceScreen> {
  final _scanner = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_sending || _sent) return;
    TransferOffer? offer;
    for (final b in capture.barcodes) {
      offer ??= TransferOffer.parse(b.rawValue ?? '');
    }
    if (offer == null) {
      setState(() => _error = 'Ce n’est pas un QR code de By The Fire.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final draft = await ref.read(sourceSetupProvider).draftOf(widget.source);
      if (draft == null) {
        throw const TransferException(
          'Les identifiants de cette source ne sont pas sur ce téléphone.',
        );
      }
      await sendSource(offer, draft);
      await _scanner.stop();
      if (mounted) setState(() => _sent = true);
    } on TransferException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Envoyer « ${widget.source.name} »')),
    body: _sent
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.check_circle,
                    size: 56,
                    color: BtfColors.rose,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Source envoyée. L’autre appareil la vérifie et lance '
                    'l’import.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Terminé'),
                  ),
                ],
              ),
            ),
          )
        : Column(
            children: [
              Expanded(
                child: MobileScanner(
                  controller: _scanner,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'La caméra n’est pas accessible : autorise-la dans '
                        'les réglages d’Android.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: _sending
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 12),
                          Text('Envoi chiffré…'),
                        ],
                      )
                    : Text(
                        _error ??
                            'Vise le QR code affiché par la TV ou le PC '
                                '(« Ajouter une source » › « Depuis mon '
                                'téléphone »).',
                        textAlign: TextAlign.center,
                        style: _error == null
                            ? null
                            : const TextStyle(color: BtfColors.error),
                      ),
              ),
            ],
          ),
  );
}
