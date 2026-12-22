import { ExpressionBuilder, sql } from 'kysely';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { AssetMetadataKey, AssetVisibility } from 'src/enum.js';
import { DB } from 'src/schema/index.js';

type AdminLookup = { get(userId: string, options: object): Promise<{ isAdmin: boolean } | undefined> };

export const isAdminStartedViewAs = async (auth: AuthDto, users: AdminLookup): Promise<boolean> => {
  const viewAsBy = auth.session?.viewAsBy;
  if (!viewAsBy) {
    return false;
  }

  const admin = await users.get(viewAsBy, {});
  return !!admin?.isAdmin;
};

export const isAdminOrAdminViewingAs = async (auth: AuthDto, users: AdminLookup): Promise<boolean> =>
  auth.session?.viewAsBy ? isAdminStartedViewAs(auth, users) : auth.user.isAdmin;

export const safetyNetSearchScope = async (
  auth: AuthDto,
  users: AdminLookup,
): Promise<{ safetyNetOwnerId?: string }> =>
  !auth.sharedLink && (await isAdminOrAdminViewingAs(auth, users)) ? { safetyNetOwnerId: auth.user.id } : {};

export const isNotLockedDeviceImport = (eb: ExpressionBuilder<DB, 'asset'>) =>
  eb.or([
    eb('asset.visibility', '!=', sql.lit(AssetVisibility.Locked)),
    eb.not(
      eb.exists(
        eb
          .selectFrom('asset_metadata')
          .select('asset_metadata.assetId')
          .whereRef('asset_metadata.assetId', '=', 'asset.id')
          .where('asset_metadata.key', '=', sql.lit(AssetMetadataKey.DeviceImport)),
      ),
    ),
  ]);

export const lockedDeviceImportsOption = async (
  auth: AuthDto,
  users: AdminLookup,
  mayIncludeLocked: boolean,
): Promise<{ hideLockedDeviceImports?: true }> =>
  mayIncludeLocked && !(await isAdminStartedViewAs(auth, users)) ? { hideLockedDeviceImports: true } : {};
