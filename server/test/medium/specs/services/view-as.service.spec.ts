import { Kysely } from 'kysely';
import { DateTime } from 'luxon';
import { createHash } from 'node:crypto';
import { AuthType } from 'src/enum';
import { CryptoRepository } from 'src/repositories/crypto.repository';
import { EventRepository } from 'src/repositories/event.repository';
import { LoggingRepository } from 'src/repositories/logging.repository';
import { SessionRepository } from 'src/repositories/session.repository';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository';
import { UserRepository } from 'src/repositories/user.repository';
import { DB } from 'src/schema';
import { AuthService } from 'src/services/auth.service';
import { ViewAsService } from 'src/services/view-as.service';
import { mediumFactory, newMediumService } from 'test/medium.factory';
import { factory } from 'test/small.factory';
import { getKyselyDB } from 'test/utils';

let defaultDatabase: Kysely<DB>;

const sha256 = (value: string) => createHash('sha256').update(value).digest();

const real = [CryptoRepository, SessionRepository, SystemMetadataRepository, UserRepository];
const mock = [LoggingRepository, EventRepository];

const setupViewAs = () => newMediumService(ViewAsService, { database: defaultDatabase, real, mock });
const setupAuth = () => newMediumService(AuthService, { database: defaultDatabase, real, mock });

const startViewAs = async () => {
  const { sut, ctx } = setupViewAs();
  const { user: admin } = await ctx.newUser({ isAdmin: true });
  const { user: target } = await ctx.newUser();
  const adminToken = `admin-${admin.id}`;
  const { session: adminSession } = await ctx.newSession({ userId: admin.id, token: sha256(adminToken) });
  const adminAuth = factory.auth({ user: { id: admin.id, isAdmin: true }, session: { id: adminSession.id } });

  const { token } = await sut.start(adminAuth, target.id, mediumFactory.loginDetails(), adminToken);

  const sessions = ctx.get(SessionRepository);
  const viewAs = await sessions.getViewAs(sha256(token));
  return { ctx, sessions, admin, target, adminAuth, adminSession, adminToken, token, viewAs: viewAs! };
};

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

it('view-as medium: logging out the admin session deletes its view-as session', async () => {
  const { sessions, adminAuth, token, viewAs } = await startViewAs();
  expect(viewAs.id).toBeDefined();

  const { sut, ctx } = setupAuth();
  ctx.getMock(EventRepository).emit.mockResolvedValue();
  await sut.logout(adminAuth, AuthType.Password);

  await expect(sessions.getViewAs(sha256(token))).resolves.toBeUndefined();
  await expect(sessions.getByToken(sha256(token))).resolves.toBeUndefined();
});

describe('view-as session repository', () => {
  it('marks a view-as session with the admin id and leaves an ordinary child session unmarked', async () => {
    const { ctx, sessions, admin, adminSession, token } = await startViewAs();
    const { session: child } = await ctx.newSession({
      userId: admin.id,
      parentId: adminSession.id,
      token: sha256(`child-${adminSession.id}`),
    });

    await expect(sessions.getByToken(sha256(token))).resolves.toEqual(expect.objectContaining({ viewAsBy: admin.id }));
    await expect(sessions.getByToken(sha256(`child-${adminSession.id}`))).resolves.toEqual(
      expect.objectContaining({ id: child.id, viewAsBy: null }),
    );
    await expect(sessions.getViewAs(sha256(`child-${adminSession.id}`))).resolves.toBeUndefined();
  });

  it('finds an expired view-as session by token but no longer resolves it', async () => {
    const { sessions, token, viewAs } = await startViewAs();
    await sessions.update(viewAs.id, { expiresAt: DateTime.now().minus({ minutes: 1 }).toJSDate() });

    await expect(sessions.getByToken(sha256(token))).resolves.toBeUndefined();
    await expect(sessions.getViewAs(sha256(token))).resolves.toEqual(expect.objectContaining({ id: viewAs.id }));
  });

  it("flags view-as sessions in the target's list and keeps them when the target logs out every device", async () => {
    const { ctx, sessions, target, viewAs } = await startViewAs();
    const { session: own } = await ctx.newSession({ userId: target.id });

    const listed = await sessions.getByUserId(target.id);
    expect(listed.find(({ id }) => id === viewAs.id)?.viewAsBy).toEqual(viewAs.viewAsBy);
    expect(listed.find(({ id }) => id === own.id)?.viewAsBy).toBeNull();

    await sessions.invalidateAll({ userId: target.id, excludeId: own.id });

    await expect(sessions.get(viewAs.id)).resolves.toEqual(expect.objectContaining({ viewAsBy: viewAs.viewAsBy }));
  });
});
