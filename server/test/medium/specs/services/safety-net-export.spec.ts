import { Kysely } from 'kysely';
import { execFile } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { chmod, mkdir, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { Server, createServer } from 'node:http';
import { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { promisify } from 'node:util';
import { AssetMediaController } from 'src/controllers/asset-media.controller.js';
import { TimelineController } from 'src/controllers/timeline.controller.js';
import { ViewAsController } from 'src/controllers/view-as.controller.js';
import { AssetType, AssetVisibility } from 'src/enum.js';
import { AccessRepository } from 'src/repositories/access.repository.js';
import { ApiKeyRepository } from 'src/repositories/api-key.repository.js';
import { AssetRepository } from 'src/repositories/asset.repository.js';
import { ConfigRepository } from 'src/repositories/config.repository.js';
import { CryptoRepository } from 'src/repositories/crypto.repository.js';
import { EventRepository } from 'src/repositories/event.repository.js';
import { LoggingRepository } from 'src/repositories/logging.repository.js';
import { PartnerRepository } from 'src/repositories/partner.repository.js';
import { SessionRepository } from 'src/repositories/session.repository.js';
import { SharedLinkRepository } from 'src/repositories/shared-link.repository.js';
import { SystemMetadataRepository } from 'src/repositories/system-metadata.repository.js';
import { UserRepository } from 'src/repositories/user.repository.js';
import { DB } from 'src/schema/index.js';
import { AssetMediaService } from 'src/services/asset-media.service.js';
import { AuthService } from 'src/services/auth.service.js';
import { TimelineService } from 'src/services/timeline.service.js';
import { ViewAsService } from 'src/services/view-as.service.js';
import { newMediumService } from 'test/medium.factory.js';
import { controllerSetup, getKyselyDB } from 'test/utils.js';

let defaultDatabase: Kysely<DB>;

beforeAll(async () => {
  defaultDatabase = await getKyselyDB();
});

const exportScript = resolve(import.meta.dirname, '../../../../../scripts/fork/safety-net-export.sh');

const newCurlRecorder = async (dir: string) => {
  const bin = join(dir, 'bin');
  const log = join(dir, 'curl-arguments.log');
  await mkdir(bin);
  const { stdout } = await promisify(execFile)('bash', ['-c', 'command -v curl']);
  const realCurl = stdout.trim();
  await writeFile(join(bin, 'curl'), `#!/usr/bin/env bash\nprintf '%s\\n' "$*" >> '${log}'\nexec '${realCurl}' "$@"\n`);
  await chmod(join(bin, 'curl'), 0o755);
  return { bin, log };
};

describe('safety net export', () => {
  it('safety net restore: the export script downloads every safety-net asset of a user', async () => {
    const files = await mkdtemp(join(tmpdir(), 'safety-net-restore-'));
    const mock = [LoggingRepository, EventRepository];
    const timeline = newMediumService(TimelineService, {
      database: defaultDatabase,
      real: [AssetRepository, AccessRepository, PartnerRepository, UserRepository],
      mock: [LoggingRepository],
    });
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
      const { asset } = await ctx.newAsset({
        ownerId: target.id,
        originalPath,
        originalFileName: name,
        localDateTime: new Date('2024-03-05'),
        ...dto,
      });
      await ctx.newExif({ assetId: asset.id, make: 'Apple' });
      return asset;
    };
    const burstFrame = await newFileAsset('IMG_0001.JPG', { visibility: AssetVisibility.Hidden });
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
    const safetyNetMotionPart = await newFileAsset('IMG_0005.MOV', {
      visibility: AssetVisibility.Hidden,
      type: AssetType.Video,
    });
    const safetyNetLivePhoto = await newFileAsset('IMG_0005.HEIC', {
      visibility: AssetVisibility.Hidden,
      livePhotoVideoId: safetyNetMotionPart.id,
    });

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
    const viewAsTokens: string[] = [];
    const server = createServer((request, response) => {
      request.url = request.url?.replace(/^\/api/, '');
      response.on('finish', () => {
        const cookies = response.getHeader('set-cookie');
        for (const cookie of [cookies ?? []].flat()) {
          const token = /^immich_access_token=([^;]+)/.exec(String(cookie))?.[1];
          if (token) {
            viewAsTokens.push(token);
          }
        }
      });
      nest.emit('request', request, response);
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address() as AddressInfo;
    const out = join(files, 'restored');
    const curl = await newCurlRecorder(files);

    try {
      const scriptArguments = [
        exportScript,
        '--server',
        `http://127.0.0.1:${port}`,
        '--user',
        target.id,
        '--out',
        out,
      ];
      expect(scriptArguments.join(' ')).not.toContain(adminToken);
      const { stdout } = await promisify(execFile)('bash', scriptArguments, {
        env: { ...process.env, PATH: `${curl.bin}:${process.env.PATH}`, IMMICH_SESSION_TOKEN: adminToken },
      });

      expect(stdout).toContain('3 safety-net assets and 1 live photo videos: 4 saved');
      const restored = await readdir(out);
      expect(restored.toSorted()).toEqual(
        [
          `${burstFrame.id}-IMG_0001.JPG`,
          `${sharedAlbumItem.id}-IMG_0002.HEIC`,
          `${safetyNetLivePhoto.id}-IMG_0005.HEIC`,
          `${safetyNetMotionPart.id}-IMG_0005.MOV`,
        ].toSorted(),
      );
      await expect(readFile(join(out, `${burstFrame.id}-IMG_0001.JPG`), 'utf8')).resolves.toBe('bytes of IMG_0001.JPG');
      await expect(readFile(join(out, `${safetyNetMotionPart.id}-IMG_0005.MOV`), 'utf8')).resolves.toBe(
        'bytes of IMG_0005.MOV',
      );
      const targetSessions = await ctx.get(SessionRepository).getByUserId(target.id);
      expect(targetSessions).toEqual([]);

      const curlArguments = await readFile(curl.log, 'utf8');
      expect(viewAsTokens).toHaveLength(1);
      for (const secret of [adminToken, ...viewAsTokens]) {
        expect(curlArguments).not.toContain(secret);
      }
    } finally {
      await new Promise((resolve) => server.close(resolve));
      await app.close();
      await rm(files, { recursive: true, force: true });
    }
  });

  const runScript = async (args: string[], env: Record<string, string> = {}) => {
    const dir = await mkdtemp(join(tmpdir(), 'safety-net-argv-'));
    const curl = await newCurlRecorder(dir);
    try {
      const result = await promisify(execFile)('bash', [exportScript, ...args], {
        env: { ...process.env, PATH: `${curl.bin}:${process.env.PATH}`, ...env },
      }).then(
        ({ stdout, stderr }) => ({ code: 0, stdout, stderr }),
        (error: { code: number; stdout: string; stderr: string }) => error,
      );
      const curlCalls = await readFile(curl.log, 'utf8').catch(() => '');
      return { ...result, curlCalls, dir };
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  };

  it.each(['--session', '--api-key'])('refuses a secret given on the command line with %s', async (flag) => {
    const { code, stderr, curlCalls } = await runScript([
      '--server',
      'http://127.0.0.1:9',
      flag,
      'secret-on-the-command-line',
    ]);

    expect(code).toBe(2);
    expect(stderr).toContain(`${flag} is no longer accepted`);
    expect(stderr).toMatch(/IMMICH_(SESSION_TOKEN|API_KEY)/);
    expect(stderr).toContain(`${flag}-file`);
    expect(curlCalls).toBe('');
  });

  it('refuses a secret file that other users can read', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'safety-net-secret-'));
    const secretFile = join(dir, 'session');
    await writeFile(secretFile, 'secret-in-a-loose-file\n');
    await chmod(secretFile, 0o644);
    try {
      const { code, stderr, curlCalls } = await runScript([
        '--server',
        'http://127.0.0.1:9',
        '--session-file',
        secretFile,
      ]);

      expect(code).toBe(2);
      expect(stderr).toContain('chmod 600');
      expect(curlCalls).toBe('');
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });

  it('reads the session token from a mode 600 file and keeps it out of curl arguments', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'safety-net-secret-'));
    const secretFile = join(dir, 'session');
    await writeFile(secretFile, 'secret-in-a-private-file\n');
    await chmod(secretFile, 0o600);
    try {
      const { code, stderr, curlCalls } = await runScript([
        '--server',
        'http://127.0.0.1:9',
        '--session-file',
        secretFile,
        '--list-only',
      ]);

      expect(code).not.toBe(0);
      expect(stderr).toContain('request failed');
      expect(curlCalls).toContain('timeline/buckets');
      expect(curlCalls).not.toContain('secret-in-a-private-file');
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });
});
