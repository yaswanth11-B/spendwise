# SpendWise

SpendWise is a personal finance dashboard for recording transactions, reviewing spending and income, tracking monthly category budgets, importing CSV history, and tracking recurring-expense due dates.

## Features and architecture

- Responsive Next.js App Router dashboard built with React, TypeScript, Tailwind CSS, and Recharts.
- Auth.js Credentials authentication with Argon2id password hashes.
- PostgreSQL persistence through Prisma 7 and its `pg` driver adapter for users, categories, transactions, budgets, imports, and recurring-expense rules.
- Authenticated, user-scoped APIs and server-rendered financial analytics; Zod validates request data.
- Rupee-valued PostgreSQL `DECIMAL(12,2)` amounts and UTC month boundaries.
- An Android-first Flutter companion with mobile bearer authentication, real
  account views, SmartConfirm actions, and encrypted local capture for
  supported payment-app and bank-message notifications. Eligible candidates
  sync through the authenticated API; see [`mobile/README.md`](mobile/README.md)
  for confidence rules and platform limits.
- CSV preview/commit and recurring due-date tracking. Recurring rules do not generate transactions automatically.
- The AI Analyst UI is present, but Gemma is **not connected**. Questions are not sent to a model and no AI answers are generated.

## Local development

Requirements: Node.js 24 or newer, npm, and PostgreSQL. Copy `.env.example` to `.env.local` and fill in the required values locally. Install dependencies, generate Prisma Client, and start:

```bash
npm ci
npm run db:generate
npm run dev
```

The dashboard is available at `http://localhost:3000`.

## Flutter Android companion

The Android-first app lives in [`mobile/`](mobile/). Its setup instructions
cover Flutter/Android SDK requirements, emulator and physical-device API URLs,
the secure offline queue, test/build commands, notification access, and current
platform limitations. An Android runner is present for application ID
`com.spendwise.spendwise_mobile`. The app does not request SMS-reading or
location permissions; notification-listener access requires explicit user
approval in Android Settings. Do not treat the dashboard as Play Store-ready.

## Authentication and database setup

The dashboard is protected by Auth.js credentials authentication. Registration is available at `/register`, sign-in at `/login`, and protected finance APIs are under `/api`. Passwords are Argon2id-hashed; user-owned records are stored in PostgreSQL through Prisma.

Dashboard analytics include income, expenses, recorded net balance, cash-flow trends, category totals, recent transactions, and monthly budget usage from the signed-in user's database records. The existing insight cards now use confirmed data for the leading spend category, budget status, next 30-day recurring due totals, and a cautious "potentially unusual" expense signal. That signal requires at least three confirmed expenses in the previous 90 days and flags a current-month expense only when it is at least ₹1,000 and at least three times that baseline median; it is an explainable heuristic, not AI or fraud detection. Pending transactions are excluded. Amounts are stored as PostgreSQL `DECIMAL(12,2)` in rupees. Report periods and budget month boundaries use UTC, with the ending boundary exclusive.

Copy `.env.example` to `.env.local` and set:

- `DATABASE_URL` — PostgreSQL connection string.
- `AUTH_SECRET` — strong random Auth.js signing secret.
- `AUTH_TRUST_HOST` — only when required by the trusted deployment proxy.

Do not commit `.env.local` or expose private values through `NEXT_PUBLIC_*` variables.

Before connecting to a database with existing data, inspect its schema and Prisma migration history. On a new, empty database, generate Prisma Client and apply the checked-in migrations:

```bash
npm run db:generate
npx prisma migrate deploy
```

The checked-in migrations create the core finance tables, CSV imports and recurring expenses, add transaction review/source/time/location fields, add mobile-session/refresh-credential/rate-limit tables, and add audited, idempotent SmartConfirm rejection. A new, additive transaction-classification migration adds PAYMENT/REFUND/REVERSAL/TRANSFER metadata, hashed source references, transfer grouping, and same-user reversal links. That migration has only been schema-validated; it has **not** been applied to any database. Per the current deployment status, none of this repository's PostgreSQL migrations have been applied to Neon staging. Prisma 7 reads the database URL from `prisma.config.ts`; `.env.local` is loaded for Prisma CLI commands through `dotenv`. The historical transaction-type migration defaults existing rows to `EXPENSE`; review and correct historical income classifications if needed. Never apply the initial migration as-is to a database that already contains these tables. The application does not run migrations automatically. Do not use `prisma migrate reset` on a database with data.

