import { Route } from '#lib/route.ts';
import type { MockData } from '#test/common/data.ts';
import { factory } from '#test/common/factories.ts';
import { expect, test } from '#test/medium/fixtures.ts';
import type { MockNetwork } from '#test/medium/mocks/api.ts';
import { AssetVisibility } from '@immich/sdk';
import type { Page } from '@playwright/test';

const safetyNetPath = '/safety-net';

const safetyNetLink = (page: Page) => page.getByTestId('sidebar-parent').getByRole('link', { name: 'safety_net' });

const viewAs = (data: MockData, api: MockNetwork) => {
  data.user.isAdmin = false;
  api.on({
    getViewAsStatus: () => ({
      json: {
        active: true,
        user: { id: data.user.id, name: data.user.name },
        by: { id: crypto.randomUUID(), name: 'Immich Admin' },
      },
    }),
  });
};

const serveSafetyNet = (data: MockData, api: MockNetwork) => {
  const filter = (safetyNet: boolean | undefined) => (safetyNet ? { visibility: AssetVisibility.Hidden } : {});
  api.on({
    getTimeBuckets: ({ params = {} }) => {
      const { safetyNet, ...rest } = params;
      return { json: data.timeBuckets({ ...rest, ...filter(safetyNet) }) };
    },
    getTimeBucket: ({ params }) => {
      const { safetyNet, timeBucket, ...rest } = params;
      return { json: data.timeBucket(timeBucket, { ...rest, ...filter(safetyNet) }) };
    },
  });
};

test('safety net web: the tab shows only for an admin or an admin viewing as a user', async ({ page, data, api }) => {
  await page.goto(Route.photos());
  await expect(safetyNetLink(page)).toBeVisible();

  data.user.isAdmin = false;
  await page.goto(Route.photos());
  await expect(page.getByTestId('sidebar-parent').getByRole('link', { name: 'photos' })).toBeVisible();
  await expect(safetyNetLink(page)).toHaveCount(0);
  await page.goto(safetyNetPath);
  await expect(page).toHaveURL(Route.photos());

  viewAs(data, api);
  await page.goto(Route.photos());
  await expect(safetyNetLink(page)).toBeVisible();
});

test("safety net web: the tab lists the viewed account's safety-net assets", async ({ page, data, api, app }) => {
  const shown = factory.asset({ fileCreatedAt: '2025-06-01T12:00:00.000Z' });
  const safetyNet = factory.asset({ fileCreatedAt: '2025-06-02T12:00:00.000Z', visibility: AssetVisibility.Hidden });
  data.addAssets([shown, safetyNet]);
  viewAs(data, api);
  serveSafetyNet(data, api);

  await page.goto(Route.photos());
  await expect(app.timeline.thumbnail(shown)).toBeVisible();
  await expect(app.timeline.thumbnail(safetyNet)).toHaveCount(0);

  await safetyNetLink(page).click();
  await expect(page).toHaveURL(safetyNetPath);
  await expect(app.timeline.thumbnail(safetyNet)).toBeVisible();
  await expect(app.timeline.thumbnail(shown)).toHaveCount(0);

  await app.timeline.thumbnail(safetyNet).click();
  await expect(page).toHaveURL(`${safetyNetPath}/photos/${safetyNet.id}`);
});
