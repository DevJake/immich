import request from 'supertest';
import { BackupCheckInController } from 'src/controllers/backup-check-in.controller.js';
import { BackupCheckInService } from 'src/services/backup-check-in.service.js';
import { ControllerContext, controllerSetup, mockBaseService } from 'test/utils.js';

describe(BackupCheckInController.name, () => {
  let ctx: ControllerContext;
  const service = mockBaseService(BackupCheckInService);

  beforeAll(async () => {
    ctx = await controllerSetup(BackupCheckInController, [{ provide: BackupCheckInService, useValue: service }]);
    return () => ctx.close();
  });

  beforeEach(() => {
    service.resetAllMocks();
    ctx.reset();
  });

  describe('POST /fork/backup-check-ins', () => {
    const valid = {
      appVersion: '4.0.0',
      lastUploadAt: '2026-12-20T10:00:00.000Z',
      waitingCount: 12,
      backgroundRefreshAvailable: true,
      lowPowerMode: false,
      photoAccess: 'full',
    };

    it('should be an authenticated route', async () => {
      await request(ctx.getHttpServer()).post('/fork/backup-check-ins').send(valid);
      expect(ctx.authenticate).toHaveBeenCalled();
    });

    it('should store a valid check-in and answer 204', async () => {
      const { status } = await request(ctx.getHttpServer()).post('/fork/backup-check-ins').send(valid);
      expect(status).toEqual(204);
      expect(service.checkIn).toHaveBeenCalledWith(undefined, valid);
    });

    it('should accept a phone that has never uploaded', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/backup-check-ins')
        .send({ ...valid, lastUploadAt: null });
      expect(status).toEqual(204);
    });

    it('should refuse an unknown photo access level', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/backup-check-ins')
        .send({ ...valid, photoAccess: 'some' });
      expect(status).toEqual(400);
      expect(service.checkIn).not.toHaveBeenCalled();
    });

    it('should refuse private counts and other unknown fields', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/backup-check-ins')
        .send({ ...valid, lockedWaitingCount: 3 });
      expect(status).toEqual(400);
      expect(service.checkIn).not.toHaveBeenCalled();
    });

    it('should refuse a negative waiting count', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/backup-check-ins')
        .send({ ...valid, waitingCount: -1 });
      expect(status).toEqual(400);
      expect(service.checkIn).not.toHaveBeenCalled();
    });
  });

  describe('GET /fork/backup-check-ins', () => {
    it('should be an authenticated admin route', async () => {
      await request(ctx.getHttpServer()).get('/fork/backup-check-ins');
      expect(ctx.authenticate).toHaveBeenCalledWith(
        expect.objectContaining({ metadata: expect.objectContaining({ adminRoute: true }) }),
      );
    });
  });
});
