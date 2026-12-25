import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { sendOtp, verifyOtp, refresh, signOut } from '../controllers/auth.controller.js';
import { asyncHandler } from '../lib/async-handler.js';

export const authRouter = Router();

// IP-level backstop on top of the per-phone DB check inside sendOtp itself.
const signInRateLimit = rateLimit({
  windowMs: 15 * 60_000,
  limit: 300,
  standardHeaders: true,
  legacyHeaders: false,
});

// Separate from sign-in, and far larger. Every open app renews its
// short-lived token about once a minute, many phones can share one address,
// and a refused renewal stops that phone's SOS from being sent.
const refreshRateLimit = rateLimit({
  windowMs: 15 * 60_000,
  limit: 6000,
  standardHeaders: true,
  legacyHeaders: false,
});

authRouter.post('/refresh', refreshRateLimit, asyncHandler(refresh));

authRouter.use(signInRateLimit);
authRouter.post('/send-otp', asyncHandler(sendOtp));
authRouter.post('/verify-otp', asyncHandler(verifyOtp));
authRouter.post('/sign-out', asyncHandler(signOut));
