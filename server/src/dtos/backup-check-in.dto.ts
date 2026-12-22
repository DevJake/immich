import { createZodDto } from '@immich/nestjs-standard-schema/zod';
import z from 'zod';

const MAX_WAITING = 10_000_000;

const isoDatetime = () => z.iso.datetime({ offset: true });

const BackupPhotoAccessSchema = z
  .enum(['full', 'limited', 'denied'])
  .describe('How much of the photo library the app may read')
  .meta({ id: 'BackupPhotoAccess' });

const BackupCheckInSchema = z
  .strictObject({
    appVersion: z.string().max(32).describe('App version that checked in'),
    lastUploadAt: isoDatetime().nullable().describe('When the phone last uploaded a timeline item, if ever'),
    waitingCount: z.int().min(0).max(MAX_WAITING).describe('Timeline items still waiting to upload'),
    privateWaitingCount: z
      .int()
      .min(0)
      .max(MAX_WAITING)
      .optional()
      .describe('Hidden and Safety Net items still waiting to upload, shown to admins only'),
    refusedCount: z
      .int()
      .min(0)
      .max(MAX_WAITING)
      .optional()
      .describe('Timeline items the phone will not upload because the server does not accept their file type'),
    missingVideoCount: z
      .int()
      .min(0)
      .max(MAX_WAITING)
      .optional()
      .describe('Timeline Live Photos on the phone whose copy on the server has no video'),
    backgroundRefreshAvailable: z.boolean().describe('Whether the phone lets the app run in the background'),
    lowPowerMode: z.boolean().describe('Whether Low Power Mode is on'),
    photoAccess: BackupPhotoAccessSchema,
  })
  .meta({ id: 'BackupCheckInDto' });

export class BackupCheckInDto extends createZodDto(BackupCheckInSchema) {}

const BackupCheckInResponseSchema = z
  .object({
    userId: z.uuidv4().describe('User who checked in'),
    receivedAt: isoDatetime().describe('When the server received the check-in'),
    lowPowerModeSince: isoDatetime()
      .nullable()
      .describe('Since when Low Power Mode has been reported on without a break'),
    appVersion: z.string().describe('App version that checked in'),
    lastUploadAt: isoDatetime().nullable().describe('When the phone last uploaded a timeline item, if ever'),
    waitingCount: z.int().describe('Timeline items still waiting to upload'),
    privateWaitingCount: z.int().optional().describe('Hidden and Safety Net items still waiting to upload'),
    refusedCount: z.int().optional().describe('Timeline items whose file type the server does not accept'),
    missingVideoCount: z.int().optional().describe('Timeline Live Photos stored without their video'),
    backgroundRefreshAvailable: z.boolean().describe('Whether the phone lets the app run in the background'),
    lowPowerMode: z.boolean().describe('Whether Low Power Mode is on'),
    photoAccess: BackupPhotoAccessSchema,
  })
  .meta({ id: 'BackupCheckInResponseDto' });

export class BackupCheckInResponseDto extends createZodDto(BackupCheckInResponseSchema) {}

export type StoredBackupCheckIn = Omit<BackupCheckInResponseDto, 'userId'>;