### CSV transaction imports

Upload a UTF-8 `.csv` file of at most 2 MB (5,000 data rows). Required headers are `date,description,amount,type,category`; `external_id` is optional. Dates must be real `YYYY-MM-DD` calendar dates, amounts must be positive rupee values with at most two decimal places, types must be `INCOME` or `EXPENSE`, and category values must match a uniquely named category owned by the signed-in user (case-insensitive). For example:

```csv
date,description,amount,type,category,external_id
2026-10-04,"Cafe, corner",125.50,EXPENSE,Food & dining,bank-transaction-184
```

The preview identifies malformed rows before commit; users can import only the valid rows. Exact-file retries are idempotent per user using a SHA-256 file fingerprint. Across different files, duplicate detection uses the optional source `external_id`, unique per user; rows without that identifier are not heuristically deduplicated based on descriptions or amounts. After commit, raw preview row data is cleared while the import status and counts remain.

### Recurring expenses

Recurring rules support weekly, monthly, and yearly frequencies, owned categories, start/next due dates, optional end dates, and pause/resume. Month-end dates stay anchored to the original start day (for example, a schedule starting on the 31st goes to the last day of February, then returns to the 31st where available). Advancing the due date is an explicit, guarded action and does not create a transaction. No scheduler or automatic transaction generation is configured. Missed occurrences are not backfilled; advance a rule one scheduled occurrence at a time after review.

### Mobile finance API

All mobile finance endpoints require `Authorization: Bearer <accessToken>`. Requests and responses use JSON; dates/times in responses are ISO-8601 strings and monetary `amount`/`limit` values are JSON numbers. Resource IDs are CUIDs. The server derives ownership from the bearer token; clients must not send `userId`. A malformed request returns `400` (`{ "error": "...", "issues"?: { ... } }`), a missing or other-user-owned resource returns `404`, and a missing/expired bearer token returns `401`.

#### Transactions

- `GET /api/mobile/transactions` accepts optional query parameters: `limit` (integer 1–100, default 50), `cursor` (CUID), `categoryId` (CUID), `type` (`INCOME` or `EXPENSE`), `reviewStatus` (`CONFIRMED`, `NEEDS_REVIEW`, or `REJECTED`), `search` (merchant substring), `from` and `to` (real `YYYY-MM-DD` dates). Date bounds are inclusive calendar days in UTC (`date >= from 00:00Z`, `date < day after to 00:00Z`); either bound may be omitted, and `from` cannot be after `to`. Results are sorted by date then ID descending. Response: `{ "transactions": [{ "id", "merchant", "amount", "type", "date", "reviewStatus", "sourceKind", "category": { "id", "name", "color" } | null }], "nextCursor": "CUID" | null }`. An unknown or other-user cursor returns `404`.
- `POST /api/mobile/transactions` accepts `{ "merchant": string, "amount": number, "description"?: string, "type"?: "INCOME" | "EXPENSE", "date"?: ISO-8601 datetime, "categoryId"?: CUID }`. `type` defaults to `EXPENSE`; the amount must be positive with at most two decimal places. Response is `201 { "transaction": Transaction }`.
- `GET /api/mobile/transactions/{id}` returns `{ "transaction": Transaction }`.
- `PATCH /api/mobile/transactions/{id}` accepts any non-empty subset of the create fields; `categoryId` can additionally be `null` to clear it. Response: `{ "transaction": Transaction }`.
- `DELETE /api/mobile/transactions/{id}` returns `{ "success": true }`.

The detail/create/update `Transaction` object has these keys: `id`, `userId`, `categoryId`, `type`, `reviewStatus`, `sourceKind`, `merchant`, `description`, `externalId`, `importBatchId`, `importRow`, `amount`, `date`, `sourceTransactionAt`, `sourceTransactionAtOriginal`, `detectedAt`, `locationLatitude`, `locationLongitude`, `locationCapturedAt`, `createdAt`, `updatedAt`, and `category`. Nullable database fields remain `null`; `amount` is a number, date/time fields are ISO strings, and `category` is the complete related `Category` object or `null`. Fields with database defaults are populated by the server.

