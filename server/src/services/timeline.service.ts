import { BadRequestException, ForbiddenException, Injectable } from '@nestjs/common';
import { AuthDto, isMetadataHidden } from 'src/dtos/auth.dto.js';
import { TimeBucketAssetDto, TimeBucketDto, TimeBucketsResponseDto } from 'src/dtos/time-bucket.dto.js';
import { AssetVisibility, Permission } from 'src/enum.js';
import { TimeBucketOptions } from 'src/repositories/asset.repository.js';
import { BaseService } from 'src/services/base.service.js';
import { requireElevatedPermission } from 'src/utils/access.js';
import { getMyPartnerIds } from 'src/utils/asset.util.js';
import { isAdminStartedViewAs, lockedDeviceImportsOption } from 'src/utils/device-import.js';

@Injectable()
export class TimelineService extends BaseService {
  async getTimeBuckets(auth: AuthDto, dto: TimeBucketDto): Promise<TimeBucketsResponseDto[]> {
    await this.timeBucketChecks(auth, dto);
    const timeBucketOptions = await this.buildTimeBucketOptions(auth, dto);
    return await this.assetRepository.getTimeBuckets(timeBucketOptions, auth);
  }

  // pre-jsonified response
  async getTimeBucket(auth: AuthDto, dto: TimeBucketAssetDto): Promise<string> {
    await this.timeBucketChecks(auth, dto);
    const timeBucketOptions = await this.buildTimeBucketOptions(auth, { ...dto });

    // TODO: use id cursor for pagination
    const bucket = await this.assetRepository.getTimeBucket(dto.timeBucket, timeBucketOptions, auth);
    return bucket.assets;
  }

  private async buildTimeBucketOptions(auth: AuthDto, dto: TimeBucketDto): Promise<TimeBucketOptions> {
    const { userId, ...options } = dto;
    let userIds: string[] | undefined;

    if (userId) {
      userIds = [userId];
      if (dto.withPartners) {
        const partnerIds = await getMyPartnerIds({
          userId: auth.user.id,
          repository: this.partnerRepository,
          timelineEnabled: !options.personId || undefined,
        });
        userIds.push(...partnerIds);
      }
    }

    return {
      ...options,
      visibility: options.safetyNet ? AssetVisibility.Hidden : options.visibility,
      userIds,
      ...(await lockedDeviceImportsOption(auth, this.userRepository, options.visibility === AssetVisibility.Locked)),
    };
  }

  private async requireSafetyNetAccess(auth: AuthDto, dto: TimeBucketDto) {
    await this.requireHiddenAccess(auth);

    const isOnlyTheViewedUser =
      (!dto.userId || dto.userId === auth.user.id) && !dto.withPartners && !dto.albumId && !dto.personId && !dto.tagId;
    if (!isOnlyTheViewedUser) {
      throw new ForbiddenException("The safety net only shows the viewed account's own assets");
    }
  }

  private async requireHiddenAccess(auth: AuthDto) {
    if (auth.sharedLink || !(await this.isAdminOrAdminViewingAs(auth))) {
      throw new ForbiddenException('Only an admin, or an admin viewing as a user, can see hidden assets');
    }
  }

  private async isAdminOrAdminViewingAs(auth: AuthDto) {
    if (!auth.session?.viewAsBy) {
      return auth.user.isAdmin;
    }

    return isAdminStartedViewAs(auth, this.userRepository);
  }

  private async timeBucketChecks(auth: AuthDto, dto: TimeBucketDto) {
    if (dto.safetyNet) {
      await this.requireSafetyNetAccess(auth, dto);
    }

    if (dto.visibility === AssetVisibility.Locked) {
      requireElevatedPermission(auth);
    }

    if (dto.albumId) {
      await this.requireAccess({ auth, permission: Permission.AlbumRead, ids: [dto.albumId] });
    } else {
      dto.userId ||= auth.user.id;
    }

    if (dto.userId) {
      await this.requireAccess({ auth, permission: Permission.TimelineRead, ids: [dto.userId] });
    }

    const includesOtherUsers = dto.withPartners || (dto.userId && dto.userId !== auth.user.id);
    if (includesOtherUsers) {
      dto.visibility ??= AssetVisibility.Timeline;
      if (dto.visibility !== AssetVisibility.Timeline || dto.isTrashed || dto.isFavorite !== undefined) {
        throw new BadRequestException(
          'Only non-archived, non-trashed, non-favorited, non-locked assets can be requested for other users',
        );
      }
    }

    if (!dto.safetyNet && dto.visibility === AssetVisibility.Hidden) {
      await this.requireHiddenAccess(auth);
    }

    if (dto.tagId) {
      await this.requireAccess({ auth, permission: Permission.TagRead, ids: [dto.tagId] });
    }

    if (!isMetadataHidden(auth)) {
      return;
    }

    dto.withCoordinates = false;
    dto.hasCoordinates = undefined;
  }
}
