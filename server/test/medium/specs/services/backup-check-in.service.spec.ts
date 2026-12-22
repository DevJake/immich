import { Kysely } from 'kysely';
import { createHash } from 'node:crypto';
import { BackupCheckInDto } from 'src/dtos/backup-check-in.dto.js';
import { ImmichHeader, Permission, SystemMetadataKey } from 'src/enum.js';
import { ApiKeyRepository } from 'src/repositories/api-key.repository.js';
import { CryptoRepository } from 'src/repositories/crypto.repository.js';
import { DatabaseRepository } from 'src/repositories/database.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { SessionRepository } from 'src/repositories/session.repository.js';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { AuthService } from 'src/services/auth.service.js';
import { BackupCheckInService } from 'src/services/backup-check-in.service.js';
import { newMediumService } from 'test/medium.factory.js';
import { factory } from 'test/small.factory.js';
import { getKyselyDB } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;

const sha256 = (value: string) => createHash('sha256').update(value).digest();

const real = [
  ApiKeyRepository,
  CryptoRepository,
  DatabaseRepository,
  SessionRepository,
  SystemMetadataRepository,
  UserRepository,
];
const mock = [LoggingRepository, EventRepository];

const setup = () => newMediumService(BackupCheckInService, { database: defaultDatabase, real, mock });
const setupAuth = () => newMediumService(AuthService, { database: defaultDatabase, real, mock });

const checkIn = (overrides: Partial<BackupCheckInDto> = {}): BackupCheckInDto => ({
  appVersion: '4.0.0',
  lastUploadAt: '2026-12-20T10:00:00.000Z',
  waitingCount: 12,
  backgroundRefreshAvailable: true,
  lowPowerMode: false,
  photoAccess: 'full',
  ...overrides,
});

const latestFor = async (userId: string) => {
  const { sut } = setup();
  const all = await sut.getAll();
  return all.find((stored) => stored.userId === userId);
};

const checkInRoute = {
  adminRoute: false,
  sharedLinkRoute: false,
  permission: Permission.AssetUpload,
  uri: '/fork/backup-check-ins',
  method: 'POST',
};

const listRoute = {
  adminRoute: true,
  sharedLinkRoute: false,
  permission: Permission.AdminUserRead,
  uri: '/fork/backup-check-ins',
  method: 'GET',
};

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

afterEach(() => {
  vi.useRealTimers();
});

it('backup check-ins medium: files the server refuses are recorded, and an older app that omits them counts none', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const auth = factory.auth({ user: { id: user.id } });

  await sut.checkIn(auth, checkIn({ refusedCount: 3 }));
  await expect(latestFor(user.id)).resolves.toMatchObject({ refusedCount: 3 });

  await sut.checkIn(auth, checkIn());
  await expect(latestFor(user.id)).resolves.toMatchObject({ refusedCount: 0 });
});

it('backup check-ins medium: Live Photos without their video are recorded, and an older app that omits them counts none', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const auth = factory.auth({ user: { id: user.id } });

  await sut.checkIn(auth, checkIn({ missingVideoCount: 8 }));
  await expect(latestFor(user.id)).resolves.toMatchObject({ missingVideoCount: 8 });

  await sut.checkIn(auth, checkIn());
  await expect(latestFor(user.id)).resolves.toMatchObject({ missingVideoCount: 0 });
});

it('backup check-ins medium: private items still waiting are recorded, and an older app that omits them counts none', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const auth = factory.auth({ user: { id: user.id } });

  await sut.checkIn(auth, checkIn({ privateWaitingCount: 4 }));
  await expect(latestFor(user.id)).resolves.toMatchObject({ privateWaitingCount: 4 });

  await sut.checkIn(auth, checkIn());
  await expect(latestFor(user.id)).resolves.toMatchObject({ privateWaitingCount: 0 });
});

it('backup check-ins medium: phones that check in at the same moment are all recorded', async () => {
  const { sut, ctx } = setup();
  const phones = await Promise.all(Array.from({ length: 5 }, () => ctx.newUser()));

  await Promise.all(phones.map(({ user }) => sut.checkIn(factory.auth({ user: { id: user.id } }), checkIn())));

  const stored = await Promise.all(phones.map(({ user }) => latestFor(user.id)));
  expect(stored.every(Boolean)).toBe(true);
});

