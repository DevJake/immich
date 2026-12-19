<script lang="ts">
  import AuthPageLayout from '#lib/components/layouts/AuthPageLayout.svelte';
  import { unlockAuthSessionMutation } from '#lib/queries/auth.query.ts';
  import { executeMutation } from '#lib/queries/client.ts';
  import { Route } from '#lib/route.ts';
  import { Button, Field, Icon, PasswordInput } from '@immich/ui';
  import { mdiLockOpenVariantOutline, mdiLockOutline } from '@mdi/js';
  import { t } from 'svelte-i18n';
  import { fade } from 'svelte/transition';
  import { goto } from '$app/navigation';
  import type { PageData } from './$types';

  interface Props {
    data: PageData;
  }

  let { data }: Props = $props();

  let isVerified = $state(false);
  let isBadPassword = $state(false);
  let password = $state('');

  const onsubmit = (event: SubmitEvent) => {
    event.preventDefault();
    if (!password) {
      return;
    }
    return executeMutation(unlockAuthSessionMutation, [{ sessionUnlockDto: { password } }], {
      onSuccess: () => {
        isVerified = true;
        setTimeout(() => void goto(data.continueUrl), 1000);
      },
      onError: () => (isBadPassword = true),
    });
  };
</script>

<AuthPageLayout withHeader={false}>
  <div class="flex items-center justify-center">
    <form {onsubmit} class="flex w-96 flex-col items-center justify-center gap-6">
      {#if isVerified}
        <div in:fade={{ duration: 200 }}>
          <Icon icon={mdiLockOpenVariantOutline} size="64" class="text-success/90" />
        </div>
      {:else}
        <div class:text-danger={isBadPassword} class:text-primary={!isBadPassword}>
          <Icon icon={mdiLockOutline} size="64" />
        </div>
      {/if}

      <p class="text-center text-sm" style="text-wrap: pretty;">{$t('enter_your_password_locked_folder_subtitle')}</p>

      <Field label={$t('password')} class="w-full">
        <PasswordInput id="password" autofocus bind:value={password} autocomplete="current-password" />
      </Field>

      <div class="flex w-full justify-between gap-2">
        <Button type="button" color="secondary" href={Route.photos()}>{$t('cancel')}</Button>
        <Button type="submit">{$t('continue')}</Button>
      </div>
    </form>
  </div>
</AuthPageLayout>
