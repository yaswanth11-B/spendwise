# SpendWise

SpendWise is a personal finance dashboard for recording transactions, reviewing spending and income, tracking monthly category budgets, importing CSV history, and tracking recurring-expense due dates.

## Features and architecture

- Responsive Next.js App Router dashboard built with React, TypeScript, Tailwind CSS, and Recharts.
- Auth.js Credentials authentication with Argon2id password hashes.
- PostgreSQL persistence through Prisma 7 and its `pg` driver adapter for users, categories, transactions, budgets, imports, and recurring-expense rules.
- Authenticated, user-scoped APIs and server-rendered financial analytics; Zod validates request data.
- Rupee-valued PostgreSQL `DECIMAL(12,2)` amounts and UTC month boundaries.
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

## Authentication and database setup

The dashboard is protected by Auth.js credentials authentication. Registration is available at `/register`, sign-in at `/login`, and protected finance APIs are under `/api`. Passwords are Argon2id-hashed; user-owned records are stored in PostgreSQL through Prisma.

Dashboard analytics include income, expenses, recorded net balance, cash-flow trends, category totals, recent transactions, and monthly budget usage from the signed-in user's database records. Amounts are stored as PostgreSQL `DECIMAL(12,2)` in rupees. Report periods and budget month boundaries use UTC, with the ending boundary exclusive.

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

The checked-in migrations create the `User`, `Category`, `Transaction`, and `Budget` tables, add the transaction type field, and add CSV import batches and recurring expense rules. Prisma 7 reads the database URL from `prisma.config.ts`; `.env.local` is loaded for Prisma CLI commands through `dotenv`. The Phase 4 migration backfills existing transaction rows as `EXPENSE`; review and correct historical income classifications if needed. Never apply the initial migration as-is to a database that already contains these tables. The application does not run migrations automatically. Do not use `prisma migrate reset` on a database with data.

### CSV transaction imports

Upload a UTF-8 `.csv` file of at most 2 MB (5,000 data rows). Required headers are `date,description,amount,type,category`; `external_id` is optional. Dates must be real `YYYY-MM-DD` calendar dates, amounts must be positive rupee values with at most two decimal places, types must be `INCOME` or `EXPENSE`, and category values must match a uniquely named category owned by the signed-in user (case-insensitive). For example:

```csv
date,description,amount,type,category,external_id
2026-10-04,"Cafe, corner",125.50,EXPENSE,Food & dining,bank-transaction-184
```

The preview identifies malformed rows before commit; users can import only the valid rows. Exact-file retries are idempotent per user using a SHA-256 file fingerprint. Across different files, duplicate detection uses the optional source `external_id`, unique per user; rows without that identifier are not heuristically deduplicated based on descriptions or amounts. After commit, raw preview row data is cleared while the import status and counts remain.

### Recurring expenses

Recurring rules support weekly, monthly, and yearly frequencies, owned categories, start/next due dates, optional end dates, and pause/resume. Month-end dates stay anchored to the original start day (for example, a schedule starting on the 31st goes to the last day of February, then returns to the 31st where available). Advancing the due date is an explicit, guarded action and does not create a transaction. No scheduler or automatic transaction generation is configured. Missed occurrences are not backfilled; advance a rule one scheduled occurrence at a time after review.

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

Login and registration currently have no rate limiter. Login returns a generic invalid-credentials result, and registration returns the same success response whether an email is new or already registered. However, missing users skip password-hash verification, so response timing may still differ; do not treat generic messages as a replacement for throttling.

Before exposing staging beyond a trusted test group, configure a shared edge/WAF or hosting-platform rate limit for the Auth.js credentials sign-in endpoint and `/api/auth/register`. Use limits keyed by both source IP and a normalized account identifier where supported, return `429` with `Retry-After`, and avoid logging raw credentials or account identifiers. Ensure limits work across all instances and do not lock out all users behind a shared NAT. This repository does not configure a provider-specific mechanism; do not add a process-local in-memory limiter as a production substitute. If application-level enforcement is required, first select an approved shared store/provider and define its outage behavior.

### Migration safety

Existing migration SQL is checked in under `prisma/migrations/`:

- `20261020235200_initial_finance_auth/migration.sql`
- `20261021000000_analytics_and_budgets/migration.sql`
- `20261021220000_csv_imports_recurring_expenses/migration.sql`
- `migration_lock.toml` records the PostgreSQL provider.

`npm run db:migrate` runs `prisma migrate dev`, intended for development: it can create migration files and is not the deployment migration workflow. For a reviewed deployment target, `npx prisma migrate deploy` applies already-committed migration files without creating new ones. Neither command has been run as part of this staging preparation. Before any authorized staging migration, confirm the target is the dedicated staging database and inspect its current schema and migration history; the initial migration is not safe to apply as-is to a database that already contains the application tables. The analytics migration adds `Transaction.type` with an `EXPENSE` default, so review historical classification implications. Schema validation does not prove database reachability or migration status.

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
