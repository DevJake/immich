import { ForbiddenException } from '@nestjs/common';
import { Kysely } from 'kysely';
import { SharingDirection } from 'src/enum.js';
import { AccessRepository } from 'src/repositories/access.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { PartnerRepository } from 'src/repositories/partner.repository.js';
import { ResourceRepository } from 'src/repositories/resource.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { PartnerService } from 'src/services/partner.service.js';
import { newMediumService } from 'test/medium.factory.js';
import { factory } from 'test/small.factory.js';
import { getKyselyDB } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

describe('partner sharing off', () => {
  it('partner sharing: creating a partner is refused with 403', async () => {
    const { sut, ctx } = newMediumService(PartnerService, {
      database: defaultDatabase,
      real: [AccessRepository, PartnerRepository, UserRepository],
      mock: [LoggingRepository, ResourceRepository],
    });
    const { user } = await ctx.newUser();
    const { user: partner } = await ctx.newUser();
    const auth = factory.auth({ user });

    const created = sut.create(auth, { sharedWithId: partner.id });

    await expect(created).rejects.toBeInstanceOf(ForbiddenException);
    await expect(created).rejects.toThrow('Partner sharing is disabled on this server');
    await expect(sut.search(auth, { direction: SharingDirection.SharedBy })).resolves.toEqual([]);
  });
});
