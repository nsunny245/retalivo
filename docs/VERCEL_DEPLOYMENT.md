# Retalivo public testing on Vercel

Use Vercel to host the Next.js application and Supabase for PostgreSQL/Auth. This application does not need a Docker container. Vercel detects Next.js when importing the GitHub repository.

## Import the repository

1. Sign in to Vercel with the approved account.
2. Add New Project and import `nsunny245/retalivo`.
3. Use the repository root, Next.js framework, Node.js 22, default output directory, `npm ci` installation and `npm run build` build command.
4. Configure the environment before deployment. No database credentials should be committed to GitHub.

## Environment variables

| Variable | Value / use |
| --- | --- |
| NEXT_PUBLIC_SITE_URL | The exact HTTPS public project domain, with no trailing slash. Auth callbacks and same-origin API checks depend on it. |
| NEXT_PUBLIC_SUPABASE_URL | Supabase project API URL. |
| NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY | Public publishable key from the integration. NEXT_PUBLIC_SUPABASE_ANON_KEY remains supported as a fallback. |
| NEXT_PUBLIC_ALLOW_INDEXING | `false` for public testing; set `true` only when ready for indexing. |
| SUPABASE_SECRET_KEY | Optional server-only secret (SUPABASE_SERVICE_ROLE_KEY remains supported as a fallback) for the pilot-interest endpoint. Owner signup and tenant operations use user-scoped sessions and do not require this key. Without it, pilot-interest submissions explicitly report that they were not saved. |

Set the public variables for Production. Rebuild after changes because NEXT_PUBLIC values are embedded during build. A preview on another domain needs its own matching site URL and Supabase callback allowlist; do not assume the production URL works for every preview.

## Supabase authentication

After the public project domain is known, configure Supabase Authentication → URL Configuration:

- Site URL: `https://YOUR_DOMAIN`
- Redirect URLs: `https://YOUR_DOMAIN/auth/callback`
- Redirect URLs: `https://YOUR_DOMAIN/auth/callback?next=/update-password`

Retain the exact local callback entries if development still uses localhost. Keep email confirmation enabled. Check that the email provider supports delivery to invited testers; default Supabase email delivery can be limited.

## Test the deployed application

Verify home, demo, sign-up, sign-in, recovery and legal routes. Then have a tester create an account using their own inbox and password, open the verification link in the same browser, create their organization and first branch, sign out/in, and test recovery. Verify the confirmation redirects stay on the public domain.

Run `TEST_BASE_URL=https://YOUR_DOMAIN npm run test:access` against a publicly reachable deployment. It makes anonymous requests and checks authentication/cross-origin denial without creating business records. If Vercel deployment protection is enabled, those requests need to run through an authorized testing workflow instead; do not disable protection automatically.

## Database deployment is separate

Supabase's native GitHub integration handles pending migrations on `main`. Migration versions `0001` and `0002` are already applied. Importing into Vercel does not migrate PostgreSQL. Do not replay those scripts manually.

## Testing scope

The public website, local-data retail demo and initial owner account/organization flows are available for testing. The app is not approved for paid retail launch or live transaction records. The founder console, staff invitations and production retail/workforce operations remain unfinished. A configured hosting URL does not remove those limits.

References: [Vercel project import](https://vercel.com/docs/projects/managing-projects), [Vercel environment variables](https://vercel.com/docs/environment-variables), [Supabase redirects](https://supabase.com/docs/guides/auth/redirect-urls).
