import { unlockAuthSessionMutation, unlockAuthSessionWithPasswordMutation } from '#lib/queries/auth.query.ts';
import { Route } from '#lib/route.ts';
import { test } from '#test/unit/fixtures.ts';
import { expect } from 'vitest';
import { userEvent } from 'vitest/browser';
import Page from './+page.svelte';
import { load } from './+page.ts';

const enterPassword = async (
  app: { auth: { input: (label: string) => { click: () => Promise<void> } } },
  password: string,
) => {
  await app.auth.input('password').click();
  await userEvent.keyboard(password);
};

test('unlocks the session with the account password and continues to the locked folder', async ({
  router,
  render,
  settle,
  api,
  app,
  data,
}) => {
  data.setAuthStatus({ password: true });
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await enterPassword(app, 'secret');
  await app.auth.button('continue').click();
  await settle();

  expect(api.unlockAuthSession).toHaveBeenCalledWith({ body: { password: 'secret' } });
  await expect.poll(() => router.url.pathname, { timeout: 3000 }).toBe(Route.locked());
});

test('continues to the requested page after unlocking', async ({ router, render, settle, api, app }) => {
  await router.goto(Route.pinPrompt({ continue: '/locked/photos' }));
  await render(Page, load);

  await enterPassword(app, 'secret');
  await userEvent.keyboard('{Enter}');
  await settle();

  expect(api.unlockAuthSession).toHaveBeenCalledWith({ body: { password: 'secret' } });
  await expect.poll(() => router.url.pathname, { timeout: 3000 }).toBe('/locked/photos');
});

test('stays on the prompt for a wrong password', async ({ router, render, settle, api, app, logger }) => {
  api.on({ unlockAuthSession: () => ({ status: 400, json: { message: 'Wrong password', statusCode: 400 } }) });
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await enterPassword(app, 'wrong');
  await app.auth.button('continue').click();
  await settle();

  expect(api.unlockAuthSession).toHaveBeenCalledWith({ body: { password: 'wrong' } });
  expect(logger.error).toHaveBeenCalledWith(/handleError/);
  expect(router.url.pathname).toBe(Route.pinPrompt());
});

test('asks for the password even when no PIN code is set', async ({ router, render, app }) => {
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await expect.element(app.auth.text('enter_your_password_locked_folder_subtitle')).toBeVisible();
  await expect.element(app.auth.input('new_pin_code')).not.toBeInTheDocument();
});

test('links back to photos', async ({ data, router, render, app }) => {
  data.setAuthStatus({ pinCode: true });
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await expect.element(app.auth.link('cancel')).toHaveAttribute('href', Route.photos());
});

test('offers the PIN pad instead of a password to a user without a password', async ({ data, router, render, app }) => {
  data.setAuthStatus({ password: false, pinCode: true });
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await expect.element(app.auth.text('enter_your_pin_code_subtitle')).toBeVisible();
  await expect.element(app.auth.input('password')).not.toBeInTheDocument();
});

test('offers PIN set-up to a user without a password or a PIN code', async ({ data, router, render, app }) => {
  data.setAuthStatus({ password: false, pinCode: false });
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await expect.element(app.auth.text('new_pin_code_subtitle')).toBeVisible();
  await expect.element(app.auth.input('password')).not.toBeInTheDocument();
});

test('does not offer the PIN pad to a user with a password and a PIN code', async ({ data, router, render, app }) => {
  data.setAuthStatus({ password: true, pinCode: true });
  await router.goto(Route.pinPrompt());
  await render(Page, load);

  await expect.element(app.auth.text('enter_your_password_locked_folder_subtitle')).toBeVisible();
  await expect.element(app.auth.text('enter_your_pin_code_subtitle')).not.toBeInTheDocument();
});

test('uses a password message, not a PIN message, for a failed password unlock', () => {
  expect(unlockAuthSessionWithPasswordMutation().meta?.error?.toast).toBe('wrong_password');
  expect(unlockAuthSessionMutation().meta?.error?.toast).toBe('wrong_pin_code');
});
