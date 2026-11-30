import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_asr_service.dart';

/// Preferencias de ejecución de IA (local en el teléfono vs servidor remoto).
class AiSettings extends ChangeNotifier {
  static const _kUseLocalAsr = 'mednexo.ai.use_local_asr';
  static const _kLocalModel = 'mednexo.ai.local_whisper_model';
  static const _kShowOriginalsDefault = 'mednexo.ai.show_originals_default';

  bool _useLocalAsr = false;
  LocalWhisperModel _localModel = LocalWhisperModel.small;
  bool _showOriginalsByDefault = true;

  bool get useLocalAsr => _useLocalAsr;
  LocalWhisperModel get localModel => _localModel;
  bool get showOriginalsByDefault => _showOriginalsByDefault;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _useLocalAsr = prefs.getBool(_kUseLocalAsr) ?? false;
    _localModel = LocalWhisperModel.fromId(prefs.getString(_kLocalModel));
    _showOriginalsByDefault = prefs.getBool(_kShowOriginalsDefault) ?? true;
    notifyListeners();
  }

  Future<void> setUseLocalAsr(bool value) async {
    _useLocalAsr = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kUseLocalAsr, value);
    notifyListeners();
  }

  Future<void> setLocalModel(LocalWhisperModel model) async {
    _localModel = model;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLocalModel, model.id);
    notifyListeners();
  }

  Future<void> setShowOriginalsByDefault(bool value) async {
    _showOriginalsByDefault = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kShowOriginalsDefault, value);
    notifyListeners();
  }
}

