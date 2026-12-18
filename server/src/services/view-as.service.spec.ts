import { BadRequestException, ForbiddenException } from '@nestjs/common';
import { DateTime } from 'luxon';
import request from 'supertest';
import { LOGIN_URL } from 'src/constants.js';
import { AuthController } from 'src/controllers/auth.controller.js';
import { ViewAsController } from 'src/controllers/view-as.controller.js';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { AuthType, ImmichCookie } from 'src/enum.js';
import { AuthService, LoginDetails } from 'src/services/auth.service.js';
import { SessionService } from 'src/services/session.service.js';
import { ViewAsService } from 'src/services/view-as.service.js';
import { VIEW_AS_READ_ONLY, isViewAsAllowedRequest } from 'src/utils/view-as.js';
import { AuthFactory } from 'test/factories/auth.factory.js';
import { SessionFactory } from 'test/factories/session.factory.js';
import { UserFactory } from 'test/factories/user.factory.js';
import { newUuid } from 'test/small.factory.js';
import { ControllerContext, controllerSetup, mockBaseService, newTestService } from 'test/utils.js';

const loginDetails: LoginDetails = {
  isSecure: false,
  clientIp: '203.0.113.7',
  deviceType: 'Firefox',
  deviceOS: 'Linux',
  appVersion: null,
};

const hashed = (token: string) => Buffer.from(`${token} (hashed)`);

const adminSetup = () => {
  const adminSessionId = newUuid();
  const adminAuth = AuthFactory.from({ isAdmin: true }).session({ id: adminSessionId }).build();
  const target = UserFactory.create({ isAdmin: false });
  return { adminAuth, adminSessionId, target };
};

const startService = () => {
  const { sut, mocks } = newTestService(ViewAsService);
  const { adminAuth, adminSessionId, target } = adminSetup();
  mocks.user.get.mockResolvedValue(target as any);
  mocks.session.getByToken.mockResolvedValue({
    id: adminSessionId,
    user: adminAuth.user,
    viewAsBy: null,
  } as any);
  mocks.session.create.mockImplementation((dto) => Promise.resolve({ ...SessionFactory.create(), ...dto } as any));
  return { sut, mocks, adminAuth, adminSessionId, target };
};

const viewAsAuth = (adminId: string) =>
  AuthFactory.from({ isAdmin: false })
    .session({ id: newUuid(), hasElevatedPermission: true, viewAsBy: adminId })
    .build();

const sessionRow = (overrides: Record<string, unknown> = {}) => ({
  id: newUuid(),
  updatedAt: DateTime.now().minus({ hours: 3 }).toJSDate(),
  user: UserFactory.create({ isAdmin: false }),
  pinExpiresAt: DateTime.now().plus({ minutes: 2 }).toJSDate(),
  appVersion: 'old-version',
  viewAsBy: null as string | null,
  ...overrides,
});

const authenticate = (sut: AuthService, method: string, uri: string) =>
  sut.authenticate({
    headers: { authorization: 'Bearer view-as-token', 'user-agent': 'immich-android/9.9.9' },
    queryParams: {},
    metadata: { adminRoute: false, sharedLinkRoute: false, uri, method },
  });

const exitService = (
  viewAs: { expiresAt: Date; parentId?: string } | undefined,
  admin: { isAdmin: boolean; viewAsBy?: string } | null,
) => {
  const { sut, mocks } = newTestService(ViewAsService);
  const adminId = newUuid();
  const adminSessionId = newUuid();
  const viewAsSessionId = newUuid();
  const targetId = newUuid();
  mocks.session.getViewAs.mockResolvedValue(
    viewAs && {
      id: viewAsSessionId,
      userId: targetId,
      expiresAt: viewAs.expiresAt,
      parentId: viewAs.parentId ?? adminSessionId,
      viewAsBy: adminId,
    },
  );
  mocks.session.getByToken.mockResolvedValue(
    admin
      ? ({
          id: adminSessionId,
          user: { ...UserFactory.create({ isAdmin: admin.isAdmin }), id: adminId },
          viewAsBy: admin.viewAsBy ?? null,
        } as any)
      : undefined,
  );
  mocks.session.delete.mockResolvedValue();
  return { sut, mocks, adminId, adminSessionId, viewAsSessionId, targetId };
};

