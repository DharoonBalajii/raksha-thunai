import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { after, beforeEach, test } from 'node:test';
import { api, env, prisma, resetPeople, sarvam, shutDown } from './setup.js';

beforeEach(async () => {
  await resetPeople();
  await prisma.otpVerification.deleteMany();
  env.ALLOW_TEST_SIGN_IN_CODE = true;
  env.TESTER_CODES = new Map();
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

test('someone new signs up, and signs in to the same account later', async () => {
  const guardian = { phoneNumber: '+910000000077', role: 'GUARDIAN' };
  const signIn = async () => {
    await api('POST', '/auth/send-otp', { body: guardian });
    return (await api('POST', '/auth/verify-otp', { body: { ...guardian, code: '000000' } })).body;
  };
  const [first, second] = [await signIn(), await signIn()];
  assert.equal(second.user.id, first.user.id);
  assert.notEqual(second.jwt, first.jwt);
  assert.equal((await api('GET', '/incidents/alerts', { token: first.jwt })).status, 200);
});

test('her secret word is listened for, and a bad one never stops the listening', async () => {
  const ambient = async (listenFor?: string) => {
    const form = new FormData();
    form.set('audio', new Blob(['sound'], { type: 'audio/mp4' }), 'clip.m4a');
    if (listenFor !== undefined) form.set('listenFor', listenFor);
    return api('POST', '/ai/ambient', { as: 'her', form });
  };
  sarvam.hears = 'அந்த pineapple எங்கே';
  const heard = await ambient('pineapple');
  assert.deepEqual([heard.status, heard.body.transcript], [200, sarvam.hears]);
  assert.deepEqual([sarvam.asked!.get('mode'), sarvam.asked!.get('keyterms')], ['codemix', '["pineapple"]']);
  for (const none of [undefined, '', 'x'.repeat(65)]) {
    assert.equal((await ambient(none)).status, 200);
    assert.equal(sarvam.asked!.get('keyterms'), null);
  }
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

test('a listed tester signs in with their own code, and nobody else gets in', async () => {
  env.ALLOW_TEST_SIGN_IN_CODE = false;
  env.TESTER_CODES = new Map([['+910000000001', '48151623'], ['+910000000002', '27182818']]);
  const her = { phoneNumber: '+910000000001', role: 'PROTECTED' };
  const send = (body: object) => api('POST', '/auth/send-otp', { body });
  const verify = async (code: string, body: object = her) => (await api('POST', '/auth/verify-otp', { body: { ...body, code } })).status;

  const sent = await send(her);
  assert.deepEqual([sent.status, sent.body.mock, sent.body.tester], [200, false, true]);
  assert.equal(await verify('000000'), 401);
  assert.equal(await verify('27182818'), 401, "another tester's code");
  assert.equal((await send({ phoneNumber: '+910000000003', role: 'PROTECTED' })).status, 503);
  assert.equal(await verify('48151623', { phoneNumber: '+910000000003', role: 'PROTECTED' }), 503);

  const signedIn = await api('POST', '/auth/verify-otp', { body: { ...her, code: '48151623' } });
  assert.deepEqual([signedIn.status, signedIn.body.user.phoneNumber], [200, '+910000000001']);
  assert.equal((await api('POST', '/incidents', { token: signedIn.body.jwt, body: { threatType: 'x' } })).status, 201);
  assert.equal(await verify('48151623'), 400, 'each request for a code signs in once');

  await send(her);
  for (let i = 0; i < 5; i++) await verify('11111111');
  assert.equal(await verify('48151623'), 429, 'no endless guessing');
});

test('tester codes must be long and well formed, or the server does not start', () => {
  const start = (codes: string) =>
    execFileSync('node', ['--import', 'tsx', '-e', "import('./src/config/env.ts').then((m) => console.log(JSON.stringify([...m.env.TESTER_CODES])))"], {
      env: { ...process.env, NODE_ENV: 'production', ALLOW_TEST_SIGN_IN_CODE: '', TESTER_CODES: codes },
      stdio: 'pipe',
    }).toString().trim();
  assert.equal(start(''), '[]');
  assert.equal(start('+910000000001:48151623, +910000000002:27182818'), '[["+910000000001","48151623"],["+910000000002","27182818"]]');
  for (const bad of ['+910000000001:000000', '0000000001:48151623', '+910000000001', '+910000000001:abcdefgh']) {
    assert.throws(() => start(bad), /TESTER_CODES/, bad);
  }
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
