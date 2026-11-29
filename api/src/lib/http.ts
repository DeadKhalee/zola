import type { NextFunction, Request, RequestHandler, Response } from 'express';
import { AppError } from '../errors';
import { q } from '../db';
import { sha256, canonicalJson } from './crypto';

/** Wrap an async handler; returned value is sent as { data, meta }. */
export const h = (fn: (req: Request, res: Response) => Promise<any>): RequestHandler => (req, res, next) => {
  fn(req, res)
    .then((data) => {
      if (data !== undefined && !res.headersSent) res.json({ data, meta: { request_id: req.id } });
    })
    .catch(next);
};

/** Cursor pagination helpers (opaque base64 cursor). */
export const encodeCursor = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
export const decodeCursor = (c?: string) => {
  if (!c) return undefined;
  try { return JSON.parse(Buffer.from(c, 'base64url').toString()); } catch { throw new AppError('INVALID_CURSOR', 400, 'Invalid cursor.'); }
};
export const pageSize = (v: unknown, def = 25, max = 100) => Math.min(Math.max(parseInt(String(v ?? def), 10) || def, 1), max);

export const idemKey = (req: Request) => {
  const key = req.header('idempotency-key');
  if (!key || key.length < 8 || key.length > 128 || !/^[\w.:-]+$/.test(key)) {
    throw new AppError('IDEMPOTENCY_KEY_REQUIRED', 400, 'An Idempotency-Key header (8-128 chars) is required.');
  }
  return key;
};

/**
 * Idempotent mutation. Same key + same request => original response replayed; same key + different request => 422.
 * (SQL functions are additionally idempotent on their own keys.)
 */
export const idem = (operation: string, fn: (req: Request, res: Response, key: string) => Promise<any>): RequestHandler =>
  async (req: Request, res: Response, next: NextFunction) => {
    try {
      const key = idemKey(req);
      const principal = req.auth!.userId;
      const hash = sha256(canonicalJson({ m: req.method, p: req.route?.path ?? req.path, params: req.params, body: req.body ?? null }));
      const ins = await q(
        `insert into idempotency_keys (principal_type, principal_id, operation, key, request_hash)
         values ('user', $1, $2, $3, $4) on conflict do nothing returning id`,
        [principal, operation, key, hash],
      );
      if (!ins.rowCount) {
        const ex = (await q(`select request_hash, response_status, response_body from idempotency_keys
                              where principal_type='user' and principal_id=$1 and operation=$2 and key=$3`, [principal, operation, key])).rows[0];
        if (!ex) throw new AppError('TRY_AGAIN', 503, 'Please retry.', true);
        if (ex.request_hash !== hash) throw new AppError('IDEMPOTENCY_KEY_REUSED', 422, 'This Idempotency-Key was used with a different request.');
        if (ex.response_status) {
          res.setHeader('idempotent-replay', 'true');
          return void res.status(ex.response_status).json(ex.response_body);
        }
        throw new AppError('REQUEST_IN_PROGRESS', 409, 'The original request is still being processed.', true);
      }
      try {
        const data = await fn(req, res, key);
        const body = { data, meta: { request_id: req.id } };
        await q(`update idempotency_keys set response_status=$1, response_body=$2 where principal_type='user' and principal_id=$3 and operation=$4 and key=$5`,
          [res.statusCode, JSON.stringify(body), principal, operation, key]);
        res.json(body);
      } catch (e) {
        // failed attempt: free the key so a corrected/retried request can run (SQL layer stays idempotent)
        await q(`delete from idempotency_keys where principal_type='user' and principal_id=$1 and operation=$2 and key=$3 and response_status is null`,
          [principal, operation, key]).catch(() => undefined);
        throw e;
      }
    } catch (e) {
      next(e);
    }
  };
