import { Injectable } from '@nestjs/common';
import { AuthDto } from 'src/dtos/auth.dto.js';
import {
  StoredUploadFailureReport,
  UPLOAD_FAILURE_REPORTS_PER_USER,
  UploadFailureReportDto,
} from 'src/dtos/upload-failure.dto.js';
import { DatabaseLock, SystemMetadataKey } from 'src/enum.js';
import { BaseService } from 'src/services/base.service.js';

type UploadFailureReportsByUser = Record<string, StoredUploadFailureReport[]>;

@Injectable()
export class UploadFailureService extends BaseService {
  async report(auth: AuthDto, dto: UploadFailureReportDto): Promise<void> {
    const key = SystemMetadataKey.UploadFailureReports;
    const report: StoredUploadFailureReport = {
      id: this.cryptoRepository.randomUUID(),
      createdAt: new Date().toISOString(),
      locked: dto.locked,
      safetyNet: dto.safetyNet,
      reasons: dto.reasons,
      appVersion: dto.appVersion,
    };
    await this.databaseRepository.withLock(DatabaseLock.ForkPhoneReports, async () => {
      const stored = ((await this.systemMetadataRepository.get(key)) ?? {}) as UploadFailureReportsByUser;
      const reports = [...(stored[auth.user.id] ?? []), report].slice(-UPLOAD_FAILURE_REPORTS_PER_USER);
      await this.systemMetadataRepository.set(key, { ...stored, [auth.user.id]: reports });
    });
  }
}
