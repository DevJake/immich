<script lang="ts">
  import { authManager } from '$lib/managers/auth-manager.svelte';
  import { viewAsManager } from '$lib/components/view-as/view-as-manager.svelte';
  import { handleError } from '$lib/utils/handle-error';
  import { IconButton } from '@immich/ui';
  import { mdiEye } from '@mdi/js';
  import { t } from 'svelte-i18n';
  import type { UserAdminResponseDto } from '@immich/sdk';

  type Props = { user: UserAdminResponseDto };
  let { user }: Props = $props();

  const visible = $derived(!user.isAdmin && !user.deletedAt && user.id !== authManager.user.id);

  const onclick = async () => {
    try {
      await viewAsManager.start(user.id);
    } catch (error) {
      handleError(error, $t('error'));
    }
  };
</script>

{#if visible}
  <IconButton
    shape="round"
    color="secondary"
    variant="ghost"
    size="small"
    icon={mdiEye}
    aria-label={$t('view_as')}
    {onclick}
  />
{/if}
