import { BadRequestException, ForbiddenException } from '@nestjs/common';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { AssetVisibility } from 'src/enum.js';
import { TimelineService } from 'src/services/timeline.service.js';
import { UserFactory } from 'test/factories/user.factory.js';
import { authStub } from 'test/fixtures/auth.stub.js';
import { ServiceMocks, newTestService } from 'test/utils.js';

describe(TimelineService.name, () => {
  let sut: TimelineService;
  let mocks: ServiceMocks;

  beforeEach(() => {
    ({ sut, mocks } = newTestService(TimelineService));
  });

  describe('getTimeBuckets', () => {
    it("should return buckets if userId and albumId aren't set", async () => {
      mocks.asset.getTimeBuckets.mockResolvedValue([{ timeBucket: 'bucket', count: 1 }]);

      await expect(sut.getTimeBuckets(authStub.admin, {})).resolves.toEqual(
        expect.arrayContaining([{ timeBucket: 'bucket', count: 1 }]),
      );
      expect(mocks.asset.getTimeBuckets).toHaveBeenCalledWith(
        {
          userIds: [authStub.admin.user.id],
        },
        authStub.admin,
      );
    });

    it('should pass bbox options to repository when all bbox fields are provided', async () => {
      mocks.asset.getTimeBuckets.mockResolvedValue([{ timeBucket: 'bucket', count: 1 }]);

      await sut.getTimeBuckets(authStub.admin, {
        bbox: {
          west: -70,
          south: -30,
          east: 120,
          north: 55,
        },
      });

      expect(mocks.asset.getTimeBuckets).toHaveBeenCalledWith(
        {
          userIds: [authStub.admin.user.id],
          bbox: { west: -70, south: -30, east: 120, north: 55 },
        },
        authStub.admin,
      );
    });
  });

  describe('getTimeBucket', () => {
    it('should return the assets for a album time bucket if user has album.read', async () => {
      mocks.access.album.checkOwnerAccess.mockResolvedValue(new Set(['album-id']));
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });

      await expect(sut.getTimeBucket(authStub.admin, { timeBucket: 'bucket', albumId: 'album-id' })).resolves.toEqual(
        json,
      );

      expect(mocks.access.album.checkOwnerAccess).toHaveBeenCalledWith(authStub.admin.user.id, new Set(['album-id']));
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        {
          timeBucket: 'bucket',
          albumId: 'album-id',
        },
        authStub.admin,
      );
    });

    it('should return the assets for a archive time bucket if user has archive.read', async () => {
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          visibility: AssetVisibility.Archive,
          userId: authStub.admin.user.id,
        }),
      ).resolves.toEqual(json);
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        expect.objectContaining({
          timeBucket: 'bucket',
          visibility: AssetVisibility.Archive,
          userIds: [authStub.admin.user.id],
        }),
        authStub.admin,
      );
    });

    it('should include partner shared assets', async () => {
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });
      mocks.partner.getAll.mockResolvedValue([]);

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          visibility: AssetVisibility.Timeline,
          userId: authStub.admin.user.id,
          withPartners: true,
        }),
      ).resolves.toEqual(json);
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        {
          timeBucket: 'bucket',
          visibility: AssetVisibility.Timeline,
          withPartners: true,
          userIds: [authStub.admin.user.id],
        },
        authStub.admin,
      );
    });

    it('should check permissions to read tag', async () => {
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });
      mocks.access.tag.checkOwnerAccess.mockResolvedValue(new Set(['tag-123']));

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          userId: authStub.admin.user.id,
          tagId: 'tag-123',
        }),
      ).resolves.toEqual(json);
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        {
          tagId: 'tag-123',
          timeBucket: 'bucket',
          userIds: [authStub.admin.user.id],
        },
        authStub.admin,
      );
    });

    it('should return the assets for a library time bucket if user has library.read', async () => {
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          userId: authStub.admin.user.id,
        }),
      ).resolves.toEqual(json);
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        expect.objectContaining({
          timeBucket: 'bucket',
          userIds: [authStub.admin.user.id],
        }),
        authStub.admin,
      );
    });

    it('should throw an error if withParners is true and visibility is archive or hidden', async () => {
      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          visibility: AssetVisibility.Archive,
          withPartners: true,
          userId: authStub.admin.user.id,
        }),
      ).rejects.toThrow(BadRequestException);

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          visibility: AssetVisibility.Hidden,
          withPartners: true,
          userId: authStub.admin.user.id,
        }),
      ).rejects.toThrow(BadRequestException);
    });

    it('should default to timeline visibility if withPartners is true and visibility is undefined', async () => {
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });
      mocks.partner.getAll.mockResolvedValue([]);

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          withPartners: true,
          userId: authStub.admin.user.id,
        }),
      ).resolves.toEqual(json);
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        expect.objectContaining({ visibility: AssetVisibility.Timeline, userIds: [authStub.admin.user.id] }),
        authStub.admin,
      );
    });

    it("should default to timeline visibility for another user's timeline", async () => {
      const json = `[{ id: ['asset-id'] }]`;
      mocks.asset.getTimeBucket.mockResolvedValue({ assets: json });
      mocks.access.timeline.checkPartnerAccess.mockResolvedValue(new Set(['partner-id']));

      await expect(sut.getTimeBucket(authStub.admin, { timeBucket: 'bucket', userId: 'partner-id' })).resolves.toEqual(
        json,
      );
      expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
        'bucket',
        { timeBucket: 'bucket', visibility: AssetVisibility.Timeline, userIds: ['partner-id'] },
        authStub.admin,
      );
    });

    it("should throw an error for another user's archived, hidden, trashed or favorite assets", async () => {
      mocks.access.timeline.checkPartnerAccess.mockResolvedValue(new Set(['partner-id']));

      for (const dto of [
        { visibility: AssetVisibility.Archive },
        { visibility: AssetVisibility.Hidden },
        { isTrashed: true },
        { isFavorite: true },
        { isFavorite: false },
      ]) {
        await expect(
          sut.getTimeBucket(authStub.admin, { timeBucket: 'bucket', userId: 'partner-id', ...dto }),
        ).rejects.toThrow(BadRequestException);
      }

      expect(mocks.asset.getTimeBucket).not.toHaveBeenCalled();
    });

    it("should throw an error for another user's locked assets even with an elevated session", async () => {
      mocks.access.timeline.checkPartnerAccess.mockResolvedValue(new Set(['partner-id']));

      await expect(
        sut.getTimeBucket(authStub.adminWithElevatedPermission, {
          timeBucket: 'bucket',
          userId: 'partner-id',
          visibility: AssetVisibility.Locked,
        }),
      ).rejects.toThrow(BadRequestException);
      expect(mocks.asset.getTimeBucket).not.toHaveBeenCalled();
    });

    it('should throw an error if withParners is true and isFavorite is either true or false', async () => {
      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          isFavorite: true,
          withPartners: true,
          userId: authStub.admin.user.id,
        }),
      ).rejects.toThrow(BadRequestException);

      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          isFavorite: false,
          withPartners: true,
          userId: authStub.admin.user.id,
        }),
      ).rejects.toThrow(BadRequestException);
    });

    it('should throw an error if withParners is true and isTrash is true', async () => {
      await expect(
        sut.getTimeBucket(authStub.admin, {
          timeBucket: 'bucket',
          isTrashed: true,
          withPartners: true,
          userId: authStub.admin.user.id,
        }),
      ).rejects.toThrow(BadRequestException);
    });

    it('should throw an error if withPartners is true and visibility is locked', async () => {
      await expect(
        sut.getTimeBucket(authStub.adminWithElevatedPermission, {
          timeBucket: 'bucket',
          visibility: AssetVisibility.Locked,
          withPartners: true,
          userId: authStub.adminWithElevatedPermission.user.id,
        }),
      ).rejects.toThrow(BadRequestException);
    });
  });
});

