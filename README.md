# Retalivo

Initial Next.js/TypeScript implementation based on the supplied PRD and Retalivo logo set.

Run `npm install` and `npm run dev`, then open http://localhost:3000. The interactive demo is at `/workspace`.

See [implementation status](docs/IMPLEMENTATION.md) for completed features and the required production gates. The demo uses local browser storage and must not be used for real transactions.

For database setup and future migrations, follow [the Supabase guide](docs/SUPABASE_SETUP.md). Supabase is connected to `main` with automatic production migrations enabled; new migration files pushed or merged there are eligible for application to the connected database.

Owner account setup is available at `/sign-up`, with protected organization access at `/app`. See [Gate B details](docs/GATE_B.md) for behavior and verification limits. Run `npm run test:access` against a running local server to check API guards.

For public testing, use the [Vercel deployment guide](docs/VERCEL_DEPLOYMENT.md). Search indexing is off by default; opt in with `NEXT_PUBLIC_ALLOW_INDEXING=true` only when ready for launch.

Public test site: https://retalivo.vercel.app. Saved retail and workforce workflows are available for supervised testing. See the [current acceptance journeys](docs/ACCEPTANCE_JOURNEYS.md) for verified flows and remaining paid-launch gates.