it('backup check-ins medium: the latest check-in replaces the last one, only for the calling user', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const { user: other } = await ctx.newUser();
  await sut.checkIn(factory.auth({ user: { id: other.id } }), checkIn({ waitingCount: 99 }));

  await sut.checkIn(factory.auth({ user: { id: user.id } }), checkIn({ waitingCount: 5 }));
  await sut.checkIn(factory.auth({ user: { id: user.id } }), checkIn({ waitingCount: 3, photoAccess: 'limited' }));

  await expect(latestFor(user.id)).resolves.toEqual({
    userId: user.id,
    receivedAt: expect.any(String),
    lowPowerModeSince: null,
    appVersion: '4.0.0',
    lastUploadAt: '2026-12-20T10:00:00.000Z',
    waitingCount: 3,
    privateWaitingCount: 0,
    refusedCount: 0,
    missingVideoCount: 0,
    backgroundRefreshAvailable: true,
    lowPowerMode: false,
    photoAccess: 'limited',
  });
  await expect(latestFor(other.id)).resolves.toEqual(expect.objectContaining({ waitingCount: 99 }));
  const stored = await ctx.get(SystemMetadataRepository).get(SystemMetadataKey.BackupCheckIns);
  expect(Object.keys(stored ?? {})).toEqual(expect.arrayContaining([user.id, other.id]));
});

it('backup check-ins medium: Low Power Mode keeps the time it was first reported until it is off', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const auth = factory.auth({ user: { id: user.id } });
  vi.useFakeTimers({ toFake: ['Date'] });

  vi.setSystemTime(new Date('2026-12-20T08:00:00.000Z'));
  await sut.checkIn(auth, checkIn({ lowPowerMode: true }));
  vi.setSystemTime(new Date('2026-12-21T09:00:00.000Z'));
  await sut.checkIn(auth, checkIn({ lowPowerMode: true }));
  await expect(latestFor(user.id)).resolves.toEqual(
    expect.objectContaining({ lowPowerModeSince: '2026-12-20T08:00:00.000Z', receivedAt: '2026-12-21T09:00:00.000Z' }),
  );

  vi.setSystemTime(new Date('2026-12-21T10:00:00.000Z'));
  await sut.checkIn(auth, checkIn({ lowPowerMode: false }));
  await expect(latestFor(user.id)).resolves.toEqual(expect.objectContaining({ lowPowerModeSince: null }));

  vi.setSystemTime(new Date('2026-12-21T11:00:00.000Z'));
  await sut.checkIn(auth, checkIn({ lowPowerMode: true }));
  await expect(latestFor(user.id)).resolves.toEqual(
    expect.objectContaining({ lowPowerModeSince: '2026-12-21T11:00:00.000Z' }),
  );
});

it('backup check-ins medium: an API key with asset upload permission checks in for its owner', async () => {
  const { ctx } = setupAuth();
  const { user } = await ctx.newUser();
  const secret = `check-in-key-${user.id}`;
  await ctx.get(ApiKeyRepository).create({
    userId: user.id,
    name: 'phone',
    key: sha256(secret),
    permissions: [Permission.AssetUpload],
  });

  const auth = await setupAuth().sut.authenticate({
    headers: { [ImmichHeader.ApiKey]: secret },
    queryParams: {},
    metadata: checkInRoute,
  });
  await setup().sut.checkIn(auth, checkIn({ waitingCount: 42 }));

  await expect(latestFor(user.id)).resolves.toEqual(expect.objectContaining({ waitingCount: 42 }));
});

it('backup check-ins medium: only an admin may list check-ins', async () => {
  const { ctx } = setupAuth();
  const { user } = await ctx.newUser({ isAdmin: false });
  const { user: admin } = await ctx.newUser({ isAdmin: true });
  const token = `check-in-session-${user.id}`;
  const adminToken = `check-in-session-${admin.id}`;
  await ctx.newSession({ userId: user.id, token: sha256(token) });
  await ctx.newSession({ userId: admin.id, token: sha256(adminToken) });

  await expect(
    setupAuth().sut.authenticate({
      headers: { authorization: `Bearer ${token}` },
      queryParams: {},
      metadata: listRoute,
    }),
  ).rejects.toThrow('Forbidden');
  const adminAuth = await setupAuth().sut.authenticate({
    headers: { authorization: `Bearer ${adminToken}` },
    queryParams: {},
    metadata: listRoute,
  });
  expect(adminAuth.user.id).toBe(admin.id);
});

it('backup check-ins medium: the body schema refuses private counts and bad values', () => {
  const { schema } = BackupCheckInDto;
  expect(schema.safeParse(checkIn()).success).toBe(true);
  expect(schema.safeParse(checkIn({ lastUploadAt: null })).success).toBe(true);
  expect(schema.safeParse({ ...checkIn(), lockedCount: 2 }).success).toBe(false);
  expect(schema.safeParse(checkIn({ waitingCount: -1 })).success).toBe(false);
  expect(schema.safeParse(checkIn({ waitingCount: 1.5 })).success).toBe(false);
  expect(schema.safeParse({ ...checkIn(), photoAccess: 'partial' }).success).toBe(false);
  expect(schema.safeParse(checkIn({ lastUploadAt: 'yesterday' })).success).toBe(false);
  expect(schema.safeParse(checkIn({ appVersion: 'x'.repeat(33) })).success).toBe(false);
});
