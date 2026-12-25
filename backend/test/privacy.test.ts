import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { after, beforeEach, test } from 'node:test';
import { api, env, prisma, resetPeople, shutDown } from './setup.js';

beforeEach(async () => {
  await resetPeople();
  await prisma.otpVerification.deleteMany();
  env.ALLOW_TEST_SIGN_IN_CODE = true;
});
after(shutDown);

test('strangers cannot use the AI service', async () => {
  assert.equal((await api('POST', '/ai/text', { body: { message: 'hello' } })).status, 401);
  assert.equal((await api('POST', '/ai/voice')).status, 401);
  assert.equal((await api('POST', '/ai/ambient')).status, 401);
  assert.equal((await api('POST', '/ai/text', { as: 'her', body: { message: 'hello' } })).status, 200);
});

test('one account cannot use up the AI service, or block another', async () => {
  const uses = await Promise.all(Array.from({ length: 40 }, () => api('POST', '/ai/voice', { as: 'stranger' })));
  assert.ok(uses.some((use) => use.status === 429));
  assert.notEqual((await api('POST', '/ai/voice', { as: 'her' })).status, 429);
});

test('the test sign-in code works only where it has been switched on', async () => {
  const person = { phoneNumber: '+910000000001', role: 'PROTECTED' };
  const sent = await api('POST', '/auth/send-otp', { body: person });
  assert.deepEqual([sent.status, sent.body.mock], [200, true]);

  env.ALLOW_TEST_SIGN_IN_CODE = false;
  assert.equal((await api('POST', '/auth/verify-otp', { body: { ...person, code: '000000' } })).status, 503);
  const refused = await api('POST', '/auth/send-otp', { body: person });
  assert.equal(refused.status, 503);
  assert.equal(await prisma.otpVerification.count(), 1);
});

test('a live server refuses to start with the test sign-in code switched on, and it is off by default', () => {
  const start = (extra: object) =>
    execFileSync('node', ['--import', 'tsx', '-e', "import('./src/config/env.ts').then((m) => console.log(m.env.ALLOW_TEST_SIGN_IN_CODE))"], {
      env: { ...process.env, ALLOW_TEST_SIGN_IN_CODE: '', ...extra },
      stdio: 'pipe',
    }).toString().trim();
  assert.equal(start({}), 'false');
  assert.equal(start({ NODE_ENV: 'production' }), 'false');
  assert.throws(() => start({ NODE_ENV: 'production', ALLOW_TEST_SIGN_IN_CODE: 'true' }), /ALLOW_TEST_SIGN_IN_CODE/);
});

test('she can remove a guardian, who then sees nothing of hers, even mid-SOS', async () => {
  const id = randomUUID();
  await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'threatened', latitude: 1, longitude: 1 } });
  await api('PATCH', `/incidents/${id}/response`, { as: 'guardian', body: { response: 'ON_THE_WAY' } });
  const mine = async () => (await api('GET', '/guardian/relationships', { as: 'her' })).body.relationships;
  const amma = (await mine()).find((r: any) => r.label === 'Amma');

  assert.equal((await api('DELETE', `/guardian/relationships/${amma.relationshipId}`, { as: 'her' })).status, 204);

  const seen = (await api('GET', '/incidents/alerts', { as: 'guardian' })).body;
  assert.deepEqual([seen.alerts, seen.ended], [[], []]);
  assert.equal((await api('PATCH', `/incidents/${id}/response`, { as: 'guardian', body: { response: 'SAFE' } })).status, 403);
  assert.deepEqual((await api('GET', '/guardian/protected-users', { as: 'guardian' })).body.protectedUsers, []);
  assert.deepEqual((await mine()).map((r: any) => r.guardianPhoneNumber), ['+910000000004']);
  const { guardians } = (await api('PATCH', `/incidents/${id}`, { as: 'her', body: {} })).body;
  assert.deepEqual(guardians.map((g: any) => g.phoneNumber), ['+910000000004']);
  assert.equal((await api('GET', '/incidents/alerts', { as: 'brother' })).body.alerts.length, 1);
});

test("nobody else can remove her guardians, and a removed one can't let themselves back in", async () => {
  const link = await prisma.guardianRelationship.findFirstOrThrow({ where: { label: 'Amma' } });
  for (const who of ['guardian', 'brother', 'outsider', 'stranger']) {
    const attempt = await api('DELETE', `/guardian/relationships/${link.id}`, { as: who });
    assert.ok([403, 404].includes(attempt.status), who);
  }
  assert.equal(await prisma.guardianRelationship.count(), 2);

  await api('DELETE', `/guardian/relationships/${link.id}`, { as: 'her' });
  const back = await api('POST', `/guardian/invites/${link.id}/respond`, { as: 'guardian', body: { accept: true } });
  assert.equal(back.status, 404);
  assert.equal((await api('DELETE', `/guardian/relationships/${link.id}`, { as: 'her' })).status, 404);
});
