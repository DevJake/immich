import 'dart:async';

import 'package:flutter/services.dart';

Future<void> restoreEdgeToEdge() async {
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
}
