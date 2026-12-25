import 'dotenv/config';
import { execFileSync } from 'node:child_process';
import { createSign, generateKeyPairSync } from 'node:crypto';

// Always a separate "<name>_test" database: these tests delete every row.
const url = new URL(process.env.DATABASE_URL ?? '');
if (!url.pathname.endsWith('_test')) url.pathname += '_test';
process.env.DATABASE_URL = url.href;
process.env.NODE_ENV = 'test';
process.env.CLERK_SECRET_KEY = 'sk_test_local';
process.env.CLERK_PUBLISHABLE_KEY = `pk_test_${Buffer.from('clerk.invalid$').toString('base64')}`;
process.env.SARVAM_API_KEY = 'test';
process.env.TRUST_PROXY_HOPS = '1';
process.env.ALLOW_TEST_SIGN_IN_CODE = 'true';
execFileSync('npx', ['prisma', 'db', 'push', '--skip-generate', '--accept-data-loss'], { stdio: 'pipe' });

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const KID = 'ins_test';
const encode = (value: unknown) => Buffer.from(JSON.stringify(value)).toString('base64url');

/** A session token signed exactly the way Clerk signs one. */
export function tokenFor(clerkUserId: string, expiresInSeconds = 60) {
  const now = Math.floor(Date.now() / 1000);
  const unsigned = `${encode({ alg: 'RS256', typ: 'JWT', kid: KID })}.${encode({
    sub: clerkUserId,
    iss: 'https://clerk.invalid',
    sid: `sess_${clerkUserId}`,
    iat: now - 120,
    nbf: now - 120,
    exp: now + expiresInSeconds,
  })}`;
  return `${unsigned}.${createSign('RSA-SHA256').update(unsigned).sign(privateKey).toString('base64url')}`;
}

/** What Clerk's session-refresh endpoint does next. */
export const clerk: { refresh: () => Response | Promise<Response> } = {
  refresh: () => Response.json({ jwt: 'fresh' }),
};

// Clerk is the only thing faked; everything else is the real server.
const realFetch = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  const target = new URL(input instanceof Request ? input.url : String(input));
  if (target.hostname === '127.0.0.1') return realFetch(input, init);
  if (target.pathname.endsWith('/jwks')) {
    return Response.json({ keys: [{ ...publicKey.export({ format: 'jwk' }), kid: KID, use: 'sig', alg: 'RS256' }] });
  }
  if (target.pathname.endsWith('/dev_browser')) return Response.json({ token: 'dev' });
  if (target.pathname.endsWith('/tokens')) return clerk.refresh();
  throw new Error(`Unexpected request to ${target.hostname}${target.pathname}`);
};

const { app } = await import('../src/app.js');
export const { prisma } = await import('../src/lib/prisma.js');
export const { env } = await import('../src/config/env.js');
const { userRepository } = await import('../src/repositories/user.repository.js');

const server = app.listen(0, '127.0.0.1');
await new Promise((resolve) => server.once('listening', resolve));
const { port } = server.address() as { port: number };

export async function api(method: string, path: string, options: { as?: string; token?: string; body?: unknown; from?: string } = {}) {
  const token = options.token ?? (options.as ? tokenFor(options.as) : undefined);
  const response = await fetch(`http://127.0.0.1:${port}${path}`, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...(options.from ? { 'x-forwarded-for': options.from } : {}) },
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
  });
  const isJson = response.headers.get('content-type')?.includes('json');
  return { status: response.status, headers: response.headers, body: isJson ? await response.json() : null };
}

/** One protected person, two guardians who have accepted them, and people with no link to them. */
export async function resetPeople() {
  await prisma.user.deleteMany();
  const her = await userRepository.createWithProfile({ clerkUserId: 'her', phoneNumber: '+910000000001', role: 'PROTECTED' });
  await userRepository.createWithProfile({ clerkUserId: 'stranger', phoneNumber: '+910000000003', role: 'PROTECTED' });
  const guardians = [
    { clerkUserId: 'guardian', phoneNumber: '+910000000002', label: 'Amma' },
    { clerkUserId: 'brother', phoneNumber: '+910000000004', label: null },
  ];
  for (const { label, ...account } of guardians) {
    const guardian = await userRepository.createWithProfile({ ...account, role: 'GUARDIAN' });
    await prisma.guardianRelationship.create({
      data: { protectedUserId: her.protectedProfile!.id, guardianId: guardian.guardianProfile!.id, status: 'ACTIVE', label },
    });
  }
  await userRepository.createWithProfile({ clerkUserId: 'outsider', phoneNumber: '+910000000005', role: 'GUARDIAN' });
}

export async function shutDown() {
  server.close();
  await prisma.$disconnect();
}
