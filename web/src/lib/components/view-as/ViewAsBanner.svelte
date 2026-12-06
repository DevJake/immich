<script lang="ts">
  import { authManager } from '$lib/managers/auth-manager.svelte';
  import { VIEW_AS_BANNER_HEIGHT } from '$lib/components/view-as/view-as-constants';
  import { viewAsManager } from '$lib/components/view-as/view-as-manager.svelte';
  import { Button, Icon } from '@immich/ui';
  import { mdiEye } from '@mdi/js';
  import { onMount } from 'svelte';
  import { t } from 'svelte-i18n';

  onMount(() => viewAsManager.load());

  const visible = $derived(viewAsManager.active && !authManager.isSharedLink);

  $effect(() => {
    if (!visible) {
      return;
    }

    const root = document.documentElement.style;
    root.setProperty('--view-as-banner-height', VIEW_AS_BANNER_HEIGHT);
    return () => root.removeProperty('--view-as-banner-height');
  });
</script>

{#if visible}
  <div
    role="status"
    class="relative z-2000 flex h-(--view-as-banner-height) items-center justify-center gap-3 bg-primary px-4 text-sm text-light"
  >
    <Icon icon={mdiEye} size="18" />
    <span>{$t('view_as_banner', { values: { name: viewAsManager.user?.name ?? '' } })}</span>
    <Button size="tiny" shape="round" color="secondary" onclick={() => viewAsManager.exit()}
      >{$t('view_as_exit')}</Button
    >
  </div>
{/if}
