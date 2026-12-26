import 'dotenv/config';
import { z } from 'zod';

const envSchema = z
  .object({
    PORT: z.coerce.number().default(4000),
    // Which network address to listen on. Unset = all of them. Behind a proxy
    // or tunnel on the same machine, use 127.0.0.1 so nothing can go around it.
    HOST: z.string().optional(),
    NODE_ENV: z.enum(['development', 'production', 'test']).default('development'),
    CORS_ORIGINS: z
      .string()
      .default('')
      .transform((value) => value.split(',').map((origin) => origin.trim()).filter(Boolean)),

    // How many proxies (load balancer, nginx, tunnel) sit in front of this
    // server. 0 = none. Set too low, everyone behind the proxy shares one rate
    // limit; set too high, callers can fake their address.
    TRUST_PROXY_HOPS: z.coerce.number().int().min(0).default(0),

    // Lets anyone sign in as any phone number with the code 000000, because no
    // SMS provider is connected yet. For development only.
    ALLOW_TEST_SIGN_IN_CODE: z
      .string()
      .optional()
      .transform((value) => value === 'true'),

    CLERK_SECRET_KEY: z.string().min(1, 'CLERK_SECRET_KEY is required'),
    CLERK_PUBLISHABLE_KEY: z.string().min(1, 'CLERK_PUBLISHABLE_KEY is required'),

    // People who may sign in before an SMS provider is connected, each with a
    // private code of their own: "+910000000001:48151623,+910000000002:...".
    // Safe on a live server, as it lets in only these numbers.
    TESTER_CODES: z
      .string()
      .default('')
      .transform((value, context) => {
        const testers = new Map<string, string>();
        for (const entry of value.split(',').map((part) => part.trim()).filter(Boolean)) {
          const match = /^(\+[1-9]\d{7,14}):(\d{8})$/.exec(entry);
          if (!match) {
            context.addIssue({ code: 'custom', message: 'TESTER_CODES must look like +910000000001:12345678, with 8-digit codes' });
            return z.NEVER;
          }
          testers.set(match[1]!, match[2]!);
        }
        return testers;
      }),

    // Admin-provisioned Sarvam AI key. Lives only here — the app never sees
    // it, so it can't be extracted from the client or its network traffic.
    SARVAM_API_KEY: z.string().min(1, 'SARVAM_API_KEY is required'),

    DATABASE_URL: z.string().min(1, 'DATABASE_URL is required'),
  })
  .refine((config) => !(config.ALLOW_TEST_SIGN_IN_CODE && config.NODE_ENV === 'production'), {
    path: ['ALLOW_TEST_SIGN_IN_CODE'],
    message: 'ALLOW_TEST_SIGN_IN_CODE must be off in production: it lets anyone sign in as anyone',
  });

const parsed = envSchema.safeParse(process.env);

if (!parsed.success) {
  console.error('Invalid environment configuration:');
  console.error(parsed.error.flatten().fieldErrors);
  throw new Error('Invalid environment configuration. See errors above.');
}

export const env = parsed.data;