const withController = async (service: ViewAsService, run: (ctx: ControllerContext) => Promise<void>) => {
  const ctx = await controllerSetup(ViewAsController, [{ provide: ViewAsService, useValue: service }]);
  try {
    await run(ctx);
  } finally {
    await ctx.close();
  }
};

const setCookies = (headers: Record<string, unknown>) => (headers['set-cookie'] ?? []) as string[];
const cookieNamed = (cookies: string[], name: string) => cookies.find((cookie) => cookie.startsWith(`${name}=`));

it('view-as start: creates a child session for the target with a one-hour expiry and an elevated PIN', async () => {
  const { sut, mocks, adminAuth, adminSessionId, target } = startService();
  const before = DateTime.now();

  const result = await sut.start(adminAuth, target.id, loginDetails, 'admin-token');

  expect(mocks.session.getByToken).toHaveBeenCalledWith(hashed('admin-token'));
  const created = mocks.session.create.mock.calls[0][0];
  expect(created).toEqual(
    expect.objectContaining({ userId: target.id, parentId: adminSessionId, token: hashed(result.token) }),
  );
  const expiresAt = DateTime.fromJSDate(created.expiresAt as Date);
  expect(expiresAt.diff(before, 'minutes').minutes).toBeGreaterThanOrEqual(60);
  expect(expiresAt.diff(DateTime.now(), 'minutes').minutes).toBeLessThanOrEqual(60);
  expect(created.pinExpiresAt).toEqual(created.expiresAt);
  expect(result).toEqual({
    token: expect.any(String),
    returnToken: 'admin-token',
    user: { id: target.id, name: target.name },
  });
});

it('view-as start: sets the view-as and return cookies', async () => {
  const { sut, adminAuth, target } = startService();
  await withController(sut, async (ctx) => {
    ctx.authenticate.mockResolvedValue(adminAuth);
    const { status, headers, body } = await request(ctx.getHttpServer())
      .post(`/admin/users/${target.id}/view-as`)
      .set('Cookie', `${ImmichCookie.AccessToken}=admin-token`);

    expect(status).toBe(200);
    expect(body).toEqual({ user: { id: target.id, name: target.name } });
    const cookies = setCookies(headers);
    expect(cookieNamed(cookies, ImmichCookie.AccessToken)).toMatch(/HttpOnly/);
    expect(cookieNamed(cookies, ImmichCookie.AccessToken)).not.toContain('admin-token');
    expect(cookieNamed(cookies, ImmichCookie.AuthType)).toContain(`${ImmichCookie.AuthType}=${AuthType.Password}`);
    expect(cookieNamed(cookies, ImmichCookie.IsAuthenticated)).toContain('=true');
    const returnCookie = cookieNamed(cookies, ImmichCookie.ViewAsReturn);
    expect(returnCookie).toContain(`${ImmichCookie.ViewAsReturn}=admin-token`);
    expect(returnCookie).toContain('Path=/api/view-as/exit');
    expect(returnCookie).toContain('Max-Age=3600');
    expect(returnCookie).toMatch(/HttpOnly/);
  });
});

