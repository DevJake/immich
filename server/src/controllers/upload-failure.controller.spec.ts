import request from 'supertest';
import { UploadFailureController } from 'src/controllers/upload-failure.controller.js';
import { UploadFailureService } from 'src/services/upload-failure.service.js';
import { ControllerContext, controllerSetup, mockBaseService } from 'test/utils.js';

describe(UploadFailureController.name, () => {
  let ctx: ControllerContext;
  const service = mockBaseService(UploadFailureService);

  beforeAll(async () => {
    ctx = await controllerSetup(UploadFailureController, [{ provide: UploadFailureService, useValue: service }]);
    return () => ctx.close();
  });

  beforeEach(() => {
    service.resetAllMocks();
    ctx.reset();
  });

  describe('POST /fork/upload-failures', () => {
    const valid = { locked: 2, safetyNet: 1, reasons: { 'asset not found': 2, network: 1 }, appVersion: '4.0.0' };

    it('should be an authenticated route', async () => {
      await request(ctx.getHttpServer()).post('/fork/upload-failures').send(valid);
      expect(ctx.authenticate).toHaveBeenCalled();
    });

    it('should store a valid report and answer 204', async () => {
      const { status } = await request(ctx.getHttpServer()).post('/fork/upload-failures').send(valid);
      expect(status).toEqual(204);
      expect(service.report).toHaveBeenCalledWith(undefined, valid);
    });

    it('should refuse a report without failed items', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/upload-failures')
        .send({ ...valid, locked: 0, safetyNet: 0 });
      expect(status).toEqual(400);
      expect(service.report).not.toHaveBeenCalled();
    });

    it('should refuse a reason that looks like a file name', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/upload-failures')
        .send({ ...valid, reasons: { 'IMG_0001.HEIC': 1 } });
      expect(status).toEqual(400);
      expect(service.report).not.toHaveBeenCalled();
    });

    it('should refuse unknown fields', async () => {
      const { status } = await request(ctx.getHttpServer())
        .post('/fork/upload-failures')
        .send({ ...valid, fileNames: ['IMG_0001.HEIC'] });
      expect(status).toEqual(400);
      expect(service.report).not.toHaveBeenCalled();
    });
  });
});
