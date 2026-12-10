const { randomUUID } = require('node:crypto');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const functions = require('./index');

const emulator = process.env.FIRESTORE_EMULATOR_HOST;

test('approval, concurrent claim, reset, suspension and revocation',
  { skip: !emulator }, async () => {
    const uid = randomUUID();
    const user = { uid, token: { email: 'test@example.test', email_verified: true } };
    const admin = { uid: 'admin1', token: { email_verified: true, mydeskAdmin: true } };
    const manage = (action, fields) =>
      functions.manageAccount.run({ auth: admin, data: { uid, action, ...fields } });
    const check = (deviceToken, claim) =>
      functions.checkDevice.run({ auth: user, data: { deviceToken, claim } });
    const first = 'a'.repeat(64);
    const second = 'b'.repeat(64);
    const denied = { code: 'permission-denied' };

    const created = await functions.registerAccount.run({ auth: user });
    assert.equal(created.status, 'pending');
    await assert.rejects(check(first, true), denied);
    await manage('approve');
    await assert.rejects(check(first, true), denied);
    await manage('setSubscription', { subscriptionUntil: Date.now() + 60_000 });

    const results = await Promise.allSettled([check(first, true), check(second, true)]);
    assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1);
    const winner = results[0].status === 'fulfilled' ? first : second;
    const other = winner === first ? second : first;
    await check(winner, false);
    await assert.rejects(check(other, true), denied);

    await manage('resetDevice');
    await assert.rejects(check(winner, false), denied);
    await check(other, true);
    await assert.rejects(check(winner, false), denied);
    await manage('suspend');
    await assert.rejects(check(other, false), denied);
    await manage('revoke');
    const revoked = await functions.registerAccount.run({ auth: user });
    assert.equal(revoked.status, 'revoked');
    assert.equal(revoked.subscriptionUntil, 0);
    assert.equal(revoked.deviceRegistered, false);
  });

test('Firestore denies unauthorized direct writes',
  { skip: !emulator }, async () => {
    const project = process.env.GCLOUD_PROJECT;
    assert.ok(project?.startsWith('demo-'), 'Use a demo project for emulator tests');
    const root = `http://${emulator}/v1/projects/${project}/databases/(default)/documents`;
    const response = await fetch(`${root}/professionalAccounts/${randomUUID()}`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ fields: { status: { stringValue: 'approved' } } }),
    });
    assert.equal(response.status, 403);
  });
