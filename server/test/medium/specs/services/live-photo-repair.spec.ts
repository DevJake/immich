import { Kysely } from 'kysely';
import { randomBytes } from 'node:crypto';
import { AssetMediaStatus } from 'src/dtos/asset-media-response.dto.js';
import { AssetType, AssetVisibility } from 'src/enum.js';
import { AccessRepository } from 'src/repositories/access.repository.js';
import { AlbumRepository } from 'src/repositories/album.repository.js';
import { AssetRepository } from 'src/repositories/asset.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { JobRepository } from 'src/repositories/job.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { SharedLinkRepository } from 'src/repositories/shared-link.repository.js';
import { StorageRepository } from 'src/repositories/storage.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { AssetMediaService } from 'src/services/asset-media.service.js';
import { mediumFactory, newMediumService } from 'test/medium.factory.js';
import { factory } from 'test/small.factory.js';
import { getKyselyDB } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

const setup = async () => {
  const { sut, ctx } = newMediumService(AssetMediaService, {
    database: defaultDatabase,
    real: [AccessRepository, AlbumRepository, AssetRepository, SharedLinkRepository, UserRepository],
    mock: [EventRepository, LoggingRepository, JobRepository, StorageRepository],
  });
  ctx.getMock(StorageRepository).utimes.mockResolvedValue();
  ctx.getMock(EventRepository).emit.mockResolvedValue();
  ctx.getMock(JobRepository).queue.mockResolvedValue();
  const { user } = await ctx.newUser();
  const auth = factory.auth({ user: { id: user.id, isAdmin: false }, session: { hasElevatedPermission: false } });

  const upload = (
    originalPath: string,
    {
      checksum = randomBytes(20),
      ...dto
    }: { checksum?: Buffer; visibility?: AssetVisibility; livePhotoVideoId?: string },
  ) =>
    sut.uploadAsset(
      auth,
      {
        fileCreatedAt: new Date('2024-03-05'),
        fileModifiedAt: new Date('2024-03-05'),
        assetData: Buffer.from('data'),
        ...dto,
      },
      mediumFactory.uploadFile({ originalPath, checksum }),
    );
  const stored = (id: string) => ctx.get(AssetRepository).getById(id);
  return { ctx, user, upload, stored };
};

describe('a Live Photo whose video is missing on the server', () => {
  it.each([
    { still: AssetVisibility.Timeline, sent: AssetVisibility.Timeline, video: AssetVisibility.Hidden },
    { still: AssetVisibility.Archive, sent: AssetVisibility.Timeline, video: AssetVisibility.Hidden },
    { still: AssetVisibility.Hidden, sent: AssetVisibility.Hidden, video: AssetVisibility.Hidden },
    { still: AssetVisibility.Locked, sent: AssetVisibility.Locked, video: AssetVisibility.Locked },
    { still: AssetVisibility.Locked, sent: AssetVisibility.Timeline, video: AssetVisibility.Locked },
  ])('gets its video when a $still still is sent again as $sent', async ({ still, sent, video }) => {
    const { ctx, user, upload, stored } = await setup();
    const checksum = randomBytes(20);
    const { asset } = await ctx.newAsset({ ownerId: user.id, checksum, visibility: still });
    const motion = await upload('/data/IMG_0001.mov', {
      visibility: sent === AssetVisibility.Locked ? AssetVisibility.Locked : AssetVisibility.Hidden,
    });

    const again = await upload('/data/IMG_0001.heic', { checksum, visibility: sent, livePhotoVideoId: motion.id });

    expect(again).toEqual({ id: asset.id, status: AssetMediaStatus.DUPLICATE });
    await expect(stored(asset.id)).resolves.toMatchObject({ visibility: still, livePhotoVideoId: motion.id });
    await expect(stored(motion.id)).resolves.toMatchObject({ visibility: video });
  });

  it('keeps the video it already has', async () => {
    const { ctx, user, upload, stored } = await setup();
    const checksum = randomBytes(20);
    const { asset: first } = await ctx.newAsset({
      ownerId: user.id,
      type: AssetType.Video,
      visibility: AssetVisibility.Hidden,
    });
    const { asset } = await ctx.newAsset({ ownerId: user.id, checksum, livePhotoVideoId: first.id });
    const motion = await upload('/data/IMG_0001.mov', { visibility: AssetVisibility.Hidden });

    await upload('/data/IMG_0001.heic', { checksum, livePhotoVideoId: motion.id });

    await expect(stored(asset.id)).resolves.toMatchObject({ livePhotoVideoId: first.id });
  });

  it("never takes another person's video", async () => {
    const { ctx, user, upload, stored } = await setup();
    const { user: other } = await ctx.newUser();
    const checksum = randomBytes(20);
    const { asset } = await ctx.newAsset({ ownerId: user.id, checksum, visibility: AssetVisibility.Locked });
    const { asset: foreign } = await ctx.newAsset({
      ownerId: other.id,
      type: AssetType.Video,
      visibility: AssetVisibility.Locked,
    });

    await expect(
      upload('/data/IMG_0001.heic', { checksum, visibility: AssetVisibility.Locked, livePhotoVideoId: foreign.id }),
    ).rejects.toThrow('Not found or no asset.update access');
    await expect(stored(asset.id)).resolves.toMatchObject({ livePhotoVideoId: null });
  });

  it('cannot pull a locked video out of the locked folder', async () => {
    const { ctx, user, upload } = await setup();
    const { asset: locked } = await ctx.newAsset({
      ownerId: user.id,
      type: AssetType.Video,
      visibility: AssetVisibility.Locked,
    });

    await expect(upload('/data/IMG_0001.heic', { livePhotoVideoId: locked.id })).rejects.toThrow(
      'Not found or no asset.update access',
    );
  });
});