#### Budgets

- `GET /api/mobile/budgets?month=YYYY-MM` returns `{ "budgets": [{ "id", "categoryId", "category", "color", "limit", "spent", "remaining", "percentage" }] }`. `month` is optional and defaults to the current UTC month; invalid months return `400`.
- `POST /api/mobile/budgets` accepts `{ "categoryId": CUID, "month": "YYYY-MM", "limit": number }` and creates or updates the authenticated user's budget for that category/month. Response: `{ "budget": Budget }`.
- `PATCH /api/mobile/budgets/{id}` accepts the same complete object and updates that budget; response is `{ "budget": Budget }`. A duplicate category/month returns `409`.
- `DELETE /api/mobile/budgets/{id}` returns `{ "success": true }`.

`Budget` responses contain exactly the database budget fields: `id`, `userId`, `categoryId`, `monthStart`, `limit`, `createdAt`, and `updatedAt`; `limit` is a number and date fields are ISO strings.

#### Categories

- `GET /api/mobile/categories` returns `{ "categories": [Category] }`.
- `POST /api/mobile/categories` accepts `{ "name": string, "color"?: "#RRGGBB" }` and returns `201 { "category": Category }`. A duplicate name for the user returns `409`.
- `PATCH /api/mobile/categories/{id}` accepts a non-empty subset of `{ "name": string, "color": "#RRGGBB" }`; response: `{ "category": Category }`. A duplicate name returns `409`.
- `DELETE /api/mobile/categories/{id}` returns `{ "success": true }`; deletion is rejected with `409` if a transaction uses the category.

`Category` responses contain exactly the database category fields: `id`, `userId`, `name`, `color`, `createdAt`, and `updatedAt`.

### AI analyst status

The dashboard includes an AI analyst interface, but model requests are disabled. Questions stay in page memory only; no financial context or question is sent to Gemma and no AI-generated reply is shown. A candidate endpoint supplied during development uses public plain HTTP, the authorization format and response schema are unverified, and credential rotation has not been confirmed. Before any future integration, revoke/rotate the exposed credential, verify an HTTPS/private-network endpoint and API contract, and store the replacement key only in the deployment secret manager. This quality review does not configure or call a model.

## Checks and scripts

```bash
npm run lint
npx tsc --noEmit
npm test
npm run build
```

Other scripts: `npm run dev` starts local development, `npm run start` serves a production build, `npm run db:generate` generates Prisma Client, and `npm run db:migrate` runs `prisma migrate dev` (development databases only). Use `npx prisma migrate deploy` to apply reviewed migrations to a deployment database.

## Staging preparation

No hosting provider, edge firewall, distributed rate limiter, or staging environment is configured in this repository. The Vercel links below are framework references only and do not indicate that this project is deployed on Vercel.

Create a staging deployment with a dedicated PostgreSQL database and separate staging-only credentials. Configure these variable names in the staging host's secret/environment settings:

- `DATABASE_URL` — connection string for the dedicated staging PostgreSQL database. Never reuse production database credentials. Restrict the application role to the access it needs; use a staging-only migration role for schema deployment if the host/database separates those permissions.
- `AUTH_SECRET` — a unique, high-entropy Auth.js signing secret for staging; never reuse the production value. Generate it using a trusted local cryptographic random generator (for example, `openssl rand -base64 32`) and enter it directly into the staging secret manager. Do not put the value in source control, `.env.example`, client-side variables, or logs.
- `AUTH_TRUST_HOST` — set only when required by the staging host's trusted proxy setup; configure the host/proxy to validate forwarded host information.

The checked-in `.env.example` contains only these variable names with empty values. `.env*` is ignored by Git except for `.env.example`; do not create or commit a populated environment file for staging. No staging connection string, secret, or deployment is configured by this repository.

### Authentication rate limiting

Mobile login and registration use database-backed per-account attempt limits from the mobile-auth migration and return generic authentication/registration responses. Browser Auth.js login and browser registration do not have application-level throttling here. The mobile attempt limits are not a substitute for a shared IP-based edge control; no edge/WAF or hosting rate-limit configuration is included. Login errors are generic, but response timing can still vary; do not treat generic messages as a replacement for throttling.

