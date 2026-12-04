import 'package:flutter/material.dart';

import 'audio_capture_tab.dart';
import 'capture_mode.dart';
import 'image_capture_tab.dart';

/// Pantalla modular de captura asistida (Imagen/OCR y Audio/ASR).
class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    this.initialMode = CaptureMode.image,
    this.appBar,
    required this.onOpenAiSettings,
    this.onReviewImage,
  });

  final CaptureMode initialMode;
  final PreferredSizeWidget? appBar;
  final VoidCallback onOpenAiSettings;
  final ImageReviewCallback? onReviewImage;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialMode.index;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.appBar ??
          AppBar(
            title: const Text('Captura asistida'),
            actions: [
              IconButton(
                tooltip: 'Configuración de IA',
                icon: const Icon(Icons.tune),
                onPressed: widget.onOpenAiSettings,
              ),
            ],
          ),
      body: IndexedStack(
        index: _index,
        children: [
          ImageCaptureTab(onReviewImage: widget.onReviewImage),
          AudioCaptureTab(onOpenSettings: widget.onOpenAiSettings),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.image_outlined),
            selectedIcon: Icon(Icons.image),
            label: 'Imagen',
          ),
          NavigationDestination(
            icon: Icon(Icons.mic_none),
            selectedIcon: Icon(Icons.mic),
            label: 'Audio',
          ),
        ],
      ),
    );
  }
}
