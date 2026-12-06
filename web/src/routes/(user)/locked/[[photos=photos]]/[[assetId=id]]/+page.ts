import { getAuthStatusQuery } from '#lib/queries/auth.query.ts';
import { queryClient } from '#lib/queries/client.ts';
import { Route } from '#lib/route.ts';
import { authenticate } from '#lib/utils/auth.ts';
import { getFormatter } from '#lib/utils/i18n.ts';
import { getViewAsStatus } from '@immich/sdk';
import { redirect } from '@sveltejs/kit';
import type { PageLoad } from './$types';

export const load = (async ({ url }) => {
  await authenticate(url);

  const [{ isElevated, pinCode }, { active: isViewAs }] = await Promise.all([
    queryClient.query(getAuthStatusQuery()),
    getViewAsStatus(),
  ]);
  const needsPin = isViewAs ? !isElevated : !isElevated || !pinCode;
  if (needsPin) {
    redirect(307, Route.pinPrompt({ continue: url.pathname + url.search }));
  }

  const $t = await getFormatter();

  return {
    meta: {
      title: $t('locked_folder'),
    },
  };
}) satisfies PageLoad;
