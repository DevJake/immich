import { exitViewAs } from '@immich/sdk';
import { authenticate } from '$lib/utils/auth';

const auth = vi.hoisted(() => ({ authenticated: false }));

vi.mock('$lib/managers/auth-manager.svelte', () => ({
  authManager: {
    load: vi.fn(),
    get authenticated() {
      return auth.authenticated;
    },
  },
}));

vi.mock('@immich/sdk', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@immich/sdk')>()),
  exitViewAs: vi.fn(),
}));

const assign = vi.fn();

beforeEach(() => {
  vi.clearAllMocks();
  vi.stubGlobal('location', { assign });
  auth.authenticated = false;
});

describe('view-as expiry on navigation', () => {
  it('returns the admin to the users list when the view-as session has expired', async () => {
    vi.mocked(exitViewAs).mockResolvedValue({ restored: true });

    await authenticate(new URL('http://localhost/photos'));

    expect(assign).toHaveBeenCalledWith('/admin/users');
  });

  it('redirects to login when nothing can be restored', async () => {
    vi.mocked(exitViewAs).mockResolvedValue({ restored: false });

    await expect(authenticate(new URL('http://localhost/photos'))).rejects.toMatchObject({ status: 307 });
    expect(assign).not.toHaveBeenCalled();
  });
});