it('view-as start: refuses a non-admin caller', async () => {
  const { sut, mocks, target } = startService();
  const auth = AuthFactory.from({ isAdmin: false }).session().build();

  await expect(sut.start(auth, target.id, loginDetails, 'token')).rejects.toBeInstanceOf(ForbiddenException);
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: refuses an API key caller', async () => {
  const { sut, mocks, target } = startService();
  const auth = AuthFactory.from({ isAdmin: true }).apiKey().build();

  await expect(sut.start(auth, target.id, loginDetails, 'token')).rejects.toBeInstanceOf(ForbiddenException);
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: refuses a caller already in view-as', async () => {
  const { sut, mocks, target } = startService();
  const auth = AuthFactory.from({ isAdmin: true })
    .session({ viewAsBy: newUuid(), hasElevatedPermission: true })
    .build();

  await expect(sut.start(auth, target.id, loginDetails, 'token')).rejects.toBeInstanceOf(ForbiddenException);
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: refuses an admin target', async () => {
  const { sut, mocks, adminAuth } = startService();
  const otherAdmin = UserFactory.create({ isAdmin: true });
  mocks.user.get.mockResolvedValue(otherAdmin as any);

  await expect(sut.start(adminAuth, otherAdmin.id, loginDetails, 'admin-token')).rejects.toBeInstanceOf(
    BadRequestException,
  );
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: refuses the caller as target', async () => {
  const { sut, mocks, adminAuth } = startService();
  mocks.user.get.mockResolvedValue({ ...UserFactory.create({ isAdmin: false }), id: adminAuth.user.id } as any);

  await expect(sut.start(adminAuth, adminAuth.user.id, loginDetails, 'admin-token')).rejects.toBeInstanceOf(
    BadRequestException,
  );
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: refuses a deleted or missing target', async () => {
  const { sut, mocks, adminAuth, target } = startService();
  mocks.user.get.mockResolvedValueOnce({ ...target, deletedAt: new Date() } as any);
  await expect(sut.start(adminAuth, target.id, loginDetails, 'admin-token')).rejects.toBeInstanceOf(
    BadRequestException,
  );

  mocks.user.get.mockResolvedValueOnce(undefined);
  await expect(sut.start(adminAuth, newUuid(), loginDetails, 'admin-token')).rejects.toBeInstanceOf(
    BadRequestException,
  );
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: refuses a token that is not the caller session', async () => {
  const { sut, mocks, adminAuth, target } = startService();
  mocks.session.getByToken.mockResolvedValue({ id: newUuid(), user: adminAuth.user, viewAsBy: null } as any);

  await expect(sut.start(adminAuth, target.id, loginDetails, 'other-token')).rejects.toBeInstanceOf(
    BadRequestException,
  );
  expect(mocks.session.create).not.toHaveBeenCalled();
});

it('view-as start: logs admin, target, session and client ip', async () => {
  const { sut, mocks, adminAuth, target } = startService();
  const sessionId = newUuid();
  mocks.session.create.mockImplementation((dto) =>
    Promise.resolve({ ...SessionFactory.create(), ...dto, id: sessionId } as any),
  );

  await sut.start(adminAuth, target.id, loginDetails, 'admin-token');

  expect(mocks.logger.log).toHaveBeenCalledWith(
    `view-as start admin=${adminAuth.user.id} target=${target.id} session=${sessionId} ip=203.0.113.7`,
  );
});

it('view-as gate: allows GET and HEAD', () => {
  expect(isViewAsAllowedRequest('GET', '/api/assets/123')).toBe(true);
  expect(isViewAsAllowedRequest('HEAD', '/api/assets/123/original')).toBe(true);
  expect(isViewAsAllowedRequest('get', '/api/timeline/buckets')).toBe(true);
  expect(isViewAsAllowedRequest('GET', '/api/uploads/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c')).toBe(false);
  expect(isViewAsAllowedRequest('HEAD', '/api/Uploads/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c/')).toBe(false);
  expect(isViewAsAllowedRequest('GET', '/api/uploads')).toBe(false);
  expect(isViewAsAllowedRequest('GET', '/api/uploadsx')).toBe(true);
});

