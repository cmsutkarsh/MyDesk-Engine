# MyDesk Professional 1.0 development build

MyDesk Professional modifies the RustDesk client. The original copyright notices and GNU Affero General Public License v3 are in the repository. Keep them with distributions. The Windows workflow packages the installer alongside checksums and source archives for the exact client and its pinned hbb_common submodule.

## Firebase

The control plane targets the `mydesk-remote` project and deploys callable functions in `us-central1`. Enable Firebase email/password authentication and verified-email delivery, configure Firestore, and deploy the functions and rules with an authorized project identity. Review the project's current Firestore rules before deployment. The supplied rules close all direct client access, so merge them with existing rules if the project also supports other applications. Assign the `mydeskAdmin: true` custom claim through an authorized Firebase Admin SDK operation, then sign in again. The Firebase browser API key goes in the GitHub repository variable `MYDESK_FIREBASE_API_KEY`. Admin keys and service account credentials belong in the deployment environment.

Subscriptions are administrator-managed expiration dates. The first eligible desktop installation registers a token transactionally. The local token is a bearer credential which can be copied by an operator with access to local app configuration. Device reset clears the binding and allows the next eligible installation to claim the license.

## Current verification scope

The desktop workspace and its session windows require account eligibility. The client rechecks the license every minute and closes outgoing session windows when eligibility is lost. Native entry points outside the Flutter session manager and server-side licensing enforcement for remote peers are outstanding. The Windows engineering build requires host-side approval for new inbound authorizations. Local connection history records approved incoming events and outgoing sessions that reach the peer handshake. Live Firebase and multi-host Windows verification are required before production distribution.


For backend tests, run `npm ci` and `npm test` in `professional/functions`. To include the Firestore tests, point `FIRESTORE_EMULATOR_HOST` at a local emulator running `professional/firestore.rules` and set `GCLOUD_PROJECT` to its demo project.
