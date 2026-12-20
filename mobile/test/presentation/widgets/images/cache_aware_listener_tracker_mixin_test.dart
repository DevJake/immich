import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/presentation/widgets/images/cache_aware_listener_tracker.mixin.dart';

class TestImageCompleter extends ImageStreamCompleter with CacheAwareListenerTrackerMixin {
  bool wasCancelled = false;

  TestImageCompleter({required bool hadInitialImage}) {
    setupListenerTracking(
      hadInitialImage: hadInitialImage,
      onLastListenerRemoved: () {
        wasCancelled = true;
      },
    );
  }

  @override
  void setImage(ImageInfo image) {
    super.setImage(image);
  }
}

void main() {
  late ImageCache cache;
  late ImageStreamListener uiListener;

  setUp(() {
    cache = ImageCache();
    uiListener = ImageStreamListener((_, _) {});
  });

  group('CacheAwareListenerTrackerMixin with Real ImageCache', () {
    testWidgets('cancels fetch when UI detaches before completion', (WidgetTester tester) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();

      final stream = cache.putIfAbsent(key, () => completer)!;

      stream.addListener(uiListener);
      expect(completer.wasCancelled, isFalse);

      await tester.pump(const Duration(milliseconds: 150));

      stream.removeListener(uiListener);

      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('survives cache eviction while UI listener is still attached', (WidgetTester tester) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();

      final stream = cache.putIfAbsent(key, () => completer)!;
      stream.addListener(uiListener);

      cache.clear();

      expect(completer.wasCancelled, isFalse);

      stream.removeListener(uiListener);
      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('survives synchronous cache detach during putIfAbsent with initialImage', (WidgetTester tester) async {
      final completer = TestImageCompleter(hadInitialImage: true);
      final key = Object();

      late ui.Image dummyImage;
      await tester.runAsync(() async {
        dummyImage = await createTestImage(width: 1, height: 1);
      });

      final initialImageInfo = ImageInfo(image: dummyImage);

      final stream = cache.putIfAbsent(key, () {
        completer.setImage(initialImageInfo);
        return completer;
      })!;

      expect(completer.wasCancelled, isFalse);

      stream.addListener(uiListener);
      expect(completer.wasCancelled, isFalse);

      stream.removeListener(uiListener);
      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('fires cleanup on full abandonment even after successful fetch', (WidgetTester tester) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();

      final stream = cache.putIfAbsent(key, () => completer)!;
      stream.addListener(uiListener);

      await tester.pump(const Duration(milliseconds: 100));

      late ui.Image dummyImage;
      await tester.runAsync(() async {
        dummyImage = await createTestImage(width: 1, height: 1);
      });

      completer.setImage(ImageInfo(image: dummyImage));

      stream.removeListener(uiListener);

      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('Multiple UI listeners — only all detached, should cancel', (WidgetTester tester) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();

      final stream = cache.putIfAbsent(key, () => completer)!;

      final uiListener2 = ImageStreamListener((_, _) {});
      stream.addListener(uiListener);
      stream.addListener(uiListener2);

      stream.removeListener(uiListener);
      expect(completer.wasCancelled, isFalse);

      stream.removeListener(uiListener2);
      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('Listener misidentification: new listener after cache eviction is not treated as cache', (
      WidgetTester tester,
    ) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();

      final stream = cache.putIfAbsent(key, () => completer)!;

      stream.addListener(uiListener);

      cache.clear();
      expect(completer.wasCancelled, isFalse);

      final uiListener2 = ImageStreamListener((_, _) {});
      stream.addListener(uiListener2);

      stream.removeListener(uiListener);
      expect(completer.wasCancelled, isFalse);

      stream.removeListener(uiListener2);
      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('No UI listener ever attaches (cache-only) — cache detaches should cancel', (
      WidgetTester tester,
    ) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();

      cache.putIfAbsent(key, () => completer);

      cache.clear();
      expect(completer.wasCancelled, isTrue);
    });

    testWidgets('removing the same listener twice does not cancel while the UI still listens', (tester) async {
      final completer = TestImageCompleter(hadInitialImage: false);
      final key = Object();
      final otherListener = ImageStreamListener((_, _) {});

      final stream = cache.putIfAbsent(key, () => completer)!;
      stream.addListener(uiListener);
      stream.addListener(otherListener);

      stream.removeListener(otherListener);
      stream.removeListener(otherListener);
      expect(completer.wasCancelled, isFalse);

      stream.removeListener(uiListener);
      expect(completer.wasCancelled, isTrue);
    });
  });
}