it('view-as gate: allows the read-only POST allowlist', () => {
  for (const path of [
    '/search/metadata',
    '/search/smart',
    '/search/statistics',
    '/search/random',
    '/search/large-assets',
    '/download/info',
    '/download/archive',
    '/auth/validateToken',
    '/view-as/exit',
  ]) {
    expect(isViewAsAllowedRequest('POST', `/api${path}`)).toBe(true);
    expect(isViewAsAllowedRequest('POST', `/api${path}?key=value`)).toBe(true);
  }

  expect(isViewAsAllowedRequest('POST', '/api/search/metadata/extra')).toBe(false);
  expect(isViewAsAllowedRequest('PUT', '/api/search/metadata')).toBe(false);
});

it('view-as gate: refuses asset update, album create, upload, pin change, session delete, preferences update and memory update', () => {
  const writes: Array<[string, string]> = [
    ['PUT', '/api/assets/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c'],
    ['PUT', '/api/assets'],
    ['POST', '/api/albums'],
    ['POST', '/api/assets'],
    ['PUT', '/api/auth/pin-code'],
    ['DELETE', '/api/sessions'],
    ['DELETE', '/api/sessions/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c'],
    ['PUT', '/api/users/me/preferences'],
    ['PUT', '/api/memories/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c'],
    ['PATCH', '/api/assets/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c'],
    ['POST', '/api/auth/logout'],
  ];

  for (const [method, path] of writes) {
    expect(isViewAsAllowedRequest(method, path), `${method} ${path}`).toBe(false);
  }
});

it('view-as auth: a view-as session resolves with viewAsBy set to the admin id', async () => {
  const { sut, mocks } = newTestService(AuthService);
  const adminId = newUuid();
  const row = sessionRow({ viewAsBy: adminId });
  mocks.session.getByToken.mockResolvedValue(row as any);

  const auth = await authenticate(sut, 'GET', '/api/assets');

  expect(auth.user).toEqual(row.user);
  expect(auth.session).toEqual({ id: row.id, hasElevatedPermission: true, explicit: true, viewAsBy: adminId });
});

it('view-as auth: an ordinary child session has no viewAsBy', async () => {
  const { sut, mocks } = newTestService(AuthService);
  const row = sessionRow({ pinExpiresAt: null, updatedAt: new Date(), appVersion: '9.9.9' });
  mocks.session.getByToken.mockResolvedValue(row as any);

  const auth = await authenticate(sut, 'PUT', '/api/assets');

  expect(auth.session).toStrictEqual({ id: row.id, hasElevatedPermission: false, explicit: true });
});

it('view-as auth: validateSession does not extend the pin or update device fields for a view-as session', async () => {
  const { sut, mocks } = newTestService(AuthService);
  mocks.session.getByToken.mockResolvedValue(sessionRow({ viewAsBy: newUuid() }) as any);

  await authenticate(sut, 'GET', '/api/assets');

  expect(mocks.session.update).not.toHaveBeenCalled();
});

it('view-as auth: a view-as session is elevated', async () => {
  const { sut, mocks } = newTestService(AuthService);
  mocks.session.getByToken.mockResolvedValue(sessionRow({ viewAsBy: newUuid(), pinExpiresAt: null }) as any);

  const auth = await authenticate(sut, 'GET', '/api/assets');

  expect(auth.session?.hasElevatedPermission).toBe(true);
});

it('view-as auth: a write in view-as is refused with view_as_read_only', async () => {
  const { sut, mocks } = newTestService(AuthService);
  mocks.session.getByToken.mockResolvedValue(sessionRow({ viewAsBy: newUuid() }) as any);

  await expect(authenticate(sut, 'PUT', '/api/assets')).rejects.toThrow(new ForbiddenException(VIEW_AS_READ_ONLY));
  await expect(authenticate(sut, 'POST', '/api/albums')).rejects.toThrow(VIEW_AS_READ_ONLY);
  await expect(authenticate(sut, 'POST', '/api/search/metadata')).resolves.toBeDefined();
  await expect(authenticate(sut, 'POST', '/api/auth/logout')).resolves.toBeDefined();
});

