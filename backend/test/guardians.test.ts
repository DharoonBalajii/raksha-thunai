import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { after, beforeEach, test } from 'node:test';
import { api, prisma, resetPeople, shutDown } from './setup.js';

beforeEach(resetPeople);
after(shutDown);

const minutesAgo = (minutes: number) => new Date(Date.now() - minutes * 60_000);
const seenBy = async (who: string) => (await api('GET', '/incidents/alerts', { as: who })).body;
const respond = (who: string, id: string, response: string) =>
  api('PATCH', `/incidents/${id}/response`, { as: who, body: { response } });

async function startSos(body: object = {}) {
  const id = randomUUID();
  await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'threatened', ...body } });
  return id;
}
/** What her phone gets back each time it reports in. */
const herPhone = async (id: string, body: object = {}) => (await api('PATCH', `/incidents/${id}`, { as: 'her', body })).body;

test('one guardian saying "they are safe" does not close the SOS for the others', async () => {
  const id = await startSos();
  assert.equal((await respond('guardian', id, 'SAFE')).status, 200);

  const [brothers] = (await seenBy('brother')).alerts;
  assert.equal(brothers.incidentId, id);
  assert.equal(brothers.myResponse, null);
  assert.deepEqual(brothers.otherResponses.map((r: any) => [r.name, r.response]), [['Amma', 'SAFE']]);
  assert.equal((await seenBy('guardian')).alerts[0].myResponse, 'SAFE');
});

test('new words from her bring the alert back for a guardian who had marked her safe', async () => {
  const id = await startSos({ aiSummary: 'followed' });
  await respond('guardian', id, 'SAFE');
  await herPhone(id, { latitude: 12.9, longitude: 80.2, aiSummary: 'followed' });
  assert.equal((await seenBy('guardian')).alerts[0].myResponse, 'SAFE', 'moving about is not news');
  await herPhone(id, { aiSummary: 'he has a knife' });
  assert.equal((await seenBy('guardian')).alerts[0].myResponse, 'SEEN');
});

test("each guardian's response is kept, and her phone is told about all of them", async () => {
  const id = await startSos();
  await respond('guardian', id, 'ON_THE_WAY');
  await respond('brother', id, 'SEEN');

  const { guardians } = await herPhone(id);
  assert.deepEqual(
    guardians.map((g: any) => [g.name, g.phoneNumber, g.response]),
    [['Amma', '+910000000002', 'ON_THE_WAY'], [null, '+910000000004', 'SEEN']],
  );
  assert.ok(guardians.every((g: any) => Date.now() - Date.parse(g.respondedAt) < 5000));
});

test('guardians do not get to see each other’s phone numbers', async () => {
  const id = await startSos();
  await respond('brother', id, 'ON_THE_WAY');
  const alert = (await seenBy('guardian')).alerts[0];
  assert.deepEqual(alert.otherResponses.map((r: any) => r.name), [null]);
  assert.ok(!JSON.stringify(alert).includes('+910000000004'));
});

test('a guardian who can no longer come can take it back', async () => {
  const id = await startSos();
  await respond('guardian', id, 'ON_THE_WAY');
  await respond('guardian', id, 'SEEN');
  const { guardians } = await herPhone(id);
  assert.equal(guardians.find((g: any) => g.name === 'Amma').response, 'SEEN');
});

test('her phone is told when nobody is linked, or nobody has answered', async () => {
  const id = await startSos();
  assert.deepEqual((await herPhone(id)).guardians.map((g: any) => g.response), [null, null]);
  await prisma.guardianRelationship.updateMany({ data: { status: 'PENDING' } });
  assert.deepEqual((await herPhone(id)).guardians, []);
  const report = await api('POST', '/incidents', { as: 'stranger', body: { threatType: 'accident' } });
  assert.deepEqual(report.body.guardians, []);
});

test('only her own guardians can answer', async () => {
  const id = await startSos();
  assert.equal((await respond('outsider', id, 'SAFE')).status, 403);
  assert.equal((await respond('stranger', id, 'SAFE')).status, 403);
  assert.deepEqual((await herPhone(id)).guardians.map((g: any) => g.response), [null, null]);
});

test('answering an SOS that has just ended says so', async () => {
  const id = await startSos();
  await api('PATCH', `/incidents/${id}/status`, { as: 'her', body: { status: 'RESOLVED' } });
  const late = await respond('guardian', id, 'ON_THE_WAY');
  assert.equal(late.status, 409);
  assert.match(late.body.error, /ended/);
});

