import type { NextFunction, Request, Response } from 'express';
import { sessionService } from '../services/session.service.js';
import { HttpError } from './error-handler.js';

declare global {
  namespace Express {
    interface Request {
      accountId?: string;
    }
  }
}

/// Finds out who the token the app got when it signed in belongs to. Every
/// route that reads or changes someone's data must sit behind this: it's the
/// only place where it is decided who a request is from.
export async function requireAuth(req: Request, _res: Response, next: NextFunction) {
  const header = req.headers.authorization;
  const token = header?.startsWith('Bearer ') ? header.slice('Bearer '.length) : undefined;
  if (!token) {
    next(new HttpError(401, 'Missing bearer token'));
    return;
  }

  // A rejection escaping this function would crash the process for everyone.
  try {
    const accountId = await sessionService.accountFor(token);
    if (accountId) req.accountId = accountId;
    next(accountId ? undefined : new HttpError(401, 'Invalid or expired token'));
  } catch (error) {
    next(error);
  }
}