it('view-as auth: a request without a method in view-as is treated as a read', async () => {
  const { sut, mocks } = newTestService(AuthService);
  mocks.session.getByToken.mockResolvedValue(sessionRow({ viewAsBy: newUuid() }) as any);

  await expect(
    sut.authenticate({
      headers: { authorization: 'Bearer view-as-token' },
      queryParams: {},
      metadata: { adminRoute: false, sharedLinkRoute: false, uri: '/api/socket.io' },
    }),
  ).resolves.toBeDefined();
});

it('view-as exit: restores the admin token and deletes the view-as session', async () => {
  const { sut, mocks, viewAsSessionId } = exitService(
    { expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate() },
    { isAdmin: true },
  );

  await expect(sut.exit('admin-token', 'view-as-token', loginDetails)).resolves.toEqual({
    restoredToken: 'admin-token',
  });
  expect(mocks.session.getViewAs).toHaveBeenCalledWith(hashed('view-as-token'));
  expect(mocks.session.getByToken).toHaveBeenCalledWith(hashed('admin-token'));
  expect(mocks.session.delete).toHaveBeenCalledTimes(1);
  expect(mocks.session.delete).toHaveBeenCalledWith(viewAsSessionId);

  await withController(sut, async (ctx) => {
    const { status, headers, body } = await request(ctx.getHttpServer())
      .post('/view-as/exit')
      .set('Cookie', [`${ImmichCookie.ViewAsReturn}=admin-token`, `${ImmichCookie.AccessToken}=view-as-token`]);

    expect(status).toBe(200);
    expect(body).toEqual({ restored: true });
    expect(headers['clear-site-data']).toBe('"cache"');
    const cookies = setCookies(headers);
    expect(cookieNamed(cookies, ImmichCookie.AccessToken)).toContain(`${ImmichCookie.AccessToken}=admin-token`);
    expect(cookieNamed(cookies, ImmichCookie.IsAuthenticated)).toContain('=true');
    const returnCookie = cookieNamed(cookies, ImmichCookie.ViewAsReturn);
    expect(returnCookie).toContain(`${ImmichCookie.ViewAsReturn}=;`);
    expect(returnCookie).toContain('Path=/api/view-as/exit');
  });
});

it('view-as exit: a cross-site request is refused and ends nothing', async () => {
  const { sut, mocks } = exitService({ expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate() }, { isAdmin: true });

  await withController(sut, async (ctx) => {
    const { status } = await request(ctx.getHttpServer())
      .post('/view-as/exit')
      .set('Sec-Fetch-Site', 'cross-site')
      .set('Cookie', [`${ImmichCookie.ViewAsReturn}=admin-token`, `${ImmichCookie.AccessToken}=view-as-token`]);

    expect(status).toBe(403);
  });
  expect(mocks.session.delete).not.toHaveBeenCalled();
});

it('view-as exit: a same-origin request still exits', async () => {
  const { sut } = exitService({ expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate() }, { isAdmin: true });

  await withController(sut, async (ctx) => {
    const { status, body } = await request(ctx.getHttpServer())
      .post('/view-as/exit')
      .set('Sec-Fetch-Site', 'same-origin')
      .set('Cookie', [`${ImmichCookie.ViewAsReturn}=admin-token`, `${ImmichCookie.AccessToken}=view-as-token`]);

    expect(status).toBe(200);
    expect(body).toEqual({ restored: true });
  });
});

it('view-as exit: restores the admin after the view-as session has expired', async () => {
  const { sut, mocks, viewAsSessionId } = exitService(
    { expiresAt: DateTime.now().minus({ minutes: 1 }).toJSDate() },
    { isAdmin: true },
  );

  await expect(sut.exit('admin-token', 'view-as-token', loginDetails)).resolves.toEqual({
    restoredToken: 'admin-token',
  });
  expect(mocks.session.delete).toHaveBeenCalledWith(viewAsSessionId);
});

