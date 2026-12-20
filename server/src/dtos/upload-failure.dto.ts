import { createZodDto } from '@immich/nestjs-standard-schema/zod';
import z from 'zod';

export const UPLOAD_FAILURE_REPORTS_PER_USER = 50;
const MAX_REASONS = 10;
const MAX_COUNT = 100_000;

const UploadFailureReportSchema = z
  .strictObject({
    locked: z.int().min(0).max(MAX_COUNT).describe('Locked-folder items that failed to upload'),
    safetyNet: z.int().min(0).max(MAX_COUNT).describe('Safety-net items that failed to upload'),
    reasons: z
      .record(
        z.string().regex(/^[a-z][a-z -]{0,31}$/),
        z.int().min(1).max(MAX_COUNT).describe('Number of failures with this reason'),
      )
      .refine((reasons) => Object.keys(reasons).length <= MAX_REASONS, `At most ${MAX_REASONS} reasons`)
      .describe('Failure counts by short error class'),
    appVersion: z.string().max(32).describe('App version that made the report'),
  })
  .refine(({ locked, safetyNet }) => locked + safetyNet > 0, 'A report needs at least one failed item')
  .meta({ id: 'UploadFailureReportDto' });

export class UploadFailureReportDto extends createZodDto(UploadFailureReportSchema) {}

export type StoredUploadFailureReport = UploadFailureReportDto & { id: string; createdAt: string };
