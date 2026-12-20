import { Body, Controller, HttpCode, HttpStatus, Post } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Endpoint, HistoryBuilder } from 'src/decorators.js';
import type { AuthDto } from 'src/dtos/auth.dto.js';
import { UploadFailureReportDto } from 'src/dtos/upload-failure.dto.js';
import { ApiTag, Permission } from 'src/enum.js';
import { Auth, Authenticated } from 'src/middleware/auth.guard.js';
import { UploadFailureService } from 'src/services/upload-failure.service.js';

@ApiTags(ApiTag.Assets)
@Controller('fork/upload-failures')
export class UploadFailureController {
  constructor(private service: UploadFailureService) {}

  @Post()
  @Authenticated({ permission: Permission.AssetUpload })
  @HttpCode(HttpStatus.NO_CONTENT)
  @Endpoint({
    summary: 'Report private upload failures',
    description: 'Record how many locked-folder and safety-net items failed to upload in one backup run on a phone.',
    history: new HistoryBuilder().added('v4.0.0').beta('v4.0.0'),
  })
  reportUploadFailures(@Auth() auth: AuthDto, @Body() dto: UploadFailureReportDto): Promise<void> {
    return this.service.report(auth, dto);
  }
}