it('view-as exit: without a valid return cookie clears auth cookies and reports not restored', async () => {
  const live = { expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate() };

  await expect(exitService(live, null).sut.exit('dead-token', 'view-as-token', loginDetails)).resolves.toEqual({
    restoredToken: null,
  });
  await expect(exitService(live, { isAdmin: false }).sut.exit('user-token', undefined, loginDetails)).resolves.toEqual({
    restoredToken: null,
  });
  await expect(
    exitService(live, { isAdmin: true, viewAsBy: newUuid() }).sut.exit('view-token', undefined, loginDetails),
  ).resolves.toEqual({ restoredToken: null });

  const missing = exitService(live, { isAdmin: true });
  await expect(missing.sut.exit(undefined, 'view-as-token', loginDetails)).resolves.toEqual({ restoredToken: null });
  expect(missing.mocks.session.delete).toHaveBeenCalledWith(missing.viewAsSessionId);

  await withController(exitService(live, null).sut, async (ctx) => {
    const { status, headers, body } = await request(ctx.getHttpServer())
      .post('/view-as/exit')
      .set('Cookie', [`${ImmichCookie.ViewAsReturn}=dead-token`, `${ImmichCookie.AccessToken}=view-as-token`]);

    expect(status).toBe(200);
    expect(body).toEqual({ restored: false });
    expect(headers['clear-site-data']).toBe('"cache"');
    const cookies = setCookies(headers);
    for (const name of [
      ImmichCookie.AccessToken,
      ImmichCookie.AuthType,
      ImmichCookie.IsAuthenticated,
      ImmichCookie.ViewAsReturn,
    ]) {
      expect(cookieNamed(cookies, name), name).toContain(`${name}=;`);
    }
  });
});

it('view-as exit: logs the end with its reason', async () => {
  const live = exitService({ expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate() }, { isAdmin: true });
  await live.sut.exit('admin-token', 'view-as-token', loginDetails);
  expect(live.mocks.logger.log).toHaveBeenCalledWith(
    `view-as end admin=${live.adminId} target=${live.targetId} session=${live.viewAsSessionId} reason=exit ip=203.0.113.7`,
  );

  const expired = exitService({ expiresAt: DateTime.now().minus({ minutes: 1 }).toJSDate() }, { isAdmin: true });
  await expired.sut.exit('admin-token', 'view-as-token', loginDetails);
  expect(expired.mocks.logger.log).toHaveBeenCalledWith(
    `view-as end admin=${expired.adminId} target=${expired.targetId} session=${expired.viewAsSessionId} reason=expired ip=203.0.113.7`,
  );
});

it('view-as logout: logging out a view-as session ends it without an OAuth logout', async () => {
  const { sut, mocks } = newTestService(AuthService);
  const adminId = newUuid();
  const adminSessionId = newUuid();
  const auth = viewAsAuth(adminId);
  mocks.session.get.mockResolvedValue({
    ...SessionFactory.create({ id: auth.session!.id, parentId: adminSessionId }),
    viewAsBy: adminId,
  });
  mocks.session.delete.mockResolvedValue();
  mocks.event.emit.mockResolvedValue();

  await expect(sut.logout(auth, AuthType.OAuth, '203.0.113.7')).resolves.toEqual({
    successful: true,
    redirectUri: LOGIN_URL,
  });

  expect(mocks.session.delete).toHaveBeenCalledWith(auth.session!.id);
  expect(mocks.systemMetadata.get).not.toHaveBeenCalled();
  expect(mocks.logger.log).toHaveBeenCalledWith(
    `view-as end admin=${adminId} target=${auth.user.id} session=${auth.session!.id} reason=logout ip=203.0.113.7`,
  );
});

