import { Kysely } from 'kysely';
import { createHash } from 'node:crypto';
import { UploadFailureReportDto } from 'src/dtos/upload-failure.dto.js';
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
import { UploadFailureService } from 'src/services/upload-failure.service.js';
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

const setup = () => newMediumService(UploadFailureService, { database: defaultDatabase, real, mock });
const setupAuth = () => newMediumService(AuthService, { database: defaultDatabase, real, mock });

const report = (overrides: Partial<UploadFailureReportDto> = {}): UploadFailureReportDto => ({
  locked: 2,
  safetyNet: 1,
  reasons: { 'asset not found': 2, network: 1 },
  appVersion: '4.0.0',
  ...overrides,
});

const storedFor = async (userId: string) => {
  const { ctx } = setup();
  const stored = await ctx.get(SystemMetadataRepository).get(SystemMetadataKey.UploadFailureReports);
  return stored?.[userId] ?? [];
};

const reportingRoute = {
  adminRoute: false,
  sharedLinkRoute: false,
  permission: Permission.AssetUpload,
  uri: '/fork/upload-failures',
  method: 'POST',
};

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

it('upload failures medium: phones that report at the same moment all keep their reports', async () => {
  const { sut, ctx } = setup();
  const phones = await Promise.all(Array.from({ length: 5 }, () => ctx.newUser()));

  await Promise.all(phones.map(({ user }) => sut.report(factory.auth({ user: { id: user.id } }), report())));

  const stored = await Promise.all(phones.map(({ user }) => storedFor(user.id)));
  expect(stored.map((reports) => reports.length)).toEqual([1, 1, 1, 1, 1]);
});

it('upload failures medium: a report is stored only under the calling user', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const { user: other } = await ctx.newUser();

  await sut.report(factory.auth({ user: { id: user.id } }), report());

  const stored = await storedFor(user.id);
  expect(stored).toEqual([
    expect.objectContaining({
      id: expect.any(String),
      createdAt: expect.any(String),
      locked: 2,
      safetyNet: 1,
      reasons: { 'asset not found': 2, network: 1 },
      appVersion: '4.0.0',
    }),
  ]);
  await expect(storedFor(other.id)).resolves.toEqual([]);
});

it("upload failures medium: a report never touches another user's reports", async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const { user: other } = await ctx.newUser();
  await sut.report(factory.auth({ user: { id: other.id } }), report({ locked: 7 }));

  await sut.report(factory.auth({ user: { id: user.id } }), report({ locked: 1 }));

  await expect(storedFor(other.id)).resolves.toEqual([expect.objectContaining({ locked: 7 })]);
  await expect(storedFor(user.id)).resolves.toEqual([expect.objectContaining({ locked: 1 })]);
});

it('upload failures medium: keeps only the newest 50 reports per user', async () => {
  const { sut, ctx } = setup();
  const { user } = await ctx.newUser();
  const auth = factory.auth({ user: { id: user.id } });

  for (let locked = 1; locked <= 53; locked++) {
    await sut.report(auth, report({ locked }));
  }

  const stored = await storedFor(user.id);
  expect(stored).toHaveLength(50);
  expect(stored[0]).toEqual(expect.objectContaining({ locked: 4 }));
  expect(stored.at(-1)).toEqual(expect.objectContaining({ locked: 53 }));
  expect(new Set(stored.map(({ id }: { id: string }) => id)).size).toBe(50);
});

it('upload failures medium: an API key with asset upload permission can report for its owner', async () => {
  const { ctx } = setupAuth();
  const { user } = await ctx.newUser();
  const secret = `upload-failures-key-${user.id}`;
  await ctx.get(ApiKeyRepository).create({
    userId: user.id,
    name: 'phone',
    key: sha256(secret),
    permissions: [Permission.AssetUpload],
  });

  const auth = await setupAuth().sut.authenticate({
    headers: { [ImmichHeader.ApiKey]: secret },
    queryParams: {},
    metadata: reportingRoute,
  });
  await setup().sut.report(auth, report({ safetyNet: 4 }));

  expect(auth.apiKey).toBeDefined();
  await expect(storedFor(user.id)).resolves.toEqual([expect.objectContaining({ safetyNet: 4 })]);
});

it('upload failures medium: an API key without asset upload permission is refused', async () => {
  const { ctx } = setupAuth();
  const { user } = await ctx.newUser();
  const secret = `read-only-key-${user.id}`;
  await ctx.get(ApiKeyRepository).create({
    userId: user.id,
    name: 'read only',
    key: sha256(secret),
    permissions: [Permission.AssetRead],
  });

  await expect(
    setupAuth().sut.authenticate({
      headers: { [ImmichHeader.ApiKey]: secret },
      queryParams: {},
      metadata: reportingRoute,
    }),
  ).rejects.toThrow('Missing required permission: asset.upload');
});

it('upload failures medium: a session login can report for its user', async () => {
  const { ctx } = setupAuth();
  const { user } = await ctx.newUser();
  const token = `upload-failures-session-${user.id}`;
  await ctx.newSession({ userId: user.id, token: sha256(token) });

  const auth = await setupAuth().sut.authenticate({
    headers: { authorization: `Bearer ${token}` },
    queryParams: {},
    metadata: reportingRoute,
  });
  await setup().sut.report(auth, report({ locked: 3, safetyNet: 0 }));

  expect(auth.session).toBeDefined();
  await expect(storedFor(user.id)).resolves.toEqual([expect.objectContaining({ locked: 3, safetyNet: 0 })]);
});

it('upload failures medium: the body schema refuses reports that are empty, oversized or carry file names', () => {
  const { schema } = UploadFailureReportDto;
  expect(schema.safeParse(report()).success).toBe(true);
  expect(schema.safeParse(report({ locked: 0, safetyNet: 0 })).success).toBe(false);
  expect(schema.safeParse(report({ locked: -1 })).success).toBe(false);
  expect(schema.safeParse(report({ locked: 1.5 })).success).toBe(false);
  expect(schema.safeParse(report({ reasons: { 'IMG_0001.HEIC': 1 } })).success).toBe(false);
  expect(schema.safeParse(report({ reasons: { network: 0 } })).success).toBe(false);
  expect(
    schema.safeParse(report({ reasons: Object.fromEntries([...'abcdefghijk'].map((letter) => [letter, 1])) })).success,
  ).toBe(false);
  expect(schema.safeParse(report({ appVersion: 'x'.repeat(33) })).success).toBe(false);
  expect(schema.safeParse({ ...report(), fileName: 'IMG_0001.HEIC' }).success).toBe(false);
});
