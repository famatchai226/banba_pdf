import 'dart:io';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'scan_session.dart';

/// Prise de vue des pages. Chaque photo est ajoutée à [session] ;
/// « Terminer » revient à l'écran de révision.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, required this.session});

  final ScanSession session;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  String? _error;
  bool _taking = false;
  FlashMode _flash = FlashMode.off;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.addListener(_onSession);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.session.removeListener(_onSession);
    _controller?.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // La caméra doit être libérée quand l'appli passe en arrière-plan.
    if (state == AppLifecycleState.inactive) {
      final c = _controller;
      _controller = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      _start();
    }
  }

  Future<void> _start() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() => _error = 'Aucune caméra trouvée.');
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.max,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      await controller.setFlashMode(_flash);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _error = null;
      });
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.code.contains('Access')
            ? 'Accès à la caméra refusé.\n'
                  'Autorisez-le dans les réglages Android de Banba PDF.'
            : 'Caméra indisponible : ${e.description ?? e.code}',
      );
    }
  }

  Future<void> _take() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _taking) return;
    setState(() => _taking = true);
    try {
      final shot = await c.takePicture();
      final bytes = await shot.readAsBytes();
      File(shot.path).delete().ignore();
      widget.session.addPhoto(bytes).then(
        (_) {},
        onError: (Object e) => _showError('Photo illisible : $e'),
      );
    } on CameraException catch (e) {
      _showError('Échec de la photo : ${e.description ?? e.code}');
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  Future<void> _gallery() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
    );
    for (final f in files) {
      if (f.path == null) continue;
      final bytes = await File(f.path!).readAsBytes();
      widget.session.addPhoto(bytes).then(
        (_) {},
        onError: (Object e) => _showError('Image illisible : ${f.name}'),
      );
    }
  }

  Future<void> _toggleFlash() async {
    final next = _flash == FlashMode.off ? FlashMode.torch : FlashMode.off;
    try {
      await _controller?.setFlashMode(next);
      setState(() => _flash = next);
    } on CameraException {
      _showError('Flash indisponible');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final count = session.pages.length + session.pending;
    final c = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scanner'),
        actions: [
          IconButton(
            tooltip: _flash == FlashMode.off ? 'Allumer la lampe' : 'Éteindre',
            icon: Icon(
              _flash == FlashMode.off ? Icons.flash_off : Icons.flash_on,
            ),
            onPressed: c == null ? null : _toggleFlash,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    )
                  : c == null || !c.value.isInitialized
                  ? const CircularProgressIndicator()
                  : CameraPreview(c),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'Importer depuis la galerie',
                    iconSize: 32,
                    color: Colors.white,
                    icon: const Icon(Icons.photo_library_outlined),
                    onPressed: _gallery,
                  ),
                  GestureDetector(
                    onTap: _take,
                    child: Container(
                      key: const Key('shutter'),
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 4),
                        color: _taking ? Colors.white54 : Colors.white24,
                      ),
                    ),
                  ),
                  Badge(
                    isLabelVisible: count > 0,
                    label: Text('$count'),
                    child: FilledButton(
                      onPressed: count > 0
                          ? () => Navigator.of(context).pop()
                          : null,
                      child: const Text('Terminer'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
