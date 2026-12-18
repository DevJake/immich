export const VIEW_AS_TTL_MINUTES = 60;
export const VIEW_AS_READ_ONLY = 'view_as_read_only';
export const VIEW_AS_EXIT_PATH = '/api/view-as/exit';

export const viewAsReturnCookieOptions = (isSecure: boolean) => ({
  path: VIEW_AS_EXIT_PATH,
  sameSite: 'lax' as const,
  httpOnly: true,
  secure: isSecure,
});

export type ViewAsEndReason = 'exit' | 'logout' | 'expired';

const READ_ONLY_METHODS = new Set(['GET', 'HEAD']);

const READ_ONLY_POSTS = new Set([
  '/search/metadata',
  '/search/smart',
  '/search/statistics',
  '/search/random',
  '/search/large-assets',
  '/download/info',
  '/download/archive',
  '/auth/validateToken',
  '/view-as/exit',
]);

export const toRoutePath = (path: string): string => {
  const withoutQuery = path.split('?', 1)[0];
  return withoutQuery === '/api' || withoutQuery.startsWith('/api/') ? withoutQuery.slice(4) : withoutQuery;
};

const SIDE_EFFECT_READ_PREFIXES = ['/uploads'];

const hasSideEffectOnRead = (routePath: string) =>
  SIDE_EFFECT_READ_PREFIXES.some((prefix) => routePath === prefix || routePath.startsWith(`${prefix}/`));

export const isViewAsAllowedRequest = (method: string, path: string): boolean => {
  const verb = method.toUpperCase();
  if (READ_ONLY_METHODS.has(verb)) {
    return !hasSideEffectOnRead(toRoutePath(path).toLowerCase().replace(/\/+$/, ''));
  }

  return verb === 'POST' && READ_ONLY_POSTS.has(toRoutePath(path));
};

export const isViewAsLogout = (method: string, path: string): boolean =>
  method.toUpperCase() === 'POST' && toRoutePath(path) === '/auth/logout';

export const formatViewAsStart = (entry: { adminId: string; targetId: string; sessionId: string; ip: string }) =>
  `view-as start admin=${entry.adminId} target=${entry.targetId} session=${entry.sessionId} ip=${entry.ip}`;

export const formatViewAsEnd = (entry: {
  adminId: string;
  targetId: string;
  sessionId: string;
  reason: ViewAsEndReason;
  ip: string;
}) =>
  `view-as end admin=${entry.adminId} target=${entry.targetId} session=${entry.sessionId} reason=${entry.reason} ip=${entry.ip}`;
