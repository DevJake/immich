import { exitViewAs, getViewAsStatus, startViewAs, type ViewAsUserDto } from '@immich/sdk';
import { Route } from '$lib/route';

class ViewAsManager {
  active = $state(false);
  user = $state<ViewAsUserDto | null>(null);
  by = $state<ViewAsUserDto | null>(null);
  #exiting?: Promise<void>;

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
    location.assign(Route.photos());
  }

  exit() {
    this.#exiting ??= this.#exit().finally(() => {
      this.#exiting = undefined;
    });
    return this.#exiting;
  }

  reset() {
    this.active = false;
    this.user = null;
    this.by = null;
  }

  async #exit() {
    const restored = await exitViewAs()
      .then((response) => response.restored)
      .catch(() => false);
    this.reset();
    location.assign(restored ? Route.users() : Route.login());
  }
}

export const viewAsManager = new ViewAsManager();
