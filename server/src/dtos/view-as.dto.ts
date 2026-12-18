import { createZodDto } from '@immich/nestjs-standard-schema/zod';
import z from 'zod';

const ViewAsUserSchema = z
  .object({
    id: z.uuidv4().describe('User ID'),
    name: z.string().describe('User name'),
  })
  .meta({ id: 'ViewAsUserDto' });

const ViewAsStatusResponseSchema = z
  .object({
    active: z.boolean().describe('Whether the current session is a view-as session'),
    user: ViewAsUserSchema.nullable().describe('The user being viewed'),
    by: ViewAsUserSchema.nullable().describe('The admin viewing as the user'),
  })
  .meta({ id: 'ViewAsStatusResponseDto' });

const ViewAsStartResponseSchema = z
  .object({
    user: ViewAsUserSchema.describe('The user being viewed'),
  })
  .meta({ id: 'ViewAsStartResponseDto' });

const ViewAsExitResponseSchema = z
  .object({
    restored: z.boolean().describe('Whether the admin session was restored'),
  })
  .meta({ id: 'ViewAsExitResponseDto' });

export class ViewAsStatusResponseDto extends createZodDto(ViewAsStatusResponseSchema) {}
export class ViewAsStartResponseDto extends createZodDto(ViewAsStartResponseSchema) {}
export class ViewAsExitResponseDto extends createZodDto(ViewAsExitResponseSchema) {}
