import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { after, beforeEach, test } from 'node:test';
import { api, clerk, prisma, resetPeople, shutDown, tokenFor } from './setup.js';

beforeEach(resetPeople);
after(shutDown);

const alertsSeenBy = async (who: string) => (await api('GET', '/incidents/alerts', { as: who })).body.alerts;

test('a signed-in person can report an SOS and their guardian sees it', async () => {
  const report = await api('POST', '/incidents', { as: 'her', body: { threatType: 'threatened' } });
  assert.equal(report.status, 201);
  assert.equal((await alertsSeenBy('guardian'))[0].incidentId, report.body.incidentId);
});

test('missing, expired and forged tokens are refused', async () => {
  const body = { threatType: 'threatened' };
  const [head, payload] = tokenFor('her').split('.');
  assert.equal((await api('POST', '/incidents', { body })).status, 401);
  assert.equal((await api('POST', '/incidents', { token: tokenFor('her', -60), body })).status, 401);
  assert.equal((await api('POST', '/incidents', { token: `${head}.${payload}.AAAA`, body })).status, 401);
  assert.equal(await prisma.incident.count(), 0);
});

test('sending the same report again updates it instead of raising a second SOS', async () => {
  const id = randomUUID();
  const first = await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'unknown' } });
  const again = await api('POST', '/incidents', {
    as: 'her',
    body: { id, threatType: 'threatened', latitude: 12.84, longitude: 80.15 },
  });
  assert.equal(first.body.incidentId, id);
  assert.equal(again.status, 200);
  const alerts = await alertsSeenBy('guardian');
  assert.equal(alerts.length, 1);
  assert.equal(alerts[0].threatType, 'threatened');
  assert.equal(alerts[0].latitude, 12.84);
});

test("nobody can write to another person's SOS by reusing its id", async () => {
  const id = randomUUID();
  await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'threatened' } });
  const hijack = await api('POST', '/incidents', { as: 'stranger', body: { id, threatType: 'accident' } });
  assert.equal(hijack.status, 409);
  assert.equal((await alertsSeenBy('guardian'))[0].threatType, 'threatened');
});

test('a report that was stuck on the phone keeps its real times', async () => {
  const startedAt = new Date(Date.now() - 20 * 60_000).toISOString();
  const locationAt = new Date(Date.now() - 15 * 60_000).toISOString();
  await api('POST', '/incidents', {
    as: 'her',
    body: { threatType: 'threatened', startedAt, latitude: 12.84, longitude: 80.15, locationAt },
  });
  const [alert] = await alertsSeenBy('guardian');
  assert.equal(alert.createdAt, startedAt);
  assert.equal(alert.locationAt, locationAt);
});

test('a phone with a fast clock cannot put an SOS in the future', async () => {
  const tomorrow = new Date(Date.now() + 86_400_000).toISOString();
  const id = randomUUID();
  await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'threatened', startedAt: tomorrow } });
  await api('PATCH', `/incidents/${id}`, { as: 'her', body: { latitude: 1, longitude: 1, locationAt: tomorrow } });
  const [alert] = await alertsSeenBy('guardian');
  assert.ok(new Date(alert.createdAt) <= new Date());
  assert.ok(new Date(alert.locationAt) <= new Date());
});

test('guardians are told how exact a position is, and never from an older one', async () => {
  const id = randomUUID();
  const seen = async () => (await api('GET', '/incidents/alerts', { as: 'guardian' })).body.alerts[0].locationAccuracy;
  await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'x', latitude: 1, longitude: 1, locationAccuracy: 1480.5 } });
  assert.equal(await seen(), 1480.5);
  await api('PATCH', `/incidents/${id}`, { as: 'her', body: { batteryPercent: 50 } });
  assert.equal(await seen(), 1480.5);
  await api('PATCH', `/incidents/${id}`, { as: 'her', body: { latitude: 2, longitude: 2, locationAccuracy: 6 } });
  assert.equal(await seen(), 6);
  await api('PATCH', `/incidents/${id}`, { as: 'her', body: { latitude: 3, longitude: 3 } });
  assert.equal(await seen(), null);
});

test('a busy guardian on the same network cannot block an SOS', async () => {
  const polls = await Promise.all(Array.from({ length: 70 }, () => api('GET', '/incidents/alerts', { as: 'guardian' })));
  assert.ok(polls.some((poll) => poll.status === 429), 'the guardian has used up their own limit');
  assert.equal((await api('POST', '/incidents', { as: 'her', body: { threatType: 'threatened' } })).status, 201);
});

test('people behind the same proxy each get their own limit', async () => {
  const left = async (from: string) => Number((await api('POST', '/auth/send-otp', { from })).headers.get('ratelimit-remaining'));
  const first = await left('10.0.0.1');
  assert.equal(await left('10.0.0.1'), first - 1);
  assert.equal(await left('10.0.0.2'), first);
});

test('refresh says "try again" when Clerk is down, and "sign in again" only when the session has ended', async () => {
  const refresh = () => api('POST', '/auth/refresh', { body: { sessionId: 'sess_her' } });
  clerk.refresh = () => Promise.reject(new TypeError('fetch failed'));
  assert.equal((await refresh()).status, 503);
  for (const status of [500, 429]) {
    clerk.refresh = () => new Response('{}', { status });
    assert.equal((await refresh()).status, 503);
  }
  // Clerk's gate on development keys, not a statement about the session.
  clerk.refresh = () => Response.json({ errors: [{ code: 'dev_browser_unauthenticated' }] }, { status: 401 });
  assert.equal((await refresh()).status, 503);
  clerk.refresh = () => Response.json({ errors: [{ code: 'resource_not_found' }] }, { status: 404 });
  assert.equal((await refresh()).status, 401);
});
