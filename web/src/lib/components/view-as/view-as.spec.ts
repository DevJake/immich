import ViewAsBanner from '#lib/components/view-as/ViewAsBanner.svelte';
import ViewAsButton from '#lib/components/view-as/ViewAsButton.svelte';
import { viewAsManager } from '#lib/components/view-as/view-as-manager.svelte.ts';
import { handleError } from '#lib/utils/handle-error.ts';
import { factory } from '#test/unit/factories.ts';
import { renderWithTooltips } from '#test/unit/helpers.ts';
import { exitViewAs, getAuthStatus, getViewAsStatus, startViewAs } from '@immich/sdk';
import { toastManager } from '@immich/ui';
import { addMessages, locale } from 'svelte-i18n';
import { render } from 'vitest-browser-svelte';
import { page } from 'vitest/browser';
import { load as loadLocked } from '../../../routes/(user)/locked/[[photos=photos]]/[[assetId=id]]/+page.ts';

const auth = vi.hoisted(() => ({ isSharedLink: false, user: { id: 'me' } }));

const FakeHttpError = vi.hoisted(
  () =>
    class FakeHttpError extends Error {
      constructor(
        public status: number,
        public data: unknown,
      ) {
        super(`HTTP ${status}`);
      }
    },
);

vi.mock('#lib/managers/auth-manager.svelte.ts', () => ({
  authManager: {
    get isSharedLink() {
      return auth.isSharedLink;
    },
    get user() {
      return auth.user;
    },
  },
}));

vi.mock('#lib/utils/auth.ts', async (importOriginal) => ({
  ...(await importOriginal<typeof import('#lib/utils/auth.ts')>()),
  authenticate: vi.fn(),
}));
vi.mock('#lib/utils/i18n.ts', async (importOriginal) => ({
  ...(await importOriginal<typeof import('#lib/utils/i18n.ts')>()),
  getFormatter: () => Promise.resolve((key: string) => key),
}));

vi.mock('@immich/sdk', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@immich/sdk')>()),
  startViewAs: vi.fn(),
  exitViewAs: vi.fn(),
  getViewAsStatus: vi.fn(),
  getAuthStatus: vi.fn(),
  isHttpError: (error: unknown) => error instanceof FakeHttpError,
}));

vi.mock('@immich/ui', async (importOriginal) => {
  const actual = await importOriginal<typeof import('@immich/ui')>();
  return { ...actual, toastManager: { ...actual.toastManager, danger: vi.fn(), info: vi.fn() } };
});

const assign = vi.hoisted(() => vi.fn());

vi.mock('#lib/components/view-as/view-as-navigation.ts', () => ({ loadPage: assign }));

const activeStatus = {
  active: true,
  user: { id: 'target', name: 'Alice Target' },
  by: { id: 'me', name: 'Admin' },
};

beforeAll(() => {
  addMessages('en', {
    view_as: 'View as',
    view_as_banner: 'Viewing as {name} (read-only)',
    view_as_exit: 'Exit',
    view_as_read_only: 'Read-only notice',
  });
  void locale.set('en');
});

beforeEach(() => {
  vi.clearAllMocks();
  auth.isSharedLink = false;
  viewAsManager.reset();
});

const refusal = (status: number, message: string) => new FakeHttpError(status, { message, statusCode: status });

