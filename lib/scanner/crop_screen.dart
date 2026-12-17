import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../tools/pdf_tools.dart' show jpegSize;
import 'image_processing.dart';

/// Ajustement manuel des 4 coins d'une page. Renvoie les nouveaux coins,
/// ou `null` si l'utilisateur annule.
class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.sourcePath,
    required this.corners,
  });

  final String sourcePath;
  final Corners corners;

  static Future<Corners?> show(
    BuildContext context, {
    required String sourcePath,
    required Corners corners,
  }) => Navigator.of(context).push<Corners>(
    MaterialPageRoute(
      builder: (_) => CropScreen(sourcePath: sourcePath, corners: corners),
    ),
  );

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late Corners _corners = [...widget.corners];
  Uint8List? _bytes;
  (int, int)? _size;
  int? _dragging;
  Offset? _finger;

  @override
  void initState() {
    super.initState();
    File(widget.sourcePath).readAsBytes().then((bytes) {
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _size = jpegSize(bytes);
      });
    });
  }

  Future<void> _auto() async {
    final bytes = _bytes;
    if (bytes == null) return;
    final detected = await compute(detectCorners, bytes);
    if (mounted) setState(() => _corners = detected);
  }

  void _full() => setState(
    () => _corners = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)],
  );

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes, size = _size;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Recadrer'),
        actions: [
          IconButton(
            tooltip: 'Valider',
            icon: const Icon(Icons.check),
            onPressed: () => Navigator.of(context).pop(_corners),
          ),
        ],
      ),
      body: bytes == null || size == null
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(24),
              child: LayoutBuilder(
                builder: (context, box) {
                  final rect = _fitRect(box.biggest, size);
                  return _buildEditor(bytes, rect);
                },
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            TextButton.icon(
              onPressed: _auto,
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('Auto'),
            ),
            TextButton.icon(
              onPressed: _full,
              icon: const Icon(Icons.fullscreen),
              label: const Text('Page entière'),
            ),
          ],
        ),
      ),
    );
  }

  /// Rectangle occupé par l'image affichée en `BoxFit.contain`.
  Rect _fitRect(Size box, (int, int) size) {
    final (w, h) = size;
    final scale = (box.width / w) < (box.height / h)
        ? box.width / w
        : box.height / h;
    final dw = w * scale, dh = h * scale;
    return Rect.fromLTWH((box.width - dw) / 2, (box.height - dh) / 2, dw, dh);
  }

  Widget _buildEditor(Uint8List bytes, Rect rect) {
    Offset toScreen(Pt c) =>
        Offset(rect.left + c.$1 * rect.width, rect.top + c.$2 * rect.height);
    final points = [for (final c in _corners) toScreen(c)];
    const handle = 44.0;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fromRect(
          rect: rect,
          child: Image.memory(
            bytes,
            fit: BoxFit.fill,
            cacheWidth: 1200,
            gaplessPlayback: true,
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _QuadPainter(points)),
          ),
        ),
        for (var i = 0; i < 4; i++)
          Positioned(
            left: points[i].dx - handle / 2,
            top: points[i].dy - handle / 2,
            width: handle,
            height: handle,
            child: GestureDetector(
              key: Key('corner_$i'),
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => setState(() {
                _dragging = i;
                _finger = points[i];
              }),
              onPanUpdate: (d) {
                final p = (_finger ?? points[i]) + d.delta;
                setState(() {
                  _finger = p;
                  _corners[i] = (
                    ((p.dx - rect.left) / rect.width).clamp(0.0, 1.0),
                    ((p.dy - rect.top) / rect.height).clamp(0.0, 1.0),
                  );
                });
              },
              onPanEnd: (_) => setState(() {
                _dragging = null;
                _finger = null;
              }),
              child: Center(
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.3),
                    border: Border.all(color: Colors.lightBlueAccent, width: 3),
                  ),
                ),
              ),
            ),
          ),
        if (_dragging != null)
          Positioned(
            left: points[_dragging!].dx - 50,
            top: points[_dragging!].dy - 140,
            child: RawMagnifier(
              size: const Size(100, 100),
              focalPointOffset: const Offset(0, 90),
              magnificationScale: 2,
              decoration: const MagnifierDecoration(
                shape: CircleBorder(
                  side: BorderSide(color: Colors.white, width: 2),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.points);

  final List<Offset> points;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addPolygon(points, true);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.lightBlueAccent.withValues(alpha: 0.15)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.lightBlueAccent
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.points != points;
}
