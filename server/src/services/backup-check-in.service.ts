import { Injectable } from '@nestjs/common';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { BackupCheckInDto, BackupCheckInResponseDto, StoredBackupCheckIn } from 'src/dtos/backup-check-in.dto.js';
import { DatabaseLock, SystemMetadataKey } from 'src/enum.js';
import { BaseService } from 'src/services/base.service.js';

type BackupCheckInsByUser = Record<string, StoredBackupCheckIn>;

@Injectable()
export class BackupCheckInService extends BaseService {
  async checkIn(auth: AuthDto, dto: BackupCheckInDto): Promise<void> {
    await this.databaseRepository.withLock(DatabaseLock.ForkPhoneReports, () => this.replaceCheckIn(auth, dto));
  }

  private async replaceCheckIn(auth: AuthDto, dto: BackupCheckInDto): Promise<void> {
    const stored = await this.stored();
    const previous = stored[auth.user.id];
    const receivedAt = new Date().toISOString();
    const checkIn: StoredBackupCheckIn = {
      receivedAt,
      lowPowerModeSince: dto.lowPowerMode ? lowPowerModeSince(previous, receivedAt) : null,
      appVersion: dto.appVersion,
      lastUploadAt: dto.lastUploadAt,
      waitingCount: dto.waitingCount,
      privateWaitingCount: dto.privateWaitingCount ?? 0,
      refusedCount: dto.refusedCount ?? 0,
      missingVideoCount: dto.missingVideoCount ?? 0,
      backgroundRefreshAvailable: dto.backgroundRefreshAvailable,
      lowPowerMode: dto.lowPowerMode,
      photoAccess: dto.photoAccess,
    };
    await this.systemMetadataRepository.set(SystemMetadataKey.BackupCheckIns, { ...stored, [auth.user.id]: checkIn });
  }

  async getAll(): Promise<BackupCheckInResponseDto[]> {
    const stored = await this.stored();
    return Object.entries(stored)
      .toSorted(([a], [b]) => a.localeCompare(b))
      .map(([userId, checkIn]) => ({ userId, ...checkIn }));
  }

  private async stored(): Promise<BackupCheckInsByUser> {
    return ((await this.systemMetadataRepository.get(SystemMetadataKey.BackupCheckIns)) ?? {}) as BackupCheckInsByUser;
  }
}

const lowPowerModeSince = (previous: StoredBackupCheckIn | undefined, receivedAt: string) =>
  previous?.lowPowerMode && previous.lowPowerModeSince ? previous.lowPowerModeSince : receivedAt;
