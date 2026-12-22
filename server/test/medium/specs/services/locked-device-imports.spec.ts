import { Kysely } from 'kysely';
import { AssetMediaStatus, AssetRejectReason, AssetUploadAction } from 'src/dtos/asset-media-response.dto.js';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { AssetMetadataKey, AssetType, AssetVisibility, SyncEntityType, SyncRequestType } from 'src/enum.js';
import { AccessRepository } from 'src/repositories/access.repository.js';
import { AlbumRepository } from 'src/repositories/album.repository.js';
import { AssetRepository } from 'src/repositories/asset.repository.js';
import { DatabaseRepository } from 'src/repositories/database.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { JobRepository } from 'src/repositories/job.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { PartnerRepository } from 'src/repositories/partner.repository.js';
import { PersonRepository } from 'src/repositories/person.repository.js';
import { SearchRepository } from 'src/repositories/search.repository.js';
import { SharedLinkRepository } from 'src/repositories/shared-link.repository.js';
import { StorageRepository } from 'src/repositories/storage.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { AssetMediaService } from 'src/services/asset-media.service.js';
import { AssetService } from 'src/services/asset.service.js';
import { SearchService } from 'src/services/search.service.js';
import { TimelineService } from 'src/services/timeline.service.js';
import { SyncTestContext, mediumFactory, newMediumService } from 'test/medium.factory.js';
import { factory } from 'test/small.factory.js';
import { getKyselyDB } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

const timelineService = () =>
  newMediumService(TimelineService, {
    database: defaultDatabase,
    real: [AssetRepository, AccessRepository, PartnerRepository, UserRepository],
    mock: [LoggingRepository],
  });

const assetService = () =>
  newMediumService(AssetService, {
    database: defaultDatabase,
    real: [AssetRepository, AccessRepository, UserRepository],
    mock: [LoggingRepository, EventRepository, JobRepository],
  });

const searchService = () =>
  newMediumService(SearchService, {
    database: defaultDatabase,
    real: [
      AccessRepository,
      AssetRepository,
      DatabaseRepository,
      PartnerRepository,
      PersonRepository,
      SearchRepository,
      UserRepository,
    ],
    mock: [LoggingRepository],
  });

const assetMediaService = () => {
  const service = newMediumService(AssetMediaService, {
    database: defaultDatabase,
    real: [AccessRepository, AlbumRepository, AssetRepository, SharedLinkRepository, UserRepository],
    mock: [EventRepository, LoggingRepository, JobRepository, StorageRepository],
  });
  service.ctx.getMock(StorageRepository).utimes.mockResolvedValue();
  service.ctx.getMock(EventRepository).emit.mockResolvedValue();
  service.ctx.getMock(JobRepository).queue.mockResolvedValue();
  return service;
};

const deviceImportMarker = { key: AssetMetadataKey.DeviceImport, value: {} };
const timeBucket = '2024-03-01';

const ownerAuth = (user: { id: string; isAdmin?: boolean }) =>
  factory.auth({ user: { id: user.id, isAdmin: user.isAdmin ?? false }, session: { hasElevatedPermission: true } });

const phoneAuth = (user: { id: string }) =>
  factory.auth({ user: { id: user.id, isAdmin: false }, session: { hasElevatedPermission: false } });

const viewAsAuth = (target: { id: string }, adminId: string): AuthDto => {
  const auth = ownerAuth(target);
  auth.session = { ...auth.session!, viewAsBy: adminId };
  return auth;
};

const newLockedFolder = async () => {
  const { ctx } = timelineService();
  const { user } = await ctx.newUser();
  const newLockedAsset = async () => {
    const { asset } = await ctx.newAsset({
      ownerId: user.id,
      visibility: AssetVisibility.Locked,
      localDateTime: new Date('2024-03-05'),
    });
    await ctx.newExif({ assetId: asset.id, make: 'Canon', fileSizeInByte: 5000 });
    return asset;
  };
  const lockedInImmich = await newLockedAsset();
  const deviceImport = await newLockedAsset();
  await ctx.newMetadata({ assetId: deviceImport.id, ...deviceImportMarker });
  return { user, lockedInImmich, deviceImport };
};

