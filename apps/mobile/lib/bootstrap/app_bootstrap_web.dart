import 'package:flutter/widgets.dart';

import '../web/web_shell.dart';

/// Bootstrap de PWA/Flutter Web.
///
/// La PWA no ejecuta IA local ni SQLCipher. Esta primera slice de #248 deja un
/// shell mínimo que compila sin arrastrar Drift, ML Kit, `sherpa_onnx` ni
/// `dart:io`. La UI compartida y la nube ZK llegan en #249/#250/#251/#253.
Widget buildMedNexoApp() => const MedNexoWebShell();
