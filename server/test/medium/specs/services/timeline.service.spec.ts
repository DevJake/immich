import { BadRequestException } from '@nestjs/common';
import { Kysely } from 'kysely';
import { DateTime } from 'luxon';
import { execFile } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { Server, createServer } from 'node:http';
import { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { promisify } from 'node:util';
import { AssetMediaController } from 'src/controllers/asset-media.controller.js';
import { TimelineController } from 'src/controllers/timeline.controller.js';
import { ViewAsController } from 'src/controllers/view-as.controller.js';
import { AssetFileType, AssetOrderBy, AssetType, AssetVisibility, SharedLinkType } from 'src/enum.js';
import { AccessRepository } from 'src/repositories/access.repository.js';
import { AlbumRepository } from 'src/repositories/album.repository.js';
import { ApiKeyRepository } from 'src/repositories/api-key.repository.js';
import { AssetRepository } from 'src/repositories/asset.repository.js';
import { ConfigRepository } from 'src/repositories/config.repository.js';
import { CryptoRepository } from 'src/repositories/crypto.repository.js';
import { DatabaseRepository } from 'src/repositories/database.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { MapRepository } from 'src/repositories/map.repository.js';
import { MemoryRepository } from 'src/repositories/memory.repository.js';
import { PartnerRepository } from 'src/repositories/partner.repository.js';
import { PersonRepository } from 'src/repositories/person.repository.js';
import { ResourceRepository } from 'src/repositories/resource.repository.js';
import { SearchRepository } from 'src/repositories/search.repository.js';
import { SessionRepository } from 'src/repositories/session.repository.js';
import { SharedLinkRepository } from 'src/repositories/shared-link.repository.js';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { AssetMediaService } from 'src/services/asset-media.service.js';
import { AuthService } from 'src/services/auth.service.js';
import { MapService } from 'src/services/map.service.js';
import { MemoryService } from 'src/services/memory.service.js';
import { SearchService } from 'src/services/search.service.js';
import { TimelineService } from 'src/services/timeline.service.js';
import { ViewAsService } from 'src/services/view-as.service.js';
import { newMediumService } from 'test/medium.factory.js';
import { factory } from 'test/small.factory.js';
import { controllerSetup, getKyselyDB } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;

// eslint-disable-next-line unicorn/no-unnecessary-parameters
const setup = (db?: Kysely<DB>) => {
  return newMediumService(TimelineService, {
    database: db || defaultDatabase,
    real: [AssetRepository, AccessRepository, PartnerRepository, UserRepository],
    mock: [LoggingRepository],
  });
};

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

describe(TimelineService.name, () => {
  describe('getTimeBuckets', () => {
    it('should get time buckets by month', async () => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const auth = factory.auth({ user });
      const dates = [new Date('1970-01-01'), new Date('1970-02-10'), new Date('1970-02-11'), new Date('1970-02-11')];
      for (const localDateTime of dates) {
        const { asset } = await ctx.newAsset({ ownerId: user.id, localDateTime });
        await ctx.newExif({ assetId: asset.id, make: 'Canon' });
      }

      const response = sut.getTimeBuckets(auth, {});
      await expect(response).resolves.toEqual([
        { count: 3, timeBucket: '1970-02-01' },
        { count: 1, timeBucket: '1970-01-01' },
      ]);
    });

    it.each([
      { hasCoordinates: true, count: 1 },
      { hasCoordinates: false, count: 2 },
    ])('should filter time buckets by hasCoordinates=$hasCoordinates', async ({ hasCoordinates, count }) => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const auth = factory.auth({ user });
      for (const coordinates of [{ latitude: 10, longitude: 20 }, { latitude: 10 }, {}]) {
        const { asset } = await ctx.newAsset({ ownerId: user.id, localDateTime: new Date('1970-01-01') });
        await ctx.newExif({ assetId: asset.id, make: 'Canon', ...coordinates });
      }

      const response = sut.getTimeBuckets(auth, { hasCoordinates });
      await expect(response).resolves.toEqual([{ count, timeBucket: '1970-01-01' }]);
    });

    it('should return error if time bucket is requested with partners asset and archived', async () => {
      const { sut } = setup();
      const auth = factory.auth();
      const response1 = sut.getTimeBuckets(auth, { withPartners: true, visibility: AssetVisibility.Archive });
      await expect(response1).rejects.toBeInstanceOf(BadRequestException);
      await expect(response1).rejects.toThrow(
        'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
      );

      const response2 = sut.getTimeBuckets(auth, { withPartners: true, visibility: AssetVisibility.Hidden });
      await expect(response2).rejects.toBeInstanceOf(BadRequestException);
      await expect(response2).rejects.toThrow(
        'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
      );
    });

    it('should default to timeline visibility if time bucket is requested with partners assets', async () => {
      const { sut } = setup();
      const auth = factory.auth();
      await expect(sut.getTimeBuckets(auth, { withPartners: true })).resolves.toEqual([]);
    });

    it('should return error if time bucket is requested with partners asset and favorite', async () => {
      const { sut } = setup();
      const auth = factory.auth();
      const response1 = sut.getTimeBuckets(auth, { withPartners: true, isFavorite: false });
      await expect(response1).rejects.toBeInstanceOf(BadRequestException);
      await expect(response1).rejects.toThrow(
        'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
      );

      const response2 = sut.getTimeBuckets(auth, { withPartners: true, isFavorite: true });
      await expect(response2).rejects.toBeInstanceOf(BadRequestException);
      await expect(response2).rejects.toThrow(
        'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
      );
    });

    it('should return error if time bucket is requested with partners asset and trash', async () => {
      const { sut } = setup();
      const auth = factory.auth();
      const response = sut.getTimeBuckets(auth, { withPartners: true, isTrashed: true });
      await expect(response).rejects.toBeInstanceOf(BadRequestException);
      await expect(response).rejects.toThrow(
        'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
      );
    });

    it('should return error if time bucket is requested with locked visibility for partner', async () => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const { user: partner } = await ctx.newUser();
      await ctx.newPartner({ sharedById: partner.id, sharedWithId: user.id });

      const auth = factory.auth({ user, session: { hasElevatedPermission: true } });

      const response = sut.getTimeBuckets(auth, { userId: partner.id, visibility: AssetVisibility.Locked });
      await expect(response).rejects.toThrow(
        'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
      );
    });

    it('should not allow access for unrelated shared links', async () => {
      const { sut } = setup();
      const auth = factory.auth({ sharedLink: {} });
      const response = sut.getTimeBuckets(auth, {});
      await expect(response).rejects.toBeInstanceOf(BadRequestException);
      await expect(response).rejects.toThrow('Not found or no timeline.read access');
    });
  });

  describe('getTimeBucket', () => {
    it.each([
      { hasCoordinates: true, expected: ['both'] },
      { hasCoordinates: false, expected: ['latitude', 'none'] },
    ])('should filter time bucket by hasCoordinates=$hasCoordinates', async ({ hasCoordinates, expected }) => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const auth = factory.auth({ user });
      const assets = {
        both: { latitude: 10, longitude: 20 },
        latitude: { latitude: 10 },
        none: {},
      };
      const ids: Record<string, string> = {};
      for (const [name, coordinates] of Object.entries(assets)) {
        const { asset } = await ctx.newAsset({ ownerId: user.id, localDateTime: new Date('1970-01-01') });
        await ctx.newExif({ assetId: asset.id, make: 'Canon', ...coordinates });
        ids[name] = asset.id;
      }

      const response = JSON.parse(await sut.getTimeBucket(auth, { timeBucket: '1970-01-01', hasCoordinates }));
      expect(response.id.toSorted()).toEqual(expected.map((name) => ids[name]).toSorted());
    });

    it('should return time bucket', async () => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const { asset } = await ctx.newAsset({
        ownerId: user.id,
        localDateTime: new Date('1970-02-12'),
        deletedAt: new Date(),
      });
      await ctx.newExif({ assetId: asset.id, make: 'Canon' });
      const auth = factory.auth({ user: { id: user.id } });
      const rawResponse = await sut.getTimeBucket(auth, { timeBucket: '1970-02-01', isTrashed: true });
      const response = JSON.parse(rawResponse);
      expect(response).toEqual(expect.objectContaining({ isTrashed: [true] }));
    });

    it('should handle a bucket without any assets', async () => {
      const { sut } = setup();
      const rawResponse = await sut.getTimeBucket(factory.auth(), { timeBucket: '1970-02-01' });
      const response = JSON.parse(rawResponse);
      expect(response).toEqual({
        city: [],
        country: [],
        createdAt: [],
        duration: [],
        id: [],
        visibility: [],
        isFavorite: [],
        isImage: [],
        isTrashed: [],
        livePhotoVideoId: [],
        fileCreatedAt: [],
        localOffsetHours: [],
        ownerId: [],
        projectionType: [],
        ratio: [],
        status: [],
        thumbhash: [],
      });
    });

    it('should handle 5 digit years', async () => {
      const { sut } = setup();
      const rawResponse = await sut.getTimeBucket(factory.auth(), { timeBucket: '012345-01-01' });
      const response = JSON.parse(rawResponse);
      expect(response).toEqual(expect.objectContaining({ id: [] }));

      const createdAtResponse = await sut.getTimeBucket(factory.auth(), {
        timeBucket: '012345-01-01',
        orderBy: AssetOrderBy.CreatedAt,
      });
      expect(JSON.parse(createdAtResponse)).toEqual(expect.objectContaining({ id: [] }));
    });

    it('should bucket by upload month when ordering by createdAt', async () => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const auth = factory.auth({ user: { id: user.id } });
      const dates = [
        '1970-01-31T23:59:59.999Z',
        '1970-02-01T00:00:00.000Z',
        '1970-02-28T23:59:59.999Z',
        '1970-03-01T00:00:00.000Z',
      ];
      const ids: string[] = [];
      for (const createdAt of dates) {
        const { asset } = await ctx.newAsset({ ownerId: user.id, createdAt, localDateTime: new Date('2000-01-01') });
        await ctx.newExif({ assetId: asset.id, make: 'Canon' });
        ids.push(asset.id);
      }

      const rawResponse = await sut.getTimeBucket(auth, { timeBucket: '1970-02-01', orderBy: AssetOrderBy.CreatedAt });
      const response = JSON.parse(rawResponse);
      expect(response.id).toEqual([ids[2], ids[1]]);
    });

    it('should return time bucket in trash', async () => {
      const { sut, ctx } = setup();
      const { user } = await ctx.newUser();
      const { asset } = await ctx.newAsset({
        ownerId: user.id,
        localDateTime: new Date('1970-02-12'),
        deletedAt: new Date(),
      });
      await ctx.newExif({ assetId: asset.id, make: 'Canon' });
      const auth = factory.auth({ user: { id: user.id } });
      const rawResponse = await sut.getTimeBucket(auth, { timeBucket: '1970-02-01', isTrashed: true });
      const response = JSON.parse(rawResponse);
      expect(response).toEqual(expect.objectContaining({ isTrashed: [true] }));
    });

    it('should return false for favorite status unless asset owner', async () => {
      const { sut, ctx } = setup();
      const [{ asset: asset1 }, { asset: asset2 }] = await Promise.all([
        ctx.newUser().then(async ({ user }) => {
          const result = await ctx.newAsset({
            ownerId: user.id,
            fileCreatedAt: new Date('1970-02-12'),
            localDateTime: new Date('1970-02-12'),
            isFavorite: true,
          });
          await ctx.newExif({ assetId: result.asset.id, make: 'Canon' });
          return result;
        }),

        ctx.newUser().then(async ({ user }) => {
          const result = await ctx.newAsset({
            ownerId: user.id,
            fileCreatedAt: new Date('1970-02-13'),
            localDateTime: new Date('1970-02-13'),
            isFavorite: true,
          });
          await ctx.newExif({ assetId: result.asset.id, make: 'Canon' });
          return result;
        }),
      ]);

      await Promise.all([
        ctx.newPartner({ sharedById: asset1.ownerId, sharedWithId: asset2.ownerId }),
        ctx.newPartner({ sharedById: asset2.ownerId, sharedWithId: asset1.ownerId }),
      ]);

      const auth1 = factory.auth({ user: { id: asset1.ownerId } });
      const rawResponse1 = await sut.getTimeBucket(auth1, {
        timeBucket: '1970-02-01',
        withPartners: true,
        visibility: AssetVisibility.Timeline,
      });
      const response1 = JSON.parse(rawResponse1);
      expect(response1).toEqual(expect.objectContaining({ id: [asset2.id, asset1.id], isFavorite: [false, true] }));

      const auth2 = factory.auth({ user: { id: asset2.ownerId } });
      const rawResponse2 = await sut.getTimeBucket(auth2, {
        timeBucket: '1970-02-01',
        withPartners: true,
        visibility: AssetVisibility.Timeline,
      });
      const response2 = JSON.parse(rawResponse2);
      expect(response2).toEqual(expect.objectContaining({ id: [asset2.id, asset1.id], isFavorite: [true, false] }));
    });
  });

  it('should strip geodata metadata if shared link without exif', async () => {
    const { sut, ctx } = setup();
    const sharedLinkRepo = ctx.get(SharedLinkRepository);

    const { user } = await ctx.newUser();
    const { asset } = await ctx.newAsset({
      ownerId: user.id,
      localDateTime: new Date('1970-02-12'),
      deletedAt: new Date(),
    });
    const { album } = await ctx.newAlbum({ ownerId: user.id });
    await ctx.newAlbumAsset({ albumId: album.id, assetId: asset.id });

    const { id: sharedLinkId } = await sharedLinkRepo.create({
      allowUpload: false,
      key: Buffer.from('123'),
      type: SharedLinkType.Album,
      userId: user.id,
      albumId: album.id,
    });

    await ctx.newExif({ assetId: asset.id, city: 'Austin', country: 'USA' });
    const auth = factory.auth({ sharedLink: { id: sharedLinkId, showExif: false } });
    const rawResponse = await sut.getTimeBucket(auth, { albumId: album.id, timeBucket: '1970-02-01', isTrashed: true });
    const response = JSON.parse(rawResponse);
    expect(response).not.toEqual(expect.objectContaining({ city: expect.any(Array), country: expect.any(Array) }));
  });

  it('should ignore hasCoordinates if shared link without exif', async () => {
    const { sut, ctx } = setup();
    const sharedLinkRepo = ctx.get(SharedLinkRepository);
    const { user } = await ctx.newUser();
    const { album } = await ctx.newAlbum({ ownerId: user.id });
    for (const coordinates of [{ latitude: 10, longitude: 20 }, {}]) {
      const { asset } = await ctx.newAsset({ ownerId: user.id, localDateTime: new Date('1970-01-01') });
      await ctx.newExif({ assetId: asset.id, make: 'Canon', ...coordinates });
      await ctx.newAlbumAsset({ albumId: album.id, assetId: asset.id });
    }
    const { id: sharedLinkId } = await sharedLinkRepo.create({
      allowUpload: false,
      key: Buffer.from('456'),
      type: SharedLinkType.Album,
      userId: user.id,
      albumId: album.id,
    });
    const auth = factory.auth({ sharedLink: { id: sharedLinkId, showExif: false } });

    const response = sut.getTimeBuckets(auth, { albumId: album.id, hasCoordinates: true });
    await expect(response).resolves.toEqual([{ count: 2, timeBucket: '1970-01-01' }]);
  });
});

