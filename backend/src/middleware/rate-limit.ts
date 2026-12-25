import rateLimit from 'express-rate-limit';

/// For routes behind `requireAuth`. Counts per account, not per IP address:
/// a family on one Wi-Fi, a mobile carrier, or everyone behind one proxy
/// shares an address, and none of them may use up someone else's SOS.
export function perAccountRateLimit(limitPerMinute: number) {
  return rateLimit({
    windowMs: 60_000,
    limit: limitPerMinute,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => req.clerkUserId!,
  });
}
