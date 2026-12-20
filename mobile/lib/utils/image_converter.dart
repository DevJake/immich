import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';

Future<Uint8List> imageToUint8List(Image image) async {
  final Completer<Uint8List> completer = Completer();
  image.image
      .resolve(ImageConfiguration.empty)
      .addListener(
        ImageStreamListener((ImageInfo info, bool _) {
          unawaited(
            info.image.toByteData(format: ImageByteFormat.png).then((byteData) {
              if (byteData != null) {
                completer.complete(byteData.buffer.asUint8List());
              } else {
                completer.completeError('Failed to convert image to bytes');
              }
            }),
          );
        }, onError: (exception, stackTrace) => completer.completeError(exception)),
      );
  return completer.future;
}
