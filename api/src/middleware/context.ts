import { randomUUID } from 'crypto';
import type { NextFunction, Request, Response } from 'express';

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      id: string;
      rawBody?: Buffer;
      auth?: { userId: string; email?: string; aal: string; token: string };
      staff?: { roles: string[] };
    }
  }
}

export function requestContext(req: Request, res: Response, next: NextFunction) {
  const incoming = req.header('x-request-id');
  req.id = incoming && /^[\w-]{8,64}$/.test(incoming) ? incoming : randomUUID();
  res.setHeader('x-request-id', req.id);
  const start = Date.now();
  res.on('finish', () => {
    console.log(JSON.stringify({ level: 'info', request_id: req.id, method: req.method, path: req.path, status: res.statusCode, ms: Date.now() - start }));
  });
  next();
}