test('guardians are told how it ended and when, without where', async () => {
  const id = await startSos({ latitude: 12.9, longitude: 80.2 });
  const endedAt = minutesAgo(20).toISOString();
  await api('PATCH', `/incidents/${id}/status`, { as: 'her', body: { status: 'CANCELLED', endedAt } });
  const { alerts, ended } = await seenBy('guardian');
  assert.deepEqual(alerts, []);
  assert.equal(ended.length, 1);
  assert.deepEqual([ended[0].incidentId, ended[0].status, ended[0].endedAt], [id, 'CANCELLED', endedAt]);
  assert.equal(ended[0].latitude, undefined);
  assert.deepEqual((await seenBy('outsider')).ended, []);

  await prisma.incident.update({ where: { id }, data: { resolvedAt: minutesAgo(13 * 60) } });
  assert.deepEqual((await seenBy('guardian')).ended, []);
});

test('guardians can tell when her phone was last in contact, even if nothing changed', async () => {
  const id = await startSos();
  await prisma.incident.update({ where: { id }, data: { lastContactAt: minutesAgo(10) } });
  const quiet = await seenBy('guardian');
  assert.equal(Date.parse(quiet.now) - Date.parse(quiet.alerts[0].lastContactAt) > 9 * 60_000, true);

  await respond('guardian', id, 'SEEN');
  assert.equal((await seenBy('guardian')).alerts[0].lastContactAt, quiet.alerts[0].lastContactAt, 'a guardian is not her phone');

  await herPhone(id);
  const back = await seenBy('guardian');
  assert.ok(Date.parse(back.now) - Date.parse(back.alerts[0].lastContactAt) < 5000);
});

test('an SOS left open by a lost phone gives way to a newer one, but only while that phone is silent', async () => {
  const lost = await startSos({ startedAt: minutesAgo(60).toISOString() });
  await prisma.incident.update({ where: { id: lost }, data: { lastContactAt: minutesAgo(30) } });
  const newer = await startSos();
  assert.deepEqual((await seenBy('guardian')).alerts.map((a: any) => a.incidentId), [newer]);

  await new Promise((resolve) => setTimeout(resolve, 10));
  await herPhone(lost);
  assert.equal((await seenBy('guardian')).alerts.length, 2);
});

test('an SOS cancelled before its report arrives stays cancelled', async () => {
  const id = randomUUID();
  const cancel = await api('PATCH', `/incidents/${id}/status`, { as: 'her', body: { status: 'CANCELLED' } });
  assert.equal(cancel.status, 200);
  await api('POST', '/incidents', { as: 'her', body: { id, threatType: 'threatened' } });
  assert.deepEqual((await seenBy('guardian')).alerts, []);

  const theirs = await startSos();
  assert.equal((await api('PATCH', `/incidents/${theirs}/status`, { as: 'stranger', body: { status: 'CANCELLED' } })).status, 404);
  assert.equal((await seenBy('guardian')).alerts.length, 1);
  assert.equal((await api('PATCH', '/incidents/nonsense/status', { as: 'her', body: { status: 'CANCELLED' } })).status, 404);
});

test('inviting a guardian who is already connected keeps them connected', async () => {
  const invite = (body: object) => api('POST', '/guardian/invite', { as: 'her', body: { guardianPhoneNumber: '+910000000002', ...body } });
  assert.equal((await invite({})).body.status, 'ACTIVE');
  await startSos();
  assert.equal((await seenBy('guardian')).alerts.length, 1);

  const label = async () => (await prisma.guardianRelationship.findFirst({ where: { guardian: { user: { clerkUserId: 'guardian' } } } }))!.label;
  assert.equal(await label(), 'Amma', 'leaving the name empty does not erase it');
  await invite({ label: 'Mother' });
  assert.equal(await label(), 'Mother');
});

test('a guardian who declined can be asked again, and must accept again', async () => {
  await prisma.guardianRelationship.updateMany({ data: { status: 'REVOKED' } });
  const again = await api('POST', '/guardian/invite', { as: 'her', body: { guardianPhoneNumber: '+910000000002' } });
  assert.equal(again.body.status, 'PENDING');
  await startSos();
  assert.deepEqual((await seenBy('guardian')).alerts, []);
});
