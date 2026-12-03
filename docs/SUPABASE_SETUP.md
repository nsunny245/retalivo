# Set up and update the Supabase database

This repository contains an initial database foundation. Applying it creates the schema and owner-only read policies; it does not turn the browser demo into a production retail system. The demo at `/workspace` continues to use local browser storage.

## Current connected project

Project `yumaalbhhzsvzxhzmixl` is already migrated. Version `0001 / tenant_foundation` is recorded in Supabase migration history. GitHub integration is enabled for `nsunny245/retalivo`, working directory `.`, production branch `main`, with automatic production migrations on. Do not rerun the initial migration manually. The setup steps below apply to a new separate environment.

## 1. Create a fresh project

1. Open https://supabase.com/dashboard and create a project for Retalivo. Use a separate development project first.
2. Save the database password in your password manager. Do not put it in GitHub or send it in chat.
3. Wait for the project to finish provisioning.
4. Find the project reference in the dashboard URL: `https://supabase.com/dashboard/project/PROJECT_REF`.

If your project already contains tables or earlier migrations, inspect those before applying this initial migration. It creates new tables and is not intended to be run twice.

## 2. Apply the migration with the CLI (recommended)

From a terminal in the repository folder, with Node.js 22 or newer installed:

```sh
npm ci
npx supabase login
npx supabase init
npx supabase link --project-ref YOUR_PROJECT_REF
npx supabase migration list
npx supabase db push --dry-run
npx supabase db push
```

- `login` authenticates the CLI; enter credentials in its own prompt.
- `init` creates `supabase/config.toml`; run it once. If that file already exists, skip init. Keep generated project config in Git; temporary files and credentials are ignored.
- `link` asks for the database password as needed. Verify the selected project before continuing.
- Review the dry run: the initial pending migration should be `0001_tenant_foundation.sql`.
- `db push` applies pending migrations and tracks their versions. It does not upload frontend code.

The schema creates: organizations, memberships, branches, branch grants, subscriptions, products, stock movements, sales, sale lines, audit events and leads. It also creates an owner-membership helper and enables row-level security on every application table.

## 3. Verify the database

Open **SQL Editor → New query** in the selected project. Run this read-only check:

```sql
select tablename, rowsecurity
from pg_tables
where schemaname = 'public'
order by tablename;

select tablename, policyname, roles, cmd
from pg_policies
where schemaname = 'public'
order by tablename, policyname;

select version
from supabase_migrations.schema_migrations
order by version;
```

Expect all 11 application tables to have `rowsecurity = true`, owner-read policies on tenant tables, no client-access policies on leads, and migration version `0001`. Existing project objects may also appear.

Client writes to operational tables are deliberately denied. Users without an owner membership see no tenant records. Do not disable RLS to work around this; production onboarding and transactional operations still need implementation.

## 4. Connect the Next.js application

Copy `.env.example` to `.env.local` (this file is ignored by Git):

```sh
cp .env.example .env.local
```

Find the project URL and API keys in your project's **Connect** dialog or **Settings → API Keys**. Fill in:

```dotenv
NEXT_PUBLIC_SITE_URL=http://localhost:3000
NEXT_PUBLIC_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_OR_LEGACY_ANON_KEY
SUPABASE_SERVICE_ROLE_KEY=YOUR_SECRET_OR_LEGACY_SERVICE_ROLE_KEY
```

The variable names are the names this code currently reads. A modern publishable key can be used in the `ANON_KEY` variable; a modern secret key can be used in the server-only `SERVICE_ROLE_KEY` variable through supabase-js. Never place a secret/service-role key in a `NEXT_PUBLIC_` variable, source file, screenshot or GitHub secret printed by a workflow.

Restart `npm run dev` after changing environment variables. For deployment, add the same variables in the hosting provider's environment settings, set the real website URL, and rebuild/redeploy. Supabase is the database/auth service; the Next.js app needs its own host.

With this foundation connected:

- The pilot-interest form can insert leads using the server route. Check the `leads` table after a consented test submission.
- Sign-in can authenticate an existing Supabase user. It does not yet provision or open a live tenant workspace. Keep public signup disabled until onboarding and authorization are implemented.
- No real POS, stock, employee or attendance records are written by the demo.

## 5. Make future database updates

Once the CLI migration route is in use, create a new migration for each change:

```sh
npx supabase migration new describe_your_change
```

Edit the generated SQL file. Review it and test against a development database first. For a local Supabase stack, Docker must be running:

```sh
npx supabase start
npx supabase migration up
```

Run application and authorization tests. Commit the new migration with the corresponding code. To apply it to your linked remote development project:

```sh
npx supabase migration list
npx supabase db push --dry-run
npx supabase db push
```

Deploy reviewed changes to production separately, after checking backups and impact. Do not edit an already-applied migration; add a new one. Do not use `db reset --linked` on a database containing real records. For the connected Retalivo production project, Supabase’s native GitHub integration applies pending migration files when pushed or merged into main; no separate GitHub Actions workflow is required. Use reviewed changes and check deployment status in Supabase after each release. The manual CLI commands above are for a separately linked development environment or an intentional fallback.

## Dashboard-only alternative

For a fresh disposable development project, you can open `supabase/migrations/0001_tenant_foundation.sql`, copy its full contents into **SQL Editor → New query**, and run it once. The script uses a transaction so a failing statement rolls back its changes.

Choose this instead of the initial CLI push, not in addition to it. The SQL Editor does not record CLI migration history. If you later adopt the CLI, first verify every statement of this migration is already reflected in the database, then mark only this version applied:

```sh
npx supabase migration repair 0001 --status applied
npx supabase migration list
```

Repair updates history only; it does not apply or undo schema changes. Do not use it to hide a partially applied or mismatched migration.

## Common problems

| Problem | What to check |
| --- | --- |
| Relation already exists | The migration may already have been applied manually, or the project is not fresh. Inspect schema/history before retrying. |
| Permission denied / no tenant rows | Expected for non-owner client access in this foundation. Do not relax policies just to show demo data. |
| Pilot form says not connected | Confirm both server environment values are set, then restart or redeploy the app. |
| Invalid API key | Confirm the key belongs to the same project as the URL, with publishable/anon on the client and secret/service role on the server. |
| Migration history mismatch | Compare `migration list` with the actual schema. Repair only after verifying the exact applied changes. |

## Remaining production work

Read `docs/IMPLEMENTATION.md` for the full list: verified onboarding, server sessions, branch permissions, transactional stock/checkout, subscription enforcement, workforce events, returns/credit, founder console, rate limiting, backups and recovery, and legal review. The SQL was applied to project yumaalbhhzsvzxhzmixl on 2026-12-04. All 11 tables and their RLS/client privilege restrictions were verified. Migration 0001 is recorded in history, and GitHub automatic production migrations are enabled on main; do not reapply the initial migration to that project.

Official references: [database migrations](https://supabase.com/docs/guides/deployment/database-migrations), [local migrations](https://supabase.com/docs/guides/local-development/database-migrations), [API keys](https://supabase.com/docs/guides/getting-started/api-keys), [row-level security](https://supabase.com/docs/guides/database/postgres/row-level-security).
