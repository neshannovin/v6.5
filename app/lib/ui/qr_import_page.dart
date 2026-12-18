import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Camera is requested only after the person explicitly chooses Scan QR.
class QrImportPage extends StatefulWidget {
  const QrImportPage({super.key, required this.title});
  final String title;
  @override
  State<QrImportPage> createState() => _QrImportPageState();
}
class _QrImportPageState extends State<QrImportPage> {
  final _camera = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  bool _handled = false;
  @override
  void dispose() { _camera.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title), actions: [
      IconButton(tooltip: 'Flash', icon: const Icon(Icons.flashlight_on_rounded),
        onPressed: () => _camera.toggleTorch()),
    ]),
    body: Stack(children: [
      MobileScanner(controller: _camera, onDetect: (capture) {
        if (_handled) return;
        for (final barcode in capture.barcodes) {
          final text = barcode.rawValue;
          if (text != null && text.trim().isNotEmpty) {
            _handled = true;
            Navigator.of(context).pop(text);
            break;
          }
        }
      }),
      Center(child: IgnorePointer(child: Container(
        width: 260, height: 260,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white70, width: 2)),
      ))),
    ]),
  );
}
