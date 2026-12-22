import { ForbiddenException } from '@nestjs/common';
import { Kysely } from 'kysely';
import { Stats } from 'node:fs';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { StorageCore } from 'src/cores/storage.core.js';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { AssetFileType, AssetType, AssetVisibility, JobName, JobStatus } from 'src/enum.js';
import { AccessRepository } from 'src/repositories/access.repository.js';
import { AlbumRepository } from 'src/repositories/album.repository.js';
import { AssetEditRepository } from 'src/repositories/asset-edit.repository.js';
import { AssetJobRepository } from 'src/repositories/asset-job.repository.js';
import { AssetRepository } from 'src/repositories/asset.repository.js';
import { ClusterGroupRepository } from 'src/repositories/cluster-group.repository.js';
import { ConfigRepository } from 'src/repositories/config.repository.js';
import { CryptoRepository } from 'src/repositories/crypto.repository.js';
import { DatabaseRepository } from 'src/repositories/database.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { JobRepository } from 'src/repositories/job.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { MachineLearningRepository } from 'src/repositories/machine-learning.repository.js';
import { MediaRepository } from 'src/repositories/media.repository.js';
import { MetadataRepository } from 'src/repositories/metadata.repository.js';
import { OcrRepository } from 'src/repositories/ocr.repository.js';
import { PartnerRepository } from 'src/repositories/partner.repository.js';
import { PersonUserRepository } from 'src/repositories/person-user.repository.js';
import { PersonRepository } from 'src/repositories/person.repository.js';
import { ResourceRepository } from 'src/repositories/resource.repository.js';
import { SearchRepository } from 'src/repositories/search.repository.js';
import { SharedLinkAssetRepository } from 'src/repositories/shared-link-asset.repository.js';
import { StackRepository } from 'src/repositories/stack.repository.js';
import { StorageRepository } from 'src/repositories/storage.repository.js';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository.js';
import { TagRepository } from 'src/repositories/tag.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { WebsocketRepository } from 'src/repositories/websocket.repository.js';
import { DB } from 'src/schema/index.js';
import { AssetService } from 'src/services/asset.service.js';
import { MediaService } from 'src/services/media.service.js';
import { MetadataService } from 'src/services/metadata.service.js';
import { PersonService } from 'src/services/person.service.js';
import { SearchService } from 'src/services/search.service.js';
import { TimelineService } from 'src/services/timeline.service.js';
import { MediumTestContext, newMediumService } from 'test/medium.factory.js';
import { mockEnvData } from 'test/repositories/config.repository.mock.js';
import { factory } from 'test/small.factory.js';
import { getKyselyDB, makeStream, newRandomImage } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;
let mediaLocation: string;

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
  mediaLocation = await mkdtemp(join(tmpdir(), 'immich-safety-net-'));
  StorageCore.setMediaLocation(mediaLocation);
});

beforeEach(() => {
  StorageCore.reset();
});

afterAll(async () => {
  await rm(mediaLocation, { recursive: true, force: true });
});

const newLivePhoto = async (ctx: MediumTestContext, ownerId: string, visibility: AssetVisibility) => {
  const { asset: motionPart } = await ctx.newAsset({
    ownerId,
    type: AssetType.Video,
    visibility: AssetVisibility.Hidden,
  });
  const { asset: still } = await ctx.newAsset({ ownerId, visibility, livePhotoVideoId: motionPart.id });
  return { still, motionPart };
};

const newPartnerWithAssets = async (ctx: MediumTestContext) => {
  const { user: owner } = await ctx.newUser();
  const { user: partner } = await ctx.newUser();
  await ctx.newPartner({ sharedById: owner.id, sharedWithId: partner.id });
  const { asset: shown } = await ctx.newAsset({ ownerId: owner.id });
  const { asset: safetyNet } = await ctx.newAsset({ ownerId: owner.id, visibility: AssetVisibility.Hidden });
  const visibleLivePhoto = await newLivePhoto(ctx, owner.id, AssetVisibility.Timeline);
  const lockedLivePhoto = await newLivePhoto(ctx, owner.id, AssetVisibility.Locked);
  return { owner, partner, shown, safetyNet, visibleLivePhoto, lockedLivePhoto };
};

const visibilityOf = (assetId: string) =>
  defaultDatabase
    .selectFrom('asset')
    .select('visibility')
    .where('id', '=', assetId)
    .executeTakeFirstOrThrow()
    .then(({ visibility }) => visibility);