const viewAs = (viewAsBy: string): AuthDto => ({
  user: authStub.user1.user,
  session: { id: 'view-as-session', hasElevatedPermission: true, explicit: false, viewAsBy },
});

describe('safety net', () => {
  let sut: TimelineService;
  let mocks: ServiceMocks;

  beforeEach(() => {
    ({ sut, mocks } = newTestService(TimelineService));
    mocks.asset.getTimeBuckets.mockResolvedValue([{ timeBucket: '2024-01-01', count: 1 }]);
    mocks.asset.getTimeBucket.mockResolvedValue({ assets: '{"id":["asset-id"]}' });
  });

  it('safety net: an admin gets their own safety-net assets', async () => {
    await expect(sut.getTimeBuckets(authStub.admin, { safetyNet: true })).resolves.toEqual([
      { timeBucket: '2024-01-01', count: 1 },
    ]);
    expect(mocks.asset.getTimeBuckets).toHaveBeenCalledWith(
      { safetyNet: true, visibility: AssetVisibility.Hidden, userIds: [authStub.admin.user.id] },
      authStub.admin,
    );

    await expect(sut.getTimeBucket(authStub.admin, { safetyNet: true, timeBucket: '2024-01-01' })).resolves.toEqual(
      '{"id":["asset-id"]}',
    );
    expect(mocks.asset.getTimeBucket).toHaveBeenCalledWith(
      '2024-01-01',
      expect.objectContaining({
        safetyNet: true,
        visibility: AssetVisibility.Hidden,
        userIds: [authStub.admin.user.id],
      }),
      authStub.admin,
    );
  });

  it("safety net: an admin viewing as a user gets that user's safety-net assets", async () => {
    mocks.user.get.mockResolvedValue(UserFactory.create({ id: authStub.admin.user.id, isAdmin: true }));
    const auth = viewAs(authStub.admin.user.id);

    await sut.getTimeBuckets(auth, { safetyNet: true });

    expect(mocks.user.get).toHaveBeenCalledWith(authStub.admin.user.id, {});
    expect(mocks.asset.getTimeBuckets).toHaveBeenCalledWith(
      { safetyNet: true, visibility: AssetVisibility.Hidden, userIds: [authStub.user1.user.id] },
      auth,
    );
  });

  it('safety net: a non-admin is refused with 403', async () => {
    await expect(sut.getTimeBuckets(authStub.user1, { safetyNet: true })).rejects.toBeInstanceOf(ForbiddenException);
    await expect(
      sut.getTimeBucket(authStub.user1, { safetyNet: true, timeBucket: '2024-01-01' }),
    ).rejects.toBeInstanceOf(ForbiddenException);
    await expect(sut.getTimeBuckets(authStub.adminSharedLink, { safetyNet: true })).rejects.toBeInstanceOf(
      ForbiddenException,
    );

    mocks.user.get.mockResolvedValue(UserFactory.create({ id: authStub.admin.user.id, isAdmin: false }));
    await expect(sut.getTimeBuckets(viewAs(authStub.admin.user.id), { safetyNet: true })).rejects.toBeInstanceOf(
      ForbiddenException,
    );

    await expect(
      sut.getTimeBuckets(authStub.admin, { safetyNet: true, userId: authStub.user1.user.id }),
    ).rejects.toBeInstanceOf(ForbiddenException);

    expect(mocks.asset.getTimeBuckets).not.toHaveBeenCalled();
    expect(mocks.asset.getTimeBucket).not.toHaveBeenCalled();
  });
});