it('view-as status: reports the target and the admin during view-as and inactive otherwise', async () => {
  const { sut, mocks } = newTestService(ViewAsService);
  const admin = UserFactory.create({ isAdmin: true });
  mocks.user.get.mockResolvedValue(admin as any);
  const auth = viewAsAuth(admin.id);

  await expect(sut.status(auth)).resolves.toEqual({
    active: true,
    user: { id: auth.user.id, name: auth.user.name },
    by: { id: admin.id, name: admin.name },
  });
  expect(mocks.user.get).toHaveBeenCalledWith(admin.id, { withDeleted: true });

  await expect(sut.status(AuthFactory.from().session().build())).resolves.toEqual({
    active: false,
    user: null,
    by: null,
  });
});

it("view-as sessions: the target's session list omits view-as sessions", async () => {
  const { sut, mocks } = newTestService(SessionService);
  const own = { ...SessionFactory.create(), viewAsBy: null };
  const viewAs = { ...SessionFactory.create({ parentId: newUuid() }), viewAsBy: newUuid() };
  const auth = AuthFactory.from().session({ id: own.id }).build();
  mocks.session.getByUserId.mockResolvedValue([own, viewAs]);

  const sessions = await sut.getAll(auth);

  expect(sessions.map(({ id }) => id)).toEqual([own.id]);
});

it('view-as sessions: the target cannot delete a view-as session', async () => {
  const { sut, mocks } = newTestService(SessionService);
  const auth: AuthDto = AuthFactory.from().session().build();
  const viewAsId = newUuid();
  mocks.access.authDevice.checkOwnerAccess.mockResolvedValue(new Set([viewAsId]));
  mocks.session.get.mockResolvedValue({ ...SessionFactory.create({ id: viewAsId }), viewAsBy: newUuid() });

  await expect(sut.delete(auth, viewAsId)).rejects.toBeInstanceOf(BadRequestException);
  expect(mocks.session.delete).not.toHaveBeenCalled();
});

it('view-as exit: does not restore the admin for an access token that is not its view-as session', async () => {
  const unrelated = exitService(undefined, { isAdmin: true });
  await expect(unrelated.sut.exit('admin-token', 'other-user-token', loginDetails)).resolves.toEqual({
    restoredToken: null,
  });
  expect(unrelated.mocks.session.delete).not.toHaveBeenCalled();

  const foreign = exitService(
    { expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate(), parentId: newUuid() },
    { isAdmin: true },
  );
  await expect(foreign.sut.exit('admin-token', 'view-as-token', loginDetails)).resolves.toEqual({
    restoredToken: null,
  });
  expect(foreign.mocks.session.delete).toHaveBeenCalledWith(foreign.viewAsSessionId);
});

it('view-as exit: with neither a return cookie nor a view-as access token changes nothing', async () => {
  const { sut, mocks } = exitService(undefined, null);

  await expect(sut.exit(undefined, 'ordinary-token', loginDetails)).resolves.toBeUndefined();
  await expect(sut.exit(undefined, undefined, loginDetails)).resolves.toBeUndefined();
  expect(mocks.session.delete).not.toHaveBeenCalled();

  await withController(sut, async (ctx) => {
    for (const cookie of [[], [`${ImmichCookie.AccessToken}=ordinary-token`]]) {
      const { status, headers, body } = await request(ctx.getHttpServer()).post('/view-as/exit').set('Cookie', cookie);

      expect(status).toBe(200);
      expect(body).toEqual({ restored: false });
      expect(headers['set-cookie']).toBeUndefined();
      expect(headers['clear-site-data']).toBeUndefined();
    }
  });
});

