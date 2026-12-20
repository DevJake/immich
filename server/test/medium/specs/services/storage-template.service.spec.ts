import { Kysely } from 'kysely';
import { AssetType, AssetVisibility, JobStatus } from 'src/enum.js';
import { AssetJobRepository } from 'src/repositories/asset-job.repository.js';
import { AssetRepository } from 'src/repositories/asset.repository.js';
import { ConfigRepository } from 'src/repositories/config.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { StorageRepository } from 'src/repositories/storage.repository.js';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { StorageTemplateService } from 'src/services/storage-template.service.js';
import { clearConfigCache } from 'src/utils/config.js';
import { newMediumService } from 'test/medium.factory.js';
import { getKyselyDB } from 'test/utils.js';

let database: Kysely<DB>;

const setup = () => {
  const { sut, ctx } = newMediumService(StorageTemplateService, {
    database,
    real: [AssetRepository, AssetJobRepository, ConfigRepository, SystemMetadataRepository, UserRepository],
    mock: [LoggingRepository, StorageRepository],
  });

  return { sut, ctx };
};

const enableStorageTemplate = async (ctx: ReturnType<typeof setup>['ctx']) => {
  const config = await ctx.getConfig({ withCache: false });
  await ctx.updateConfig({ ...config, storageTemplate: { ...config.storageTemplate, enabled: true } });
  clearConfigCache();
};

beforeAll(async () => {
  database = await getKyselyDB();
});

describe(StorageTemplateService.name, () => {
  describe('handleMigrationSingle', () => {
    it('should skip a hidden live photo motion part so its upload job chain continues to video encoding', async () => {
      const { sut, ctx } = setup();
      await enableStorageTemplate(ctx);
      const { user } = await ctx.newUser();
      const { asset: motionAsset } = await ctx.newAsset({
        ownerId: user.id,
        type: AssetType.Video,
        visibility: AssetVisibility.Hidden,
        originalFileName: 'IMG_0001.mov',
      });
      await ctx.newExif({ assetId: motionAsset.id, fileSizeInByte: 1 });
      await ctx.newAsset({ ownerId: user.id, livePhotoVideoId: motionAsset.id });

      await expect(sut.handleMigrationSingle({ id: motionAsset.id })).resolves.toBe(JobStatus.Skipped);

      expect(ctx.getMock(StorageRepository).rename).not.toHaveBeenCalled();
      expect(ctx.getMock(StorageRepository).copyFile).not.toHaveBeenCalled();
    });
  });
});
