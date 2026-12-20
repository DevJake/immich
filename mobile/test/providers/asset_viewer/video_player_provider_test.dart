import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:native_video_player/native_video_player.dart';

class _FakePlayer extends Fake implements NativeVideoPlayerController {
  double volume = 1;
  double? volumeAtPlay;

  @override
  Future<void> setVolume(double volume) async => this.volume = volume;

  @override
  Future<void> play() async => volumeAtPlay = volume;
}

void main() {
  late _FakePlayer player;
  late VideoPlayerNotifier notifier;

  setUp(() {
    player = _FakePlayer();
    notifier = VideoPlayerNotifier()..attachController(player);
  });

  test('starts motion playback with sound after the player reset its volume on ready', () async {
    await notifier.setVolume(1);
    player.volume = 0;

    await notifier.play();

    expect(player.volumeAtPlay, greaterThan(0));
  });

  test('keeps a volume the viewer chose when playback starts', () async {
    await notifier.setVolume(0.25);

    await notifier.play();

    expect(player.volumeAtPlay, 0.25);
  });
}
