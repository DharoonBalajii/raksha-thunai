import type { NextFunction, Request, Response } from 'express';
import { verifyToken } from '@clerk/backend';
import { env } from '../config/env.js';
import { HttpError } from './error-handler.js';
import { logger } from '../lib/logger.js';

declare global {
  namespace Express {
    interface Request {
      clerkUserId?: string;
    }
  }
}

/// Verifies the Bearer JWT the Flutter app got from /auth/send-otp+verify-otp
/// (or a subsequent /auth/refresh) and attaches the Clerk user id it encodes.
/// Every route that reads or mutates a specific user's data must sit behind
/// this — it's the only place a request's identity is established.
export async function requireAuth(req: Request, _res: Response, next: NextFunction) {
  const header = req.headers.authorization;
  const token = header?.startsWith('Bearer ') ? header.slice('Bearer '.length) : undefined;

  if (!token) {
    next(new HttpError(401, 'Missing bearer token'));
    return;
  }

  // `verifyToken` resolves with the token's payload itself and throws on any
  // problem (expired, forged, Clerk's keys unreachable). Every failure must
  // end as a 401 here: a rejection escaping this function would crash the
  // process for everyone.
  try {
    const { sub } = await verifyToken(token, { secretKey: env.CLERK_SECRET_KEY });
    if (!sub) throw new Error('Token has no subject');
    req.clerkUserId = sub;
  } catch (err) {
    logger.warn({ err }, 'requireAuth: token refused');
    next(new HttpError(401, 'Invalid or expired token'));
    return;
  }
  next();
}