const mediumService = <S extends Parameters<typeof newMediumService>[0]>(
  Service: S,
  real: Parameters<typeof newMediumService>[1]['real'],
) =>
  newMediumService(Service, {
    database: defaultDatabase,
    real: [AccessRepository, AssetRepository, PartnerRepository, ...real],
    mock: [LoggingRepository],
  });

const newBucketAsset = async (ctx: ReturnType<typeof setup>['ctx'], dto: Parameters<typeof ctx.newAsset>[0]) => {
  const { asset } = await ctx.newAsset({ localDateTime: new Date('2024-03-05'), ...dto });
  await ctx.newExif({ assetId: asset.id, make: 'Canon', latitude: 51.5, longitude: -0.12 });
  return asset;
};

describe('safety net', () => {
  it('safety net: live photo video parts are not safety-net assets', async () => {
    const { sut, ctx } = setup();
    const { user } = await ctx.newUser({ isAdmin: true });
    const auth = factory.auth({ user: { id: user.id, isAdmin: true } });
    const motionPart = await newBucketAsset(ctx, {
      ownerId: user.id,
      type: AssetType.Video,
      visibility: AssetVisibility.Hidden,
    });
    await newBucketAsset(ctx, { ownerId: user.id, livePhotoVideoId: motionPart.id });
    const burstFrame = await newBucketAsset(ctx, { ownerId: user.id, visibility: AssetVisibility.Hidden });
    await newBucketAsset(ctx, { ownerId: user.id, visibility: AssetVisibility.Hidden, deletedAt: new Date() });
    await newBucketAsset(ctx, { ownerId: user.id, visibility: AssetVisibility.Locked });

    await expect(sut.getTimeBuckets(auth, { safetyNet: true })).resolves.toEqual([
      { count: 1, timeBucket: '2024-03-01' },
    ]);
    const bucket = JSON.parse(await sut.getTimeBucket(auth, { safetyNet: true, timeBucket: '2024-03-01' }));
    expect(bucket.id).toEqual([burstFrame.id]);
    expect(bucket.visibility).toEqual([AssetVisibility.Hidden]);
  });

  it('safety net: safety-net assets never appear in the timeline, albums, search, map or memories', async () => {
    const now = DateTime.fromObject({ year: 2025, month: 3, day: 5 }, { zone: 'utc' }) as DateTime<true>;
    const { sut, ctx } = setup();
    const { user } = await ctx.newUser();
    const auth = factory.auth({ user });
    const localDateTime = now.minus({ years: 1 }).toJSDate();
    const shown = await newBucketAsset(ctx, { ownerId: user.id, localDateTime });
    const safetyNet = await newBucketAsset(ctx, {
      ownerId: user.id,
      localDateTime,
      visibility: AssetVisibility.Hidden,
    });
    for (const asset of [shown, safetyNet]) {
      await ctx.newJobStatus({ assetId: asset.id });
      await ctx.get(AssetRepository).upsertFiles([
        { assetId: asset.id, type: AssetFileType.Preview, path: `/preview/${asset.id}.jpg` },
        { assetId: asset.id, type: AssetFileType.Thumbnail, path: `/thumbnail/${asset.id}.webp` },
      ]);
    }
    const { album } = await ctx.newAlbum({ ownerId: user.id }, [shown.id, safetyNet.id]);

    const timeline = JSON.parse(await sut.getTimeBucket(auth, { timeBucket: '2024-03-01' }));
    expect(timeline.id).toEqual([shown.id]);

    const albumTimeline = JSON.parse(await sut.getTimeBucket(auth, { timeBucket: '2024-03-01', albumId: album.id }));
    expect(albumTimeline.id).toEqual([shown.id]);

    const search = mediumService(SearchService, [DatabaseRepository, SearchRepository, PersonRepository]);
    for (const visibility of [AssetVisibility.Timeline, AssetVisibility.Archive]) {
      const found = await search.sut.searchMetadata(auth, { size: 250, visibility });
      expect(found.assets.items.map(({ id }) => id)).not.toContain(safetyNet.id);
    }
    const timelineSearch = await search.sut.searchMetadata(auth, { size: 250, visibility: AssetVisibility.Timeline });
    expect(timelineSearch.assets.items.map(({ id }) => id)).toEqual([shown.id]);

    const map = newMediumService(MapService, {
      database: defaultDatabase,
      real: [AccessRepository, AlbumRepository, PartnerRepository],
      mock: [LoggingRepository, MapRepository],
    });
    const realMapRepository = new MapRepository(
      new ConfigRepository(),
      new SystemMetadataRepository(defaultDatabase),
      LoggingRepository.create(),
      defaultDatabase,
    );
    map.ctx
      .getMock(MapRepository)
      .getMapMarkers.mockImplementation((...args) => realMapRepository.getMapMarkers(...args));
    const markers = await map.sut.getMapMarkers(auth, {});
    expect(markers.map(({ id }) => id)).toEqual([shown.id]);

    const memory = newMediumService(MemoryService, {
      database: defaultDatabase,
      real: [
        AccessRepository,
        AssetRepository,
        DatabaseRepository,
        MemoryRepository,
        PartnerRepository,
        PersonRepository,
        SystemMetadataRepository,
        UserRepository,
      ],
      mock: [ResourceRepository, LoggingRepository],
    });
    vi.setSystemTime(now.toJSDate());
    try {
      await memory.sut.onMemoriesCreate();
    } finally {
      vi.useRealTimers();
    }
    const memories = await memory.ctx.get(MemoryRepository).search(user.id, {});
    expect(memories.flatMap(({ assets }) => assets.map(({ id }) => id))).toEqual([shown.id]);
  });

  it('safety net restore: the export script downloads every safety-net asset of a user', async () => {
    const files = await mkdtemp(join(tmpdir(), 'safety-net-restore-'));
    const mock = [LoggingRepository, EventRepository];
    const timeline = setup();
    const viewAs = newMediumService(ViewAsService, {
      database: defaultDatabase,
      real: [CryptoRepository, SessionRepository, SystemMetadataRepository, UserRepository],
      mock,
    });
    const media = newMediumService(AssetMediaService, {
      database: defaultDatabase,
      real: [AccessRepository, AssetRepository, ConfigRepository, SystemMetadataRepository],
      mock,
    });
    const auth = newMediumService(AuthService, {
      database: defaultDatabase,
      real: [ApiKeyRepository, CryptoRepository, SessionRepository, SharedLinkRepository, UserRepository],
      mock,
    });
    viewAs.ctx.getMock(EventRepository).emit.mockResolvedValue();
    const { ctx } = timeline;

    const { user: admin } = await ctx.newUser({ isAdmin: true });
    const { user: target } = await ctx.newUser();
    const adminToken = `admin-${admin.id}`;
    await ctx.newSession({ userId: admin.id, token: createHash('sha256').update(adminToken).digest() });

    const newFileAsset = async (name: string, dto: Parameters<typeof ctx.newAsset>[0]) => {
      const originalPath = join(files, `${randomUUID()}-${name}`);
      await writeFile(originalPath, `bytes of ${name}`);
      return newBucketAsset(ctx, { ownerId: target.id, originalPath, originalFileName: name, ...dto });
    };
    const burstFrame = await newFileAsset('IMG_0001.JPG', {
      visibility: AssetVisibility.Hidden,
      localDateTime: new Date('2024-03-05'),
    });
    const sharedAlbumItem = await newFileAsset('IMG_0002.HEIC', {
      visibility: AssetVisibility.Hidden,
      localDateTime: new Date('2023-11-20'),
    });
    const motionPart = await newFileAsset('IMG_0003.MOV', {
      visibility: AssetVisibility.Hidden,
      type: AssetType.Video,
    });
    await newFileAsset('IMG_0003.HEIC', { livePhotoVideoId: motionPart.id });
    await newFileAsset('IMG_0004.JPG', {});

    const app = await controllerSetup(
      [TimelineController, ViewAsController, AssetMediaController],
      [
        { provide: TimelineService, useValue: timeline.sut },
        { provide: ViewAsService, useValue: viewAs.sut },
        { provide: AssetMediaService, useValue: media.sut },
      ],
    );
    app.authenticate.mockImplementation((dto) => auth.sut.authenticate(dto));
    const nest = app.getHttpServer() as Server;
    const server = createServer((request, response) => {
      request.url = request.url?.replace(/^\/api/, '');
      nest.emit('request', request, response);
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address() as AddressInfo;
    const out = join(files, 'restored');

    try {
      const { stdout } = await promisify(execFile)('bash', [
        resolve(import.meta.dirname, '../../../../../scripts/fork/safety-net-export.sh'),
        '--server',
        `http://127.0.0.1:${port}`,
        '--session',
        adminToken,
        '--user',
        target.id,
        '--out',
        out,
      ]);

      expect(stdout).toContain('2 safety-net assets: 2 saved');
      const restored = await readdir(out);
      expect(restored.toSorted()).toEqual(
        [`${burstFrame.id}-IMG_0001.JPG`, `${sharedAlbumItem.id}-IMG_0002.HEIC`].toSorted(),
      );
      await expect(readFile(join(out, `${burstFrame.id}-IMG_0001.JPG`), 'utf8')).resolves.toBe('bytes of IMG_0001.JPG');
      await expect(readFile(join(out, `${sharedAlbumItem.id}-IMG_0002.HEIC`), 'utf8')).resolves.toBe(
        'bytes of IMG_0002.HEIC',
      );
      const targetSessions = await ctx.get(SessionRepository).getByUserId(target.id);
      expect(targetSessions).toEqual([]);
    } finally {
      await new Promise((resolve) => server.close(resolve));
      await app.close();
      await rm(files, { recursive: true, force: true });
    }
  });
});
