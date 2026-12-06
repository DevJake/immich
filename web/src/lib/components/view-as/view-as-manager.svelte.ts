import { VIEW_AS_NOTICE_INTERVAL_MS } from '#lib/components/view-as/view-as-constants.ts';
import { loadPage } from '#lib/components/view-as/view-as-navigation.ts';
import { Route } from '#lib/route.ts';
import { exitViewAs, getViewAsStatus, startViewAs, type ViewAsUserDto } from '@immich/sdk';
import { toastManager } from '@immich/ui';
import { t } from 'svelte-i18n';
import { get } from 'svelte/store';

class ViewAsManager {
  active = $state(false);
  user = $state<ViewAsUserDto | null>(null);
  by = $state<ViewAsUserDto | null>(null);
  #exiting?: Promise<void>;
  #lastNoticeAt = -Infinity;

  async load() {
    try {
      const status = await getViewAsStatus();
      this.active = status.active;
      this.user = status.user;
      this.by = status.by;
    } catch {
      this.reset();
    }
  }

  async start(id: string) {
    await startViewAs({ id });
    loadPage(Route.photos());
  }

  exit() {
    this.#exiting ??= this.#exit();
    return this.#exiting;
  }

  restore() {
    return exitViewAs()
      .then((response) => response.restored)
      .catch(() => false);
  }

  showReadOnlyNotice() {
    const now = Date.now();
    if (now - this.#lastNoticeAt < VIEW_AS_NOTICE_INTERVAL_MS) {
      return;
    }

    this.#lastNoticeAt = now;
    toastManager.info(get(t)('view_as_read_only'));
  }

  reset() {
    this.active = false;
    this.user = null;
    this.by = null;
    this.#exiting = undefined;
    this.#lastNoticeAt = -Infinity;
  }

  async #exit() {
    const restored = await this.restore();
    loadPage(restored ? Route.users() : Route.login());
  }
}

export const viewAsManager = new ViewAsManager();
