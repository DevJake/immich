import { viewAsManager } from '#lib/components/view-as/view-as-manager.svelte.ts';
import { authManager } from '#lib/managers/auth-manager.svelte.ts';
import { exitViewAs, logout } from '@immich/sdk';

vi.mock('$app/navigation', async () => ({
  ...(await import('#test/unit/mocks/app-navigation.ts')),
  goto: vi.fn(),
}));

vi.mock('@immich/sdk', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@immich/sdk')>()),
  exitViewAs: vi.fn(),
  logout: vi.fn(),
}));

const assign = vi.hoisted(() => vi.fn());

vi.mock('#lib/components/view-as/view-as-navigation.ts', () => ({ loadPage: assign }));

beforeEach(() => {
  vi.clearAllMocks();
  viewAsManager.reset();
});

describe('view-as sign out', () => {
  it('view-as logout: signing out during view-as exits back to the admin instead of logging out', async () => {
    viewAsManager.active = true;
    vi.mocked(exitViewAs).mockResolvedValue({ restored: true });

    await authManager.logout();

    expect(exitViewAs).toHaveBeenCalledOnce();
    expect(logout).not.toHaveBeenCalled();
    expect(assign).toHaveBeenCalledWith('/admin/users');
  });

  it('view-as logout: a late session-delete after exit does not log the restored admin out', async () => {
    viewAsManager.active = true;
    vi.mocked(exitViewAs).mockResolvedValue({ restored: true });

    await viewAsManager.exit();
    await authManager.logout();

    expect(exitViewAs).toHaveBeenCalledOnce();
    expect(logout).not.toHaveBeenCalled();
  });
});
