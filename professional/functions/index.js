const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { deviceDigest, eligibility } = require('./policy');

initializeApp();
const db = getFirestore();
const accounts = db.collection('professionalAccounts');

function identity(request) {
  if (!request.auth || request.auth.token.email_verified !== true) {
    throw new HttpsError('unauthenticated', 'Sign in with a verified email address');
  }
  return request.auth.uid;
}

function admin(request) {
  const uid = identity(request);
  if (request.auth.token.mydeskAdmin !== true) {
    throw new HttpsError('permission-denied', 'Administrator access required');
  }
  return uid;
}

function publicAccount(id, account) {
  return {
    uid: id,
    email: account.email,
    status: account.status,
    subscriptionUntil: account.subscriptionUntil,
    deviceRegistered: Boolean(account.deviceHash),
  };
}

exports.registerAccount = onCall(async (request) => {
  const uid = identity(request);
  const ref = accounts.doc(uid);
  return db.runTransaction(async (tx) => {
    const current = await tx.get(ref);
    if (current.exists) return publicAccount(uid, current.data());
    const account = { email: request.auth.token.email, status: 'pending', subscriptionUntil: 0 };
    tx.create(ref, { ...account, createdAt: FieldValue.serverTimestamp() });
    return publicAccount(uid, account);
  });
});

exports.checkDevice = onCall(async (request) => {
  const uid = identity(request);
  const digest = deviceDigest(request.data?.deviceToken);
  const claim = request.data?.claim === true;
  if (!digest) throw new HttpsError('invalid-argument', 'Invalid device token');
  const ref = accounts.doc(uid);
  return db.runTransaction(async (tx) => {
    const account = (await tx.get(ref)).data();
    const denial = eligibility(account, Date.now());
    if (denial) throw new HttpsError('permission-denied', denial);
    if (account.deviceHash && account.deviceHash !== digest) {
      throw new HttpsError('permission-denied', 'This license is registered to another device');
    }
    if (!account.deviceHash) {
      if (!claim) throw new HttpsError('permission-denied', 'Register this device again');
      tx.update(ref, { deviceHash: digest, deviceRegisteredAt: FieldValue.serverTimestamp() });
    }
    return { ...publicAccount(uid, account), deviceRegistered: true };
  });
});

exports.listAccounts = onCall(async (request) => {
  admin(request);
  const cursor = request.data?.after;
  if (cursor !== undefined && !validUid(cursor)) {
    throw new HttpsError('invalid-argument', 'Invalid cursor');
  }
  let query = accounts.orderBy('__name__').limit(51);
  if (cursor) query = query.startAfter(cursor);
  const { docs } = await query.get();
  const page = docs.slice(0, 50);
  return {
    accounts: page.map((doc) => publicAccount(doc.id, doc.data())),
    next: docs.length > 50 ? page[49].id : null,
  };
});

function validUid(value) {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value);
}

exports.manageAccount = onCall(async (request) => {
  const actor = admin(request);
  const { uid, action, subscriptionUntil } = request.data ?? {};
  if (!validUid(uid)) throw new HttpsError('invalid-argument', 'Invalid account ID');
  let update;
  switch (action) {
    case 'approve':
      update = { status: 'approved' };
      break;
    case 'suspend':
      update = { status: 'suspended' };
      break;
    case 'revoke':
      update = { status: 'revoked', subscriptionUntil: 0, deviceHash: FieldValue.delete(),
        deviceRegisteredAt: FieldValue.delete() };
      break;
    case 'resetDevice':
      update = { deviceHash: FieldValue.delete(), deviceRegisteredAt: FieldValue.delete() };
      break;
    case 'setSubscription':
      if (!Number.isSafeInteger(subscriptionUntil) || subscriptionUntil < 0 ||
          subscriptionUntil > 8640000000000000) {
        throw new HttpsError('invalid-argument', 'Invalid subscription expiry');
      }
      update = { subscriptionUntil };
      break;
    default:
      throw new HttpsError('invalid-argument', 'Invalid account action');
  }
  const ref = accounts.doc(uid);
  const audit = db.collection('professionalAudit').doc();
  await db.runTransaction(async (tx) => {
    const account = await tx.get(ref);
    if (!account.exists) throw new HttpsError('not-found', 'Account does not exist');
    tx.update(ref, update);
    tx.create(audit, { actor, uid, action, at: FieldValue.serverTimestamp() });
  });
  return { ok: true };
});