Before exposing staging beyond a trusted test group, configure a shared edge/WAF or hosting-platform rate limit for the Auth.js credentials sign-in endpoint and `/api/auth/register`. Use limits keyed by both source IP and a normalized account identifier where supported, return `429` with `Retry-After`, and avoid logging raw credentials or account identifiers. Ensure limits work across all instances and do not lock out all users behind a shared NAT. This repository does not configure a provider-specific mechanism; do not add a process-local in-memory limiter as a production substitute. If application-level enforcement is required, first select an approved shared store/provider and define its outage behavior.

### Migration safety

Existing migration SQL is checked in under `prisma/migrations/`:

- `20261020235200_initial_finance_auth/migration.sql`
- `20261021000000_analytics_and_budgets/migration.sql`
- `20261021220000_csv_imports_recurring_expenses/migration.sql`
- `20261026230000_autopilot_smartconfirm_data_model/migration.sql`
- `20261026235000_mobile_auth/migration.sql`
- `20261105180000_smartconfirm_rejections/migration.sql`
- `migration_lock.toml` records the PostgreSQL provider.

`npm run db:migrate` runs `prisma migrate dev`, intended for development: it can create migration files and is not the deployment migration workflow. For a reviewed deployment target, `npx prisma migrate deploy` applies already-committed migration files without creating new ones. Neither command has been run as part of this staging preparation. Before any authorized staging migration:

1. Verify the deployment points to the dedicated staging database and inspect its live schema and `_prisma_migrations` history.
2. Confirm a tested, recoverable backup and a documented rollback/restore plan.
3. Review all six migration SQL files above in timestamp order, including their data effects, constraints, foreign keys, and indexes. Specifically review the historical `Transaction.type` `EXPENSE` default, transaction-review/mobile-auth additions, and the `REJECTED` review state plus action-audit table.
4. Confirm the staging-only database and application credentials are configured in the host secret manager; do not put them in source control or this repository.
5. After explicit deployment approval only, run `npx prisma migrate deploy` against the verified staging target and check the resulting migration history and application behavior.

The initial migration is not safe to apply as-is to a database that already contains the application tables. Schema validation does not prove database reachability or migration status.

### Previously disclosed Gemma credential

Gemma integration remains disconnected. Manually revoke the credential disclosed during development at its issuing service, then review provider audit/access logs and deployment secret stores/logs for use or exposure during the relevant period. Remove any stale copies from secret stores after confirming they are no longer referenced. Do not create a replacement unless a future, separately approved integration has a verified secure endpoint and contract; store any future credential only in that service's secret manager.

## Deployment and known limitations

- Configure PostgreSQL, the required environment variables, HTTPS, and trusted proxy settings as appropriate for the host. Back up the database and inspect migration history before applying migrations.
- Complete the staging and credential-hygiene steps above before broader testing. Never put private credentials in source or browser bundles.
- `npm audit --omit=dev` reports no production dependency advisories after the Prisma 7 upgrade. The full `npm audit` still reports five high-severity findings in the development lint toolchain (`eslint-config-next`, `@next/eslint-plugin-next`, `fast-glob`, `micromatch`, and `braces`); review and update that toolchain before release.
- Dashboard analytics currently loads every transaction from the selected 12-month trend window into application memory; consider database-side aggregation as transaction volumes grow.
- Prisma 7 uses a PostgreSQL driver adapter (`@prisma/adapter-pg`). Keep Prisma CLI configuration and generated Prisma Client in sync with the installed Prisma major version.
- Recurring expenses are due-date tracking only. There is no scheduler, automatic transaction generation, or missed-occurrence backfill.
- The AI Analyst remains unavailable until a secure model endpoint and verified contract are provided.
- No live database migration, deployment, or external model request is performed by the project build or tests.

## Framework documentation

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Vercel deployment documentation

For Vercel-specific deployment options, see the [Vercel Platform](https://vercel.com/new?utm_medium=default-template&filter=next.js&utm_source=create-next-app&utm_campaign=create-next-app-readme).

Check out our [Next.js deployment documentation](https://nextjs.org/docs/app/building-your-application/deploying) for more details.
