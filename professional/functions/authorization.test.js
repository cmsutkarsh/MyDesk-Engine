const { test } = require('node:test');
const assert = require('node:assert/strict');
const functions = require('./index');

const unverified = { uid: 'user1', token: { email_verified: false } };
const member = { uid: 'user1', token: { email_verified: true } };
const administrator = {
  uid: 'admin1', token: { email_verified: true, mydeskAdmin: true },
};

test('every callable rejects unauthenticated and unverified identities', async () => {
  for (const callable of Object.values(functions)) {
    await assert.rejects(callable.run({}), { code: 'unauthenticated' });
    await assert.rejects(callable.run({ auth: unverified }), { code: 'unauthenticated' });
  }
});

test('ordinary accounts cannot enumerate or change accounts', async () => {
  await assert.rejects(functions.listAccounts.run({ auth: member }), {
    code: 'permission-denied',
  });
  await assert.rejects(functions.manageAccount.run({
    auth: member, data: { uid: member.uid, action: 'approve' },
  }), { code: 'permission-denied' });
});

test('callables reject malformed identifiers and credentials before touching Firestore', async () => {
  await assert.rejects(functions.checkDevice.run({
    auth: member, data: { deviceToken: 'guess' },
  }), { code: 'invalid-argument' });
  await assert.rejects(functions.manageAccount.run({
    auth: administrator, data: { uid: 'nested/path', action: 'resetDevice' },
  }), { code: 'invalid-argument' });
  await assert.rejects(functions.manageAccount.run({
    auth: administrator,
    data: { uid: member.uid, action: 'setSubscription', subscriptionUntil: -1 },
  }), { code: 'invalid-argument' });
});