describe('view-as', () => {
  it('view-as icon: shows for an ordinary user row', async () => {
    await renderWithTooltips(ViewAsButton, { user: factory.user({ id: 'target', isAdmin: false }) });

    await expect.element(page.getByRole('button', { name: 'View as' })).toBeInTheDocument();
  });

  it('view-as icon: hidden for admins and the current user', async () => {
    const admin = await renderWithTooltips(ViewAsButton, {
      user: factory.user({ id: 'other-admin', isAdmin: true }),
    });
    await expect.element(page.getByRole('button', { name: 'View as' })).not.toBeInTheDocument();
    await admin.unmount();

    await renderWithTooltips(ViewAsButton, { user: factory.user({ id: 'me', isAdmin: false }) });
    await expect.element(page.getByRole('button', { name: 'View as' })).not.toBeInTheDocument();
  });

  it('view-as icon: starts view-as then loads /photos', async () => {
    vi.mocked(startViewAs).mockResolvedValue({ user: { id: 'target', name: 'Alice Target' } });
    await renderWithTooltips(ViewAsButton, { user: factory.user({ id: 'target', isAdmin: false }) });

    await page.getByRole('button', { name: 'View as' }).click();

    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/photos'));
    expect(startViewAs).toHaveBeenCalledWith({ id: 'target' });
  });

  it('view-as banner: shows the target name, read-only and Exit during view-as', async () => {
    vi.mocked(getViewAsStatus).mockResolvedValue(activeStatus);
    await render(ViewAsBanner);

    await expect.element(page.getByText('Viewing as Alice Target (read-only)')).toBeInTheDocument();
    await expect.element(page.getByRole('button', { name: 'Exit' })).toBeInTheDocument();
  });

  it('view-as banner: hidden when not in view-as and on shared-link pages', async () => {
    vi.mocked(getViewAsStatus).mockResolvedValue({ active: false, user: null, by: null });
    const inactive = await render(ViewAsBanner);
    await vi.waitFor(() => expect(getViewAsStatus).toHaveBeenCalled());
    await expect.element(page.getByRole('status')).not.toBeInTheDocument();
    await inactive.unmount();

    vi.mocked(getViewAsStatus).mockResolvedValue(activeStatus);
    auth.isSharedLink = true;
    await render(ViewAsBanner);
    await vi.waitFor(() => expect(viewAsManager.active).toBe(true));
    await expect.element(page.getByRole('status')).not.toBeInTheDocument();
  });

  it('view-as banner: Exit calls the exit endpoint then loads /admin/users', async () => {
    vi.mocked(getViewAsStatus).mockResolvedValue(activeStatus);
    vi.mocked(exitViewAs).mockResolvedValue({ restored: true });
    await render(ViewAsBanner);

    await page.getByRole('button', { name: 'Exit' }).click();

    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/admin/users'));
    expect(exitViewAs).toHaveBeenCalledOnce();
  });

  it('view-as errors: a view_as_read_only refusal shows one read-only notice, not an error', () => {
    vi.useFakeTimers({ now: new Date('2026-12-06T12:00:00Z') });
    try {
      handleError(refusal(403, 'view_as_read_only'), 'Unable to save');
      vi.advanceTimersByTime(9000);
      handleError(refusal(403, 'view_as_read_only'), 'Unable to favourite');

      expect(toastManager.info).toHaveBeenCalledOnce();
      expect(toastManager.info).toHaveBeenCalledWith('Read-only notice');

      vi.advanceTimersByTime(1000);
      handleError(refusal(403, 'view_as_read_only'), 'Unable to save');

      expect(toastManager.info).toHaveBeenCalledTimes(2);
      expect(toastManager.danger).not.toHaveBeenCalled();
    } finally {
      vi.useRealTimers();
    }
  });

  it('view-as banner: takes its height in the layout instead of covering the navbar', async () => {
    vi.mocked(getViewAsStatus).mockResolvedValue(activeStatus);
    const banner = await render(ViewAsBanner);

    await expect.element(page.getByRole('status')).toBeInTheDocument();
    await expect.element(page.getByRole('status')).not.toHaveClass('fixed');
    expect(document.documentElement.style.getPropertyValue('--view-as-banner-height')).toBe('2rem');

    await banner.unmount();
    expect(document.documentElement.style.getPropertyValue('--view-as-banner-height')).toBe('');
  });

  it('view-as errors: a 401 during view-as exits before going to login', async () => {
    viewAsManager.active = true;
    vi.mocked(exitViewAs).mockResolvedValue({ restored: false });

    handleError(refusal(401, 'Unauthorized'), 'Unable to save');

    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/auth/login'));
    expect(exitViewAs).toHaveBeenCalledOnce();
    expect(toastManager.danger).not.toHaveBeenCalled();
  });

  it('view-as locked: a target without a PIN shows an empty locked folder', async () => {
    vi.mocked(getAuthStatus).mockResolvedValue({ isElevated: true, pinCode: false, password: true });
    vi.mocked(getViewAsStatus).mockResolvedValue(activeStatus);

    const result = await loadLocked({ url: new URL('http://localhost/locked') } as Parameters<typeof loadLocked>[0]);

    expect(result.meta.title).toBe('locked_folder');
  });
});