const lockedBucketIds = async (auth: AuthDto) => {
  const { sut } = timelineService();
  const bucket = JSON.parse(await sut.getTimeBucket(auth, { timeBucket, visibility: AssetVisibility.Locked }));
  return bucket.id as string[];
};

const lockedBucketCount = async (auth: AuthDto) => {
  const { sut } = timelineService();
  const buckets = await sut.getTimeBuckets(auth, { visibility: AssetVisibility.Locked });
  return buckets.reduce((total, { count }) => total + count, 0);
};

const lockedStatistics = async (auth: AuthDto) => {
  const { sut } = assetService();
  const stats = await sut.getStatistics(auth, { visibility: AssetVisibility.Locked });
  return stats.total;
};

const ids = (items: Array<{ id: string }>) => items.map(({ id }) => id).toSorted();

const lockedSearchIds = async (auth: AuthDto) => {
  const { sut } = searchService();
  const legacy = await sut.searchMetadata(auth, { size: 250, visibility: AssetVisibility.Locked });
  const unfiltered = await sut.searchMetadata(auth, { size: 250 });
  const random = await sut.searchRandom(auth, { size: 250, visibility: AssetVisibility.Locked });
  const large = await sut.searchLargeAssets(auth, { size: 250, visibility: AssetVisibility.Locked });
  const statistics = await sut.searchStatistics(auth, { visibility: AssetVisibility.Locked });
  const newShape = await sut.searchMetadata(auth, {
    size: 250,
    filter: { visibility: { eq: AssetVisibility.Locked } },
  });
  const newShapeStatistics = await sut.searchStatistics(auth, {
    filter: { visibility: { eq: AssetVisibility.Locked } },
  });
  return {
    legacy: ids(legacy.assets.items),
    unfiltered: ids(unfiltered.assets.items),
    random: ids(random),
    large: ids(large),
    statistics: statistics.total,
    newShape: ids(newShape.assets.items),
    newShapeStatistics: newShapeStatistics.total,
  };
};

const sorted = (...ids: string[]) => ids.toSorted();