it('view-as logout: ends the admin parent session too', async () => {
  const { sut, mocks } = newTestService(AuthService);
  const adminId = newUuid();
  const adminSessionId = newUuid();
  const auth = viewAsAuth(adminId);
  mocks.session.get.mockResolvedValue({
    ...SessionFactory.create({ id: auth.session!.id, parentId: adminSessionId }),
    viewAsBy: adminId,
  });
  mocks.session.delete.mockResolvedValue();
  mocks.event.emit.mockResolvedValue();

  await sut.logout(auth, AuthType.Password, '203.0.113.7');

  expect(mocks.session.delete).toHaveBeenCalledWith(auth.session!.id);
  expect(mocks.session.delete).toHaveBeenCalledWith(adminSessionId);
  expect(mocks.event.emit).toHaveBeenCalledWith('SessionDelete', { sessionId: auth.session!.id });
  expect(mocks.event.emit).toHaveBeenCalledWith('SessionDelete', { sessionId: adminSessionId });
});

it('view-as logout: the logout response clears the return cookie', async () => {
  const service = mockBaseService(AuthService);
  const ctx = await controllerSetup(AuthController, [{ provide: AuthService, useValue: service }]);
  try {
    ctx.authenticate.mockResolvedValue(viewAsAuth(newUuid()));
    service.logout.mockResolvedValue({ successful: true, redirectUri: LOGIN_URL });

    const { status, headers } = await request(ctx.getHttpServer()).post('/auth/logout');

    expect(status).toBe(200);
    const returnCookie = cookieNamed(setCookies(headers), ImmichCookie.ViewAsReturn);
    expect(returnCookie).toContain(`${ImmichCookie.ViewAsReturn}=;`);
    expect(returnCookie).toContain('Path=/api/view-as/exit');
  } finally {
    await ctx.close();
  }
});

it('view-as auth: a share key or slug with a view-as session is refused with view_as_read_only', async () => {
  const { sut, mocks } = newTestService(AuthService);
  mocks.session.getViewAs.mockResolvedValue({
    id: newUuid(),
    userId: newUuid(),
    expiresAt: DateTime.now().plus({ minutes: 30 }).toJSDate(),
    parentId: newUuid(),
    viewAsBy: newUuid(),
  });

  for (const share of [{ 'x-immich-share-key': 'share-key' }, { 'x-immich-share-slug': 'share-slug' }]) {
    await expect(
      sut.authenticate({
        headers: { ...share, cookie: `${ImmichCookie.AccessToken}=view-as-token` },
        queryParams: {},
        metadata: { adminRoute: false, sharedLinkRoute: true, uri: '/api/assets', method: 'POST' },
      }),
    ).rejects.toThrow(new ForbiddenException(VIEW_AS_READ_ONLY));
  }

  expect(mocks.session.getViewAs).toHaveBeenCalledWith(hashed('view-as-token'));
  expect(mocks.sharedLink.getByKey).not.toHaveBeenCalled();
  expect(mocks.sharedLink.getBySlug).not.toHaveBeenCalled();
});

it('view-as sessions: the target cannot update or lock a view-as session', async () => {
  const { sut, mocks } = newTestService(SessionService);
  const auth: AuthDto = AuthFactory.from().session().build();
  const viewAsId = newUuid();
  mocks.access.session.checkOwnerAccess.mockResolvedValue(new Set([viewAsId]));
  mocks.session.get.mockResolvedValue({ ...SessionFactory.create({ id: viewAsId }), viewAsBy: newUuid() });

  await expect(sut.update(auth, viewAsId, { isPendingSyncReset: true })).rejects.toBeInstanceOf(BadRequestException);
  await expect(sut.lock(auth, viewAsId)).rejects.toBeInstanceOf(BadRequestException);
  expect(mocks.session.update).not.toHaveBeenCalled();
});

it('view-as gate: refuses session lock, unlock and update', () => {
  for (const [method, path] of [
    ['POST', '/api/auth/session/lock'],
    ['POST', '/api/auth/session/unlock'],
    ['PUT', '/api/sessions/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c'],
    ['POST', '/api/sessions/0d4b7e43-8f3a-4c43-9a2d-0f6a6c1a2b3c/lock'],
  ]) {
    expect(isViewAsAllowedRequest(method, path), `${method} ${path}`).toBe(false);
  }
});
