import { Body, Controller, Get, HttpCode, HttpStatus, Post } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Endpoint, HistoryBuilder } from 'src/decorators.js';
import type { AuthDto } from 'src/dtos/auth.dto.js';
import { BackupCheckInDto, BackupCheckInResponseDto } from 'src/dtos/backup-check-in.dto.js';
import { ApiTag, Permission } from 'src/enum.js';
import { Auth, Authenticated } from 'src/middleware/auth.guard.js';
import { BackupCheckInService } from 'src/services/backup-check-in.service.js';

@ApiTags(ApiTag.Assets)
@Controller('fork/backup-check-ins')
export class BackupCheckInController {
  constructor(private service: BackupCheckInService) {}

  @Post()
  @Authenticated({ permission: Permission.AssetUpload })
  @HttpCode(HttpStatus.NO_CONTENT)
  @Endpoint({
    summary: 'Check in after a backup run',
    description: 'Record the state of the backup on a phone at the end of a backup run, replacing its last check-in.',
    history: new HistoryBuilder().added('v4.0.0').beta('v4.0.0'),
  })
  checkInBackup(@Auth() auth: AuthDto, @Body() dto: BackupCheckInDto): Promise<void> {
    return this.service.checkIn(auth, dto);
  }

  @Get()
  @Authenticated({ permission: Permission.AdminUserRead, admin: true })
  @Endpoint({
    summary: 'List backup check-ins',
    description: 'List the latest backup check-in of every user who has checked in.',
    history: new HistoryBuilder().added('v4.0.0').beta('v4.0.0'),
  })
  getBackupCheckIns(): Promise<BackupCheckInResponseDto[]> {
    return this.service.getAll();
  }
}
