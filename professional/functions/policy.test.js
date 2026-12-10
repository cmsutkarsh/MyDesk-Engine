const { test } = require('node:test');
const assert = require('node:assert/strict');
const { deviceDigest, eligibility } = require('./policy');

test('only approved accounts with unexpired subscriptions qualify', () => {
  const now = 100;
  for (const status of ['pending', 'suspended', 'revoked']) {
    assert.ok(eligibility({ status, subscriptionUntil: 101 }, now));
  }
  assert.ok(eligibility(undefined, now));
  assert.ok(eligibility({ status: 'approved', subscriptionUntil: now }, now));
  assert.equal(eligibility({ status: 'approved', subscriptionUntil: 101 }, now), null);
});

test('device token validation rejects malformed input and stores only its digest', () => {
  const token = 'a'.repeat(64);
  assert.equal(deviceDigest('a'.repeat(63)), null);
  assert.equal(deviceDigest({}), null);
  assert.match(deviceDigest(token), /^[a-f0-9]{64}$/);
  assert.notEqual(deviceDigest(token), token);
  assert.notEqual(deviceDigest(token), deviceDigest('b'.repeat(64)));
});