describe('safety-net privacy', () => {
  it('live photo: linking a locked still to its motion part keeps the motion part locked', async () => {
    const { sut, ctx } = newMediumService(MetadataService, {
      database: defaultDatabase,
      real: [
        AlbumRepository,
        AssetRepository,
        AssetJobRepository,
        ConfigRepository,
        MetadataRepository,
        SystemMetadataRepository,
        TagRepository,
      ],
      mock: [EventRepository, LoggingRepository, StorageRepository],
    });
    ctx.getMock(StorageRepository).stat.mockResolvedValue({
      size: 123_456,
      mtime: new Date(654_321),
      mtimeMs: 654_321,
      birthtimeMs: 654_322,
    } as Stats);
    ctx.getMock(EventRepository).emit.mockResolvedValue();
    const readTags = vi.spyOn(ctx.get(MetadataRepository), 'readTags');
    const { user } = await ctx.newUser();
    const link = async (stillVisibility: AssetVisibility, motionVisibility: AssetVisibility) => {
      const livePhotoCID = `cid-${stillVisibility}-${motionVisibility}`;
      const { asset: motionPart } = await ctx.newAsset({
        ownerId: user.id,
        type: AssetType.Video,
        visibility: motionVisibility,
      });
      await ctx.newExif({ assetId: motionPart.id, livePhotoCID });
      const { asset: still } = await ctx.newAsset({ ownerId: user.id, visibility: stillVisibility });
      readTags.mockResolvedValue({ ContentIdentifier: livePhotoCID });
      await sut.handleMetadataExtraction({ id: still.id });
      const linked = await ctx.get(AssetRepository).getById(still.id);
      expect(linked?.livePhotoVideoId).toBe(motionPart.id);
      return visibilityOf(motionPart.id);
    };

    await expect(link(AssetVisibility.Locked, AssetVisibility.Locked)).resolves.toBe(AssetVisibility.Locked);
    await expect(link(AssetVisibility.Locked, AssetVisibility.Hidden)).resolves.toBe(AssetVisibility.Locked);
    await expect(link(AssetVisibility.Timeline, AssetVisibility.Timeline)).resolves.toBe(AssetVisibility.Hidden);
  });

  it('partner: cannot access safety-net assets or the motion part of a locked still', async () => {
    const { ctx } = newMediumService(TimelineService, {
      database: defaultDatabase,
      real: [AccessRepository, PartnerRepository],
      mock: [LoggingRepository],
    });
    const { partner, shown, safetyNet, visibleLivePhoto, lockedLivePhoto } = await newPartnerWithAssets(ctx);

    const accessible = await ctx
      .get(AccessRepository)
      .asset.checkPartnerAccess(
        partner.id,
        new Set([shown.id, safetyNet.id, visibleLivePhoto.motionPart.id, lockedLivePhoto.motionPart.id]),
      );

    expect([...accessible].toSorted()).toEqual([shown.id, visibleLivePhoto.motionPart.id].toSorted());
  });

  it("partner: search never returns the partner's safety-net assets", async () => {
    const { sut, ctx } = newMediumService(SearchService, {
      database: defaultDatabase,
      real: [
        AccessRepository,
        AssetRepository,
        DatabaseRepository,
        SearchRepository,
        PartnerRepository,
        PersonRepository,
      ],
      mock: [LoggingRepository],
    });
    const { owner, partner, shown, safetyNet, visibleLivePhoto } = await newPartnerWithAssets(ctx);
    const partnerAuth = factory.auth({ user: partner });
    const ownerAuth = factory.auth({ user: owner });
    const ids = (response: Awaited<ReturnType<SearchService['searchMetadata']>>) =>
      response.assets.items.map(({ id }) => id);

    const everything = await sut.searchMetadata(partnerAuth, { size: 250 });
    expect(ids(everything)).toContain(shown.id);
    expect(ids(everything)).not.toContain(safetyNet.id);

    const hidden = await sut.searchMetadata(partnerAuth, { size: 250, visibility: AssetVisibility.Hidden });
    expect(ids(hidden)).not.toContain(safetyNet.id);

    const newShape = await sut.searchMetadata(partnerAuth, { size: 250, filter: {} });
    expect(ids(newShape)).toContain(shown.id);
    expect(ids(newShape)).not.toContain(safetyNet.id);

    const own = await sut.searchMetadata(ownerAuth, { size: 250, visibility: AssetVisibility.Hidden });
    expect(ids(own)).toContain(visibleLivePhoto.motionPart.id);
  });

  it('search: only an admin, or an admin viewing as the owner, finds safety-net assets', async () => {
    const { sut, ctx } = newMediumService(SearchService, {
      database: defaultDatabase,
      real: [
        AccessRepository,
        AssetRepository,
        DatabaseRepository,
        SearchRepository,
        PartnerRepository,
        PersonRepository,
        UserRepository,
      ],
      mock: [LoggingRepository],
    });
    const { user: admin } = await ctx.newUser({ isAdmin: true });
    const { user: owner } = await ctx.newUser();
    const { asset: shown } = await ctx.newAsset({ ownerId: owner.id });
    const { asset: safetyNet } = await ctx.newAsset({ ownerId: owner.id, visibility: AssetVisibility.Hidden });
    for (const asset of [shown, safetyNet]) {
      await ctx.newExif({ assetId: asset.id, make: 'Canon', fileSizeInByte: 5000 });
    }

    const isFound = (items: Array<{ id: string }>) => items.some(({ id }) => id === safetyNet.id);
    const find = async (auth: AuthDto) => {
      const legacy = await sut.searchMetadata(auth, { size: 250 });
      const legacyHidden = await sut.searchMetadata(auth, { size: 250, visibility: AssetVisibility.Hidden });
      const random = await sut.searchRandom(auth, { size: 250 });
      const large = await sut.searchLargeAssets(auth, { size: 250, visibility: AssetVisibility.Hidden });
      const newShape = await sut.searchMetadata(auth, { size: 250, filter: {} });
      const count = await sut.searchStatistics(auth, {});
      const newShapeCount = await sut.searchStatistics(auth, { filter: {} });
      return {
        legacy: isFound(legacy.assets.items),
        legacyHidden: isFound(legacyHidden.assets.items),
        random: isFound(random),
        large: isFound(large),
        newShape: isFound(newShape.assets.items),
        count: count.total,
        newShapeCount: newShapeCount.total,
      };
    };

    const ownerAuth = factory.auth({ user: { id: owner.id, isAdmin: false }, session: {} });
    await expect(find(ownerAuth)).resolves.toEqual({
      legacy: false,
      legacyHidden: false,
      random: false,
      large: false,
      newShape: false,
      count: 1,
      newShapeCount: 1,
    });

    const viewAsAuth = { ...ownerAuth, session: { ...ownerAuth.session!, viewAsBy: admin.id } };
    await expect(find(viewAsAuth)).resolves.toEqual({
      legacy: true,
      legacyHidden: true,
      random: true,
      large: true,
      newShape: true,
      count: 2,
      newShapeCount: 2,
    });
  });

  it('thumbnails: safety-net assets get thumbnails and live photo motion parts do not', async () => {
    const { sut, ctx } = newMediumService(MediaService, {
      database: defaultDatabase,
      real: [AssetRepository, AssetJobRepository, MediaRepository, StorageRepository, SystemMetadataRepository],
      mock: [ConfigRepository, LoggingRepository],
    });
    ctx.getMock(ConfigRepository).getEnv.mockReturnValue(mockEnvData({}));
    const { user } = await ctx.newUser();
    const originalPath = join(mediaLocation, 'safety-net.png');
    await writeFile(originalPath, newRandomImage());
    const { asset: safetyNet } = await ctx.newAsset({
      ownerId: user.id,
      originalPath,
      originalFileName: 'safety-net.png',
      visibility: AssetVisibility.Hidden,
    });
    await ctx.newExif({ assetId: safetyNet.id, make: 'Canon' });
    const { motionPart } = await newLivePhoto(ctx, user.id, AssetVisibility.Timeline);
    await ctx.newExif({ assetId: motionPart.id, make: 'Apple' });

    await expect(sut.handleGenerateThumbnails({ id: safetyNet.id })).resolves.toBe(JobStatus.Success);
    await expect(sut.handleGenerateThumbnails({ id: motionPart.id })).resolves.toBe(JobStatus.Skipped);

    const files = await defaultDatabase
      .selectFrom('asset_file')
      .select('type')
      .where('assetId', '=', safetyNet.id)
      .execute();
    expect(files.map(({ type }) => type)).toEqual(
      expect.arrayContaining([AssetFileType.Thumbnail, AssetFileType.Preview]),
    );
  });

  it('thumbnails: the missing-thumbnails job queues safety-net assets but not live photo motion parts', async () => {
    const { sut, ctx } = newMediumService(MediaService, {
      database: defaultDatabase,
      real: [AssetRepository, AssetJobRepository, SystemMetadataRepository],
      mock: [ConfigRepository, JobRepository, LoggingRepository, PersonRepository],
    });
    ctx.getMock(ConfigRepository).getEnv.mockReturnValue(mockEnvData({}));
    ctx.getMock(JobRepository).queueAll.mockResolvedValue();
    ctx.getMock(PersonRepository).getAll.mockReturnValue(makeStream([]));
    const { user } = await ctx.newUser();
    const { asset: safetyNet } = await ctx.newAsset({ ownerId: user.id, visibility: AssetVisibility.Hidden });
    const { motionPart } = await newLivePhoto(ctx, user.id, AssetVisibility.Timeline);
    for (const asset of [safetyNet, motionPart]) {
      await ctx.newJobStatus({ assetId: asset.id });
    }

    await sut.handleQueueGenerateThumbnails({ force: false });

    const queued = ctx
      .getMock(JobRepository)
      .queueAll.mock.calls.flatMap(([jobs]) => jobs)
      .filter((job) => job.name === JobName.AssetGenerateThumbnails)
      .map((job) => (job.data as { id: string }).id);
    expect(queued).toContain(safetyNet.id);
    expect(queued).not.toContain(motionPart.id);
  });

  it('thumbnails: moving hidden assets to the timeline queues their thumbnails', async () => {
    const { sut, ctx } = newMediumService(AssetService, {
      database: defaultDatabase,
      real: [
        AssetRepository,
        AssetEditRepository,
        AssetJobRepository,
        AlbumRepository,
        AccessRepository,
        SharedLinkAssetRepository,
        StackRepository,
        UserRepository,
      ],
      mock: [
        ResourceRepository,
        EventRepository,
        LoggingRepository,
        JobRepository,
        StorageRepository,
        OcrRepository,
        WebsocketRepository,
      ],
    });
    ctx.getMock(JobRepository).queueAll.mockResolvedValue();
    ctx.getMock(WebsocketRepository).clientSend.mockReturnValue();
    const { user } = await ctx.newUser();
    const auth = factory.auth({ user });
    const { asset: safetyNet } = await ctx.newAsset({ ownerId: user.id, visibility: AssetVisibility.Hidden });
    const { asset: archived } = await ctx.newAsset({ ownerId: user.id, visibility: AssetVisibility.Archive });

    await sut.updateAll(auth, { ids: [safetyNet.id, archived.id], visibility: AssetVisibility.Timeline });

    await expect(visibilityOf(safetyNet.id)).resolves.toBe(AssetVisibility.Timeline);
    const queued = ctx.getMock(JobRepository).queueAll.mock.calls.flatMap(([jobs]) => jobs);
    expect(queued).toEqual([{ name: JobName.AssetGenerateThumbnails, data: { id: safetyNet.id, notify: true } }]);
  });

  it('timeline: only an admin can read hidden assets', async () => {
    const { sut, ctx } = newMediumService(TimelineService, {
      database: defaultDatabase,
      real: [AssetRepository, AccessRepository, PartnerRepository, UserRepository],
      mock: [LoggingRepository],
    });
    const { user } = await ctx.newUser();
    const { user: admin } = await ctx.newUser({ isAdmin: true });
    await ctx.newAsset({ ownerId: user.id, visibility: AssetVisibility.Hidden });
    await ctx.newAsset({ ownerId: admin.id, visibility: AssetVisibility.Hidden });

    await expect(
      sut.getTimeBuckets(factory.auth({ user }), { visibility: AssetVisibility.Hidden }),
    ).rejects.toBeInstanceOf(ForbiddenException);
    await expect(
      sut.getTimeBucket(factory.auth({ user }), { visibility: AssetVisibility.Hidden, timeBucket: '1970-01-01' }),
    ).rejects.toBeInstanceOf(ForbiddenException);
    await expect(
      sut.getTimeBuckets(factory.auth({ user: { id: admin.id, isAdmin: true } }), {
        visibility: AssetVisibility.Hidden,
      }),
    ).resolves.toHaveLength(1);
  });

  it('people: safety-net assets are excluded from people', async () => {
    const { sut, ctx } = newMediumService(PersonService, {
      database: await getKyselyDB(),
      real: [
        AccessRepository,
        AssetJobRepository,
        ConfigRepository,
        CryptoRepository,
        DatabaseRepository,
        PersonRepository,
        PersonUserRepository,
        AssetRepository,
        AssetEditRepository,
        SystemMetadataRepository,
        UserRepository,
        ClusterGroupRepository,
        PartnerRepository,
      ],
      mock: [ResourceRepository, JobRepository, LoggingRepository, StorageRepository, MachineLearningRepository],
    });
    const { user } = await ctx.newUser();
    const { asset: shown } = await ctx.newAsset({ ownerId: user.id });
    const { asset: safetyNet } = await ctx.newAsset({ ownerId: user.id, visibility: AssetVisibility.Hidden });
    const { person: seen } = await ctx.newPerson({ ownerId: user.id, name: 'Seen' });
    const { person: onlyInSafetyNet } = await ctx.newPerson({ ownerId: user.id, name: 'Only in the safety net' });
    await ctx.newAssetFace({ assetId: shown.id, personGroupId: seen.personGroupId });
    await ctx.newAssetFace({ assetId: safetyNet.id, personGroupId: onlyInSafetyNet.personGroupId });

    const { people } = await sut.getAll(factory.auth({ user }), { page: 1, size: 10 });

    expect(people.map(({ id }) => id)).toEqual([seen.personGroupId]);
  });
});
