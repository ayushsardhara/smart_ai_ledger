# Smart Ledger Remediation Checkpoint 01

## Snapshot
- Source: user-uploaded `smart_ai_ledger-main.zip`
- Repository metadata: the ZIP does not contain `.git`, so branch/commit identity and working-tree history cannot be verified from this snapshot.
- Original uploaded ZIP was not modified.

## Implemented in this checkpoint

### 1. Backend Firebase authentication
- Added `backend/auth.py` with a `require_firebase_auth` decorator.
- All seven `/api/*` routes are protected: chat, ledger summary, yearly report, repayment, loan, audio transcription, and OCR import.
- The decorator verifies Firebase ID tokens using Firebase Admin SDK, checks revocation, and binds route identity to the verified token UID.
- Legacy `user_id` values supplied in query/body/form are accepted only if they match the verified UID; mismatches return 403. Missing/invalid tokens return 401.
- Protected route handlers use the verified UID rather than trusting the caller-supplied identity.
- Flutter API client and OCR upload now send Firebase Bearer ID tokens.
- Authentication failures are not converted into fabricated offline chat/transcription/OCR successes or empty ledger summaries.

### 2. AI transaction confirmation safety
- Removed the backend `add_transaction()` write from `/api/chat`.
- Complete AI-parsed transactions are returned as `pending` drafts. The user must accept the draft before the existing Flutter confirmation path writes it.
- Rejection no longer needs to delete an already-created backend transaction for online AI chat drafts.

## Validation performed
- `python3 -m py_compile backend/auth.py backend/app.py backend/routes/*.py`: passed.
- Route inventory check: all seven registered API routes have the authentication decorator.
- Backend unit test discovery was attempted and failed before test execution because this environment does not have the `openai` package installed (`ModuleNotFoundError: No module named 'openai'`).
- Flask and Firebase Admin SDK are also not installed in this environment, so runtime auth tests could not be executed.
- Flutter/Dart SDK is not available in this environment; Flutter tests and analyzer were not run.

## Important remaining work
- Implement and test atomic/idempotent financial writes for loan and repayment flows. This checkpoint does not change the direct Firestore mutation methods.
- Add durable transaction draft/acceptance state and ensure repayment intents use the correct repayment workflow rather than being treated as new loans.
- Replace destructive physical deletion/reversal with auditable reversal entries after defining product policy.
- Define and validate overpayment behavior.
- Add auth decorator tests, integration tests, and Flutter tests in an environment with project dependencies installed.
- Review CORS, upload limits, temporary-file cleanup, OCR mock behavior, and ledger-context query costs.

## Deployment note
The backend and Flutter client must be deployed together. Once this backend is deployed, old clients that do not send Firebase Bearer tokens will receive HTTP 401. Configure Firebase Admin credentials in the backend environment before deployment. Do not deploy this checkpoint to production until runtime auth integration tests pass.
