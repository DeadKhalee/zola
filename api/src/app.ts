import cors from 'cors';
import express from 'express';
import helmet from 'helmet';
import { config } from './config';
import { q } from './db';
import { AppError, errorHandler } from './errors';
import { requestContext } from './middleware/context';
import { admin } from './routes/admin';
import { advertiser } from './routes/advertiser';
import { user } from './routes/user';
import { webhooks } from './routes/webhooks';

export function createApp() {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', 1);
  app.use(requestContext);
  app.use(helmet());
  const cfg = config();
  const allowedOrigins = new Set(cfg.CORS_ORIGINS.split(',').map((s) => s.trim()).filter(Boolean));
  app.use(cors({
    origin(origin, callback) {
      const localDevelopmentOrigin = cfg.NODE_ENV === 'development' && /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin ?? '');
      callback(null, !origin || allowedOrigins.has(origin) || localDevelopmentOrigin);
    },
    credentials: false,
  }));

  app.get('/healthz', (_req, res) => void res.json({ ok: true }));
  app.get('/readyz', async (_req, res) => {
    try { await q('select 1'); res.json({ ok: true }); } catch { res.status(503).json({ ok: false }); }
  });

  app.use('/v1', webhooks);                                   // raw body parser lives in the route
  app.use(express.json({ limit: '64kb' }));
  app.use('/v1/admin', admin);
  app.use('/v1', advertiser);
  app.use('/v1', user);
  app.use((_req, _res, next) => next(new AppError('NOT_FOUND', 404, 'Not found.')));
  app.use(errorHandler);
  return app;
}
