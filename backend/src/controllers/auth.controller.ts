import type { Request, Response } from 'express';
import type { OtpPurpose } from '@prisma/client';
import { otpRepository } from '../repositories/otp.repository.js';
import { userRepository } from '../repositories/user.repository.js';
import { clerkAuthService, SessionEndedError } from '../services/clerk-auth.service.js';
import { sendOtpSchema, verifyOtpSchema, refreshSchema } from '../validation/auth.schemas.js';
import { env } from '../config/env.js';
import { HttpError } from '../middleware/error-handler.js';
import { logger } from '../lib/logger.js';

const SEND_OTP_WINDOW_MINUTES = 15;
const SEND_OTP_MAX_PER_WINDOW = 5;

/// A phone's purpose is derived from whether it already has a User row, never
/// taken from client input — the client's `role` field is only ever used
/// when that row doesn't exist yet (sign-up).
async function resolvePurpose(phoneNumber: string): Promise<OtpPurpose> {
  const existing = await userRepository.findByPhoneNumber(phoneNumber);
  return existing ? 'SIGN_IN' : 'SIGN_UP';
}

const SHARED_TEST_CODE = '000000';

/// No SMS provider is wired up, so the only codes are ones set on the server:
/// a tester's own, or, in development, a fixed one that everybody knows. That
/// one would let anyone in as anyone, so it stays off everywhere else.
function signInCodeFor(phoneNumber: string): string {
  const code = env.TESTER_CODES.get(phoneNumber) ?? (env.ALLOW_TEST_SIGN_IN_CODE ? SHARED_TEST_CODE : undefined);
  if (code) return code;
  logger.warn('auth: refused, because no SMS provider is connected and this number is not a tester');
  throw new HttpError(503, "This server can't send sign-in codes yet.");
}

export async function sendOtp(req: Request, res: Response) {
  const { phoneNumber, role } = sendOtpSchema.parse(req.body);
  const code = signInCodeFor(phoneNumber);

  const recentRequests = await otpRepository.countRecentRequests(
    phoneNumber,
    SEND_OTP_WINDOW_MINUTES,
  );
  if (recentRequests >= SEND_OTP_MAX_PER_WINDOW) {
    throw new HttpError(429, 'Too many OTP requests for this phone number. Try again later.');
  }

  const purpose = await resolvePurpose(phoneNumber);

  if (purpose === 'SIGN_IN') {
    const existing = await userRepository.findByPhoneNumber(phoneNumber);
    if (existing && existing.role !== role) {
      throw new HttpError(409, 'This phone number is already registered with a different role');
    }
  }

  // Nothing was sent. The app is told so, rather than pretending a text went
  // out: either the shared code works, or the tester has to know their own.
  await otpRepository.create({ phoneNumber, purpose });

  const mock = code === SHARED_TEST_CODE;
  res.status(200).json({ purpose, mock, tester: !mock });
}

export async function verifyOtp(req: Request, res: Response) {
  const { phoneNumber, role, code } = verifyOtpSchema.parse(req.body);
  const expected = signInCodeFor(phoneNumber);
  const purpose = await resolvePurpose(phoneNumber);

  const activeOtp = await otpRepository.findActive(phoneNumber, purpose);
  if (!activeOtp) {
    throw new HttpError(400, 'No active OTP request for this phone number. Request a new one.');
  }
  if (activeOtp.attempts >= activeOtp.maxAttempts) {
    throw new HttpError(429, 'Too many incorrect attempts. Request a new OTP.');
  }

  if (code !== expected) {
    await otpRepository.incrementAttempts(activeOtp.id);
    throw new HttpError(401, 'That code is not right.');
  }

  // Consumed only after every downstream step below succeeds — the mock has
  // already confirmed the code is correct at this point, but if
  // Clerk/DB provisioning fails transiently we want the same code to still
  // be usable on retry rather than forcing the user to request a new SMS.
  let user = await userRepository.findByPhoneNumber(phoneNumber);

  if (!user) {
    const clerkUserId = await clerkAuthService.findOrCreateUserForVerifiedPhone(phoneNumber);
    user = await userRepository.createWithProfile({ clerkUserId, phoneNumber, role });
    logger.info({ userId: user.id, role }, 'auth: sign-up complete');
  } else if (user.role !== role) {
    throw new HttpError(409, 'This phone number is already registered with a different role');
  }

  const session = await clerkAuthService.createSessionForUser(user.clerkUserId);

  await otpRepository.markConsumed(activeOtp.id);

  res.status(200).json({
    sessionId: session.sessionId,
    jwt: session.jwt,
    user: { id: user.id, role: user.role, phoneNumber: user.phoneNumber },
  });
}

export async function refresh(req: Request, res: Response) {
  const { sessionId } = refreshSchema.parse(req.body);

  try {
    const jwt = await clerkAuthService.refreshSessionToken(sessionId);
    res.status(200).json({ jwt });
  } catch (error) {
    // Never the session id: whoever holds one can act as that person.
    logger.warn({ err: error }, 'auth: refresh failed');
    // The app signs the person out on a 401, away from their SOS button, so
    // an outage must never look like one.
    if (error instanceof SessionEndedError) {
      throw new HttpError(401, 'Session is no longer valid. Sign in again.');
    }
    throw new HttpError(503, 'Could not check your session right now. Try again.');
  }
}

export async function signOut(req: Request, res: Response) {
  const { sessionId } = refreshSchema.parse(req.body);
  await clerkAuthService.revokeSession(sessionId);
  res.status(204).send();
}
