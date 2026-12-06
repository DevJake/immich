import { Kysely } from 'kysely';
import { DateTime } from 'luxon';
import { createHash } from 'node:crypto';
import { AuthType } from 'src/enum.js';
import { CryptoRepository } from 'src/repositories/crypto.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { SessionRepository } from 'src/repositories/session.repository.js';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { AuthService } from 'src/services/auth.service.js';
import { ViewAsService } from 'src/services/view-as.service.js';
import { mediumFactory, newMediumService } from 'test/medium.factory.js';
import { factory } from 'test/small.factory.js';
import { getKyselyDB } from 'test/utils.js';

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

it("view-as medium: exit with another user's live token does not restore the admin", async () => {
  const { ctx, adminToken, viewAs } = await startViewAs();
  const { user: other } = await ctx.newUser();
  const otherToken = `other-${other.id}`;
  await ctx.newSession({ userId: other.id, token: sha256(otherToken) });
  const { sut } = setupViewAs();

  await expect(sut.exit(adminToken, otherToken, mediumFactory.loginDetails())).resolves.toEqual({
    restoredToken: null,
  });
  await expect(ctx.get(SessionRepository).get(viewAs.id)).resolves.toBeDefined();
});

it('view-as medium: exit restores the admin from an expired view-as session', async () => {
  const { sessions, adminToken, token, viewAs } = await startViewAs();
  await sessions.update(viewAs.id, { expiresAt: DateTime.now().minus({ minutes: 1 }).toJSDate() });
  const { sut, ctx } = setupViewAs();
  ctx.getMock(EventRepository).emit.mockResolvedValue();

  await expect(sut.exit(adminToken, token, mediumFactory.loginDetails())).resolves.toEqual({
    restoredToken: adminToken,
  });
  await expect(sessions.get(viewAs.id)).resolves.toBeUndefined();
});

it('view-as medium: logging out a view-as session ends its admin session too', async () => {
  const { sessions, target, adminSession, adminToken, token, viewAs } = await startViewAs();
  const { sut, ctx } = setupAuth();
  ctx.getMock(EventRepository).emit.mockResolvedValue();
  const viewAsAuth = factory.auth({ user: { id: target.id }, session: { id: viewAs.id } });
  viewAsAuth.session = { ...viewAsAuth.session!, viewAsBy: viewAs.viewAsBy };

  await sut.logout(viewAsAuth, AuthType.Password);

  await expect(sessions.getViewAs(sha256(token))).resolves.toBeUndefined();
  await expect(sessions.get(adminSession.id)).resolves.toBeUndefined();
  await expect(sessions.getByToken(sha256(adminToken))).resolves.toBeUndefined();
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