describe('locked device imports', () => {
  it('the owner sees only unmarked locked assets in buckets, statistics and search', async () => {
    const { user, lockedInImmich } = await newLockedFolder();
    const auth = ownerAuth(user);

    await expect(lockedBucketIds(auth)).resolves.toEqual([lockedInImmich.id]);
    await expect(lockedBucketCount(auth)).resolves.toBe(1);
    await expect(lockedStatistics(auth)).resolves.toBe(1);
    await expect(lockedSearchIds(auth)).resolves.toEqual({
      legacy: [lockedInImmich.id],
      unfiltered: [lockedInImmich.id],
      random: [lockedInImmich.id],
      large: [lockedInImmich.id],
      statistics: 1,
      newShape: [lockedInImmich.id],
      newShapeStatistics: 1,
    });
  });

  it("an admin's own locked folder hides their device imports too", async () => {
    const { ctx } = timelineService();
    const { user: admin } = await ctx.newUser({ isAdmin: true });
    const { asset: lockedInImmich } = await ctx.newAsset({
      ownerId: admin.id,
      visibility: AssetVisibility.Locked,
      localDateTime: new Date('2024-03-05'),
    });
    const { asset: deviceImport } = await ctx.newAsset({
      ownerId: admin.id,
      visibility: AssetVisibility.Locked,
      localDateTime: new Date('2024-03-05'),
    });
    for (const asset of [lockedInImmich, deviceImport]) {
      await ctx.newExif({ assetId: asset.id, make: 'Canon' });
    }
    await ctx.newMetadata({ assetId: deviceImport.id, ...deviceImportMarker });
    const auth = ownerAuth({ id: admin.id, isAdmin: true });

    await expect(lockedBucketIds(auth)).resolves.toEqual([lockedInImmich.id]);
    await expect(lockedStatistics(auth)).resolves.toBe(1);
  });

  it('an admin view-as session sees marked and unmarked locked assets', async () => {
    const { ctx } = timelineService();
    const { user: admin } = await ctx.newUser({ isAdmin: true });
    const { user, lockedInImmich, deviceImport } = await newLockedFolder();
    const auth = viewAsAuth(user, admin.id);
    const both = sorted(lockedInImmich.id, deviceImport.id);

    await expect(lockedBucketIds(auth).then((ids) => ids.toSorted())).resolves.toEqual(both);
    await expect(lockedBucketCount(auth)).resolves.toBe(2);
    await expect(lockedStatistics(auth)).resolves.toBe(2);
    await expect(lockedSearchIds(auth)).resolves.toEqual({
      legacy: both,
      unfiltered: both,
      random: both,
      large: both,
      statistics: 2,
      newShape: both,
      newShapeStatistics: 2,
    });
  });

  it('a view-as session whose starter is no longer an admin hides device imports', async () => {
    const { ctx } = timelineService();
    const { user: formerAdmin } = await ctx.newUser({ isAdmin: false });
    const { user, lockedInImmich } = await newLockedFolder();

    await expect(lockedBucketIds(viewAsAuth(user, formerAdmin.id))).resolves.toEqual([lockedInImmich.id]);
  });

  it('a marked asset outside the locked folder stays visible', async () => {
    const { sut, ctx } = timelineService();
    const { user } = await ctx.newUser();
    const { asset } = await ctx.newAsset({ ownerId: user.id, localDateTime: new Date('2024-03-05') });
    await ctx.newExif({ assetId: asset.id, make: 'Canon' });
    await ctx.newMetadata({ assetId: asset.id, ...deviceImportMarker });

    const bucket = JSON.parse(await sut.getTimeBucket(ownerAuth(user), { timeBucket }));
    expect(bucket.id).toEqual([asset.id]);
  });

  it('an upload with the device-import marker in its metadata stays out of the locked folder', async () => {
    const { sut, ctx } = assetMediaService();
    const { user } = await ctx.newUser();
    const auth = ownerAuth(user);
    const upload = (metadata: Array<typeof deviceImportMarker>) =>
      sut.uploadAsset(
        auth,
        {
          fileCreatedAt: new Date('2024-03-05'),
          fileModifiedAt: new Date('2024-03-05'),
          visibility: AssetVisibility.Locked,
          metadata,
          assetData: Buffer.from('data'),
        },
        mediumFactory.uploadFile(),
      );

    const imported = await upload([deviceImportMarker]);
    const lockedInImmich = await upload([]);
    expect(imported.status).toBe(AssetMediaStatus.CREATED);
    await ctx.newExif({ assetId: imported.id, make: 'Canon' });
    await ctx.newExif({ assetId: lockedInImmich.id, make: 'Canon' });

    await expect(lockedBucketIds(auth)).resolves.toEqual([lockedInImmich.id]);
  });

  it('a phone whose locked folder is shut uploads both halves of a Hidden Live Photo', async () => {
    const { sut, ctx } = assetMediaService();
    const { user } = await ctx.newUser();
    const auth = phoneAuth(user);
    const upload = (path: string, livePhotoVideoId?: string) =>
      sut.uploadAsset(
        auth,
        {
          fileCreatedAt: new Date('2024-03-05'),
          fileModifiedAt: new Date('2024-03-05'),
          visibility: AssetVisibility.Locked,
          metadata: [deviceImportMarker],
          livePhotoVideoId,
          assetData: Buffer.from('data'),
        },
        mediumFactory.uploadFile({ originalPath: path }),
      );

    const video = await upload('/data/IMG_0001.mov');
    const still = await upload('/data/IMG_0001.heic', video.id);

    await expect(ctx.get(AssetRepository).getById(still.id)).resolves.toMatchObject({
      visibility: AssetVisibility.Locked,
      livePhotoVideoId: video.id,
    });
  });

  it('the video of a locked Live Photo is not listed beside its photo', async () => {
    const { ctx } = timelineService();
    const { user: admin } = await ctx.newUser({ isAdmin: true });
    const { user } = await ctx.newUser();
    const { asset: video } = await ctx.newAsset({
      ownerId: user.id,
      type: AssetType.Video,
      visibility: AssetVisibility.Locked,
      localDateTime: new Date('2024-03-05'),
    });
    const { asset: still } = await ctx.newAsset({
      ownerId: user.id,
      visibility: AssetVisibility.Locked,
      localDateTime: new Date('2024-03-05'),
      livePhotoVideoId: video.id,
    });
    for (const { id } of [video, still]) {
      await ctx.newExif({ assetId: id, make: 'Apple', fileSizeInByte: 5000 });
    }

    for (const auth of [ownerAuth(user), viewAsAuth(user, admin.id)]) {
      await expect(lockedBucketIds(auth)).resolves.toEqual([still.id]);
      await expect(lockedBucketCount(auth)).resolves.toBe(1);
      await expect(lockedStatistics(auth)).resolves.toBe(1);
      await expect(lockedSearchIds(auth)).resolves.toEqual({
        legacy: [still.id],
        unfiltered: [still.id],
        random: [still.id],
        large: [still.id],
        statistics: 1,
        newShape: [still.id],
        newShapeStatistics: 1,
      });
    }
  });

  it('the metadata update API marks an asset as a device import', async () => {
    const { sut } = assetService();
    const { user, lockedInImmich, deviceImport } = await newLockedFolder();
    const auth = ownerAuth(user);
    await expect(lockedBucketIds(auth)).resolves.toEqual([lockedInImmich.id]);

    await sut.upsertMetadata(auth, lockedInImmich.id, { items: [deviceImportMarker] });

    await expect(lockedBucketIds(auth)).resolves.toEqual([]);
    expect(deviceImport.id).not.toEqual(lockedInImmich.id);
  });

  it('dedupe still finds marked locked assets', async () => {
    const { sut } = assetMediaService();
    const { user, deviceImport } = await newLockedFolder();
    const auth = ownerAuth(user);

    const check = await sut.bulkUploadCheck(auth, {
      assets: [{ id: 'local-1', checksum: deviceImport.checksum.toString('hex') }],
    });
    expect(check.results).toEqual([
      expect.objectContaining({
        id: 'local-1',
        action: AssetUploadAction.REJECT,
        reason: AssetRejectReason.DUPLICATE,
        assetId: deviceImport.id,
      }),
    ]);

    const reupload = await sut.uploadAsset(
      auth,
      {
        fileCreatedAt: new Date('2024-03-05'),
        fileModifiedAt: new Date('2024-03-05'),
        visibility: AssetVisibility.Locked,
        metadata: [deviceImportMarker],
        assetData: Buffer.from('data'),
      },
      mediumFactory.uploadFile({ checksum: deviceImport.checksum }),
    );
    expect(reupload).toEqual({ id: deviceImport.id, status: AssetMediaStatus.DUPLICATE });
  });

  it("sync still sends marked locked assets and their marker to the owner's device", async () => {
    const ctx = new SyncTestContext(defaultDatabase);
    const { auth, user } = await ctx.newSyncAuthUser();
    const { asset } = await ctx.newAsset({ ownerId: user.id, visibility: AssetVisibility.Locked });
    await ctx.newMetadata({ assetId: asset.id, ...deviceImportMarker });

    const response = await ctx.syncStream(auth, [SyncRequestType.AssetsV2, SyncRequestType.AssetMetadataV1]);

    expect(response).toEqual(
      expect.arrayContaining([
        expect.objectContaining({
          type: SyncEntityType.AssetV2,
          data: expect.objectContaining({ id: asset.id, visibility: AssetVisibility.Locked }),
        }),
        expect.objectContaining({
          type: SyncEntityType.AssetMetadataV1,
          data: { assetId: asset.id, key: AssetMetadataKey.DeviceImport, value: {} },
        }),
      ]),
    );
  });
});
