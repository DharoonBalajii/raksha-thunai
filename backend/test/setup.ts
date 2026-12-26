import 'dotenv/config';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';

// Always a separate "<name>_test" database: these tests delete every row.
const url = new URL(process.env.DATABASE_URL ?? '');
if (!url.pathname.endsWith('_test')) url.pathname += '_test';
process.env.DATABASE_URL = url.href;
process.env.NODE_ENV = 'test';
process.env.SARVAM_API_KEY = 'test';
process.env.TRUST_PROXY_HOPS = '1';
process.env.ALLOW_TEST_SIGN_IN_CODE = 'true';
execFileSync('npx', ['prisma', 'db', 'push', '--skip-generate', '--accept-data-loss'], { stdio: 'pipe' });

/** The token of someone's phone; see [resetPeople]. */
export const tokenFor = (accountId: string) => `token-of-${accountId}`;

/** What Sarvam was asked for last, and what it hears and thinks. */
export const sarvam = { asked: null as FormData | null, hears: '', thinks: '{"level":"none","reason":"Ordinary talk"}' };

// Sarvam is the only thing faked; everything else is the real server.
const realFetch = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  const target = new URL(input instanceof Request ? input.url : String(input));
  if (target.hostname === '127.0.0.1') return realFetch(input, init);
  if (target.pathname === '/speech-to-text') {
    sarvam.asked = init!.body as FormData;
    return Response.json({ transcript: sarvam.hears });
  }
  if (target.pathname === '/v1/chat/completions') return Response.json({ choices: [{ message: { content: sarvam.thinks } }] });
  throw new Error(`Unexpected request to ${target.hostname}${target.pathname}`);
};

const { app } = await import('../src/app.js');
export const { prisma } = await import('../src/lib/prisma.js');
export const { env } = await import('../src/config/env.js');
const { userRepository } = await import('../src/repositories/user.repository.js');

const server = app.listen(0, '127.0.0.1');
await new Promise((resolve) => server.once('listening', resolve));
const { port } = server.address() as { port: number };

export async function api(method: string, path: string, options: { as?: string; token?: string; body?: unknown; form?: FormData; from?: string } = {}) {
  const token = options.token ?? (options.as ? tokenFor(options.as) : undefined);
  const response = await fetch(`http://127.0.0.1:${port}${path}`, {
    method,
    headers: { ...(options.form ? {} : { 'content-type': 'application/json' }), ...(token ? { authorization: `Bearer ${token}` } : {}), ...(options.from ? { 'x-forwarded-for': options.from } : {}) },
    body: options.form ?? (options.body === undefined ? undefined : JSON.stringify(options.body)),
  });
  const isJson = response.headers.get('content-type')?.includes('json');
  return { status: response.status, headers: response.headers, body: isJson ? await response.json() : null };
}

/** One protected person, two guardians who have accepted them, and people with no link to them. */
export async function resetPeople() {
  await prisma.user.deleteMany();
  const her = await userRepository.createWithProfile({ accountId: 'her', phoneNumber: '+910000000001', role: 'PROTECTED' });
  await userRepository.createWithProfile({ accountId: 'stranger', phoneNumber: '+910000000003', role: 'PROTECTED' });
  const guardians = [
    { accountId: 'guardian', phoneNumber: '+910000000002', label: 'Amma' },
    { accountId: 'brother', phoneNumber: '+910000000004', label: null },
  ];
  for (const { label, ...account } of guardians) {
    const guardian = await userRepository.createWithProfile({ ...account, role: 'GUARDIAN' });
    await prisma.guardianRelationship.create({
      data: { protectedUserId: her.protectedProfile!.id, guardianId: guardian.guardianProfile!.id, status: 'ACTIVE', label },
    });
  }
  await userRepository.createWithProfile({ accountId: 'outsider', phoneNumber: '+910000000005', role: 'GUARDIAN' });
  for (const { id, accountId } of await prisma.user.findMany()) {
    await prisma.session.create({ data: { userId: id, tokenHash: createHash('sha256').update(tokenFor(accountId)).digest('hex') } });
  }
}

export async function shutDown() {
  server.close();
  await prisma.$disconnect();
}
