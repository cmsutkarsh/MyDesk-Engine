const { createHash } = require('node:crypto');

function deviceDigest(token) {
  if (typeof token !== 'string' || !/^[a-f0-9]{64}$/.test(token)) return null;
  return createHash('sha256').update(token).digest('hex');
}

function eligibility(account, now) {
  if (!account || account.status !== 'approved') return 'Account approval required';
  if (!Number.isSafeInteger(account.subscriptionUntil) || account.subscriptionUntil <= now) {
    return 'Active subscription required';
  }
  return null;
}

module.exports = { deviceDigest, eligibility };
