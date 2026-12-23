# Bintang Class

Multi-tenant SaaS for Quran / mengaji classes and Islamic learning centres in Malaysia.
Each centre gets its own private space with owner, admin, teacher and parent roles, per-centre billing,
and a platform admin with a light CRM.

**Stack:** Supabase (Postgres, Auth, RLS) and Next.js 15 on Vercel (Singapore)

## Deploys

Vercel project `bintangclass` is connected to this repo: every push to `main` deploys production
(https://class.bintangkids.com) and every other branch or pull request gets its own preview link.

## Run it

```sh
cp .env.example .env.local   # fill in the publishable key from Supabase
npm install
npm run dev                  # http://localhost:3000
```

The app talks to Supabase as the signed-in user with the publishable key only; Row Level Security
decides what each role sees. There is no service-role key in the app.

## One Bintang account

This app's login list is the shared Bintang account:
- **Kids app** (app.bintangkids.com, its own database): "Continue with Bintang" opens `/connect`, which hands back a one-time
  code. Allowed return addresses are rows in `connect_apps`.
- **Parent HQ** (hub.bintangkids.com, a static page): signs in through `/connect/hub`, then reads and saves the parent's own
  row in `parent_hq` through `/api/hq`. Only that exact address may call it.

Having an account gives no access here: people still see only the centres they belong to.

## Installing on a phone

Bintang Class is a Progressive Web App: no app store needed.
- **Android (Chrome, Samsung Internet):** an *Install app* button appears in the app; or browser menu, then *Install app*.
- **iPhone (Safari):** Share, then *Add to Home Screen*. The app shows these steps itself.

The service worker (`public/sw.js`) caches only build files and icons, never pages, so a child's
records are not left on a shared family phone. Bump `VERSION` in it when changing what it caches.

## Tests

- **Database isolation** (`supabase/tests/rls_test.sql`): 139 checks across every role. Runs in CI on every PR.
- **End-to-end** (`e2e/pilot-flow.spec.ts`): owner, teacher (on a phone) and parent go through the pilot
  journey in real browsers against a local Supabase, including recording practice with a fake microphone. Runs in CI on every PR; screenshots are pushed to
  the `e2e-screenshots` branch under `shots/<commit>/`.
  Locally: `supabase start`, point `.env.local` at it, `npm run build && npm start`, then `npx playwright test`.

## Repo layout

```
supabase/
  config.toml   local Supabase (used by CI)
  migrations/   schema, roles and Row Level Security, applied in order
  tests/        rls_test.sql — signs in as every role and checks isolation (139 checks)
app/            Next.js routes: sign-in, /app (centres), /c/<centre>/… (role-aware), /invite/<token>
components/     star mark, star track, forms
lib/            Supabase client, roles, reading levels
e2e/            Playwright pilot journey
docs/
  security.md   tenancy model, role matrix, rules for new tables
.github/workflows/db-isolation.yml   runs the isolation tests on every PR and push to main
```

Product plan: [Mengaji Class App: Product Plan](https://claude.ai/artifact/LmiRNukVYUibXroL5u5xuM)

## Status

Following the product plan's build order:

- [x] **Phase 0, week 1** — tenants, roles, Row Level Security, recordings storage, activity log, isolation test in CI
- [ ] Phase 0 — name and domain, recruit 3 pilot centres (owner actions)
- [x] **Phase 1, part 1** — sign-in, centres, invites (link + WhatsApp), classes, students, Iqra levels, attendance, parent view
- [x] **Phase 1, part 2** — homework recordings: teacher sets practice, parent records at home, teacher replies with stars and a note
- [x] **Install as an app** — phones can add Bintang Class to the home screen (PWA: manifest, star icons, offline page, install banner)
- [x] **Platform dashboard** — overall statistics, centre health, plan controls, CRM and leads at `/admin`
- [ ] **Phase 2, weeks 6–9** — fees and payments, monthly reports, centre plan goes live
- [ ] **Phase 3, weeks 10–14** — paid ustaz checks, payouts, ratings

## Database

Supabase project: `bintangclass-db` (`ytafljclzofjnivahsdt`, Singapore).

Add the first platform admin from the SQL editor after they have signed up once:

```sql
insert into public.platform_admins (user_id)
select id from auth.users where email = 'you@example.com';
```

## Platform admin (you)

Centre owners and admins only ever see their own centre. The **platform admin** sees across all centres
at `/admin`: centres, active students, monthly revenue, teacher reply rate, 30-day activity, each
centre's health (New, Active, Quiet, At risk, Paused), plan and status controls, and the CRM (contacts,
stage, follow-ups, notes, leads). Children's names and recordings are never shown there; the numbers
come from `platform_centre_stats()` and `platform_daily_activity()`, which return counts only.

There is deliberately no button to make someone a platform admin. After they've signed up once:

```sql
insert into public.platform_admins (user_id)
select id from auth.users where email = 'you@example.com';
```

## Demo accounts

A demo centre (*Kelas Mengaji Nurul Iman*, `/c/nurul-iman-demo`) lives in `bintangclass-db` with
`owner@`, `teacher@` and `parent@bintangclass.test`, plus a demo platform admin `admin@bintangclass.test`. Remove them before launch:

```sql
delete from public.centres where slug = 'nurul-iman-demo';
delete from auth.users where email like '%@bintangclass.test';
```
