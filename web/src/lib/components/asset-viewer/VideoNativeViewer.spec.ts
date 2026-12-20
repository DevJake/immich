import VideoNativeViewer from '#lib/components/asset-viewer/VideoNativeViewer.svelte';
import { factory } from '#test/unit/factories.ts';
import { test } from '#test/unit/fixtures.ts';
import { expect, vi } from 'vitest';
import { render } from 'vitest-browser-svelte';

const renderMotion = async () => {
  const asset = factory.asset({ livePhotoVideoId: 'motion-part' });
  await render(VideoNativeViewer, {
    asset,
    assetId: 'motion-part',
    cacheKey: null,
    loopVideo: true,
    playOriginalVideo: false,
    playWithSound: true,
  });
  await vi.waitFor(() => expect(document.querySelector('video')).not.toBeNull());
  return document.querySelector('video')!;
};

test('plays the motion photo with sound once the user turns motion on', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue();

  const video = await renderMotion();

  await vi.waitFor(() => expect(play).toHaveBeenCalled());
  expect(video.muted).toBe(false);
});

test('falls back to muted motion playback when the browser refuses sound', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockImplementation(function (this: HTMLMediaElement) {
    return this.muted ? Promise.resolve() : Promise.reject(new DOMException('blocked', 'NotAllowedError'));
  });

  const video = await renderMotion();

  await vi.waitFor(() => expect(play).toHaveBeenCalledTimes(2));
  expect(video.muted).toBe(true);
});
