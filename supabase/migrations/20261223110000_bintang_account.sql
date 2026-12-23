-- One Bintang account: other Bintang apps let people sign in with their Bintang Class account.
--
-- The kids app has its own database and login list, so it gets a one-time code (like "Sign in with Google"):
--   1. The kids app sends the person to /connect here, with a random challenge (PKCE).
--   2. Signed in, they tap Continue. connect_new_code() makes a code tied to them, to that app's exact
--      return address and to the challenge. It lasts two minutes.
--   3. The kids app's server trades the code, with the secret behind the challenge, for the person's
--      id, email and name (connect_redeem). It works once. Nothing else is shared.
-- Only return addresses listed in connect_apps can be used. Codes are stored as SHA-256 hashes.
--
-- Parent HQ (hub.bintangkids.com) has no database. It saves the family's profiles in parent_hq, through
-- /api/hq, as the signed-in person.

create table public.connect_apps (
  redirect_uri text primary key,
  name text not null
);
alter table public.connect_apps enable row level security;
revoke all on public.connect_apps from anon, authenticated;
insert into public.connect_apps (redirect_uri, name) values
  ('https://app.bintangkids.com/auth/bintang', 'Bintang Kids'),
  ('https://bintangkids.vercel.app/auth/bintang', 'Bintang Kids');

create table public.connect_codes (
  code_hash text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  redirect_uri text not null references public.connect_apps (redirect_uri) on delete cascade,
  challenge text not null,
  expires_at timestamptz not null
);
create index connect_codes_user on public.connect_codes (user_id);
create index connect_codes_app on public.connect_codes (redirect_uri);
alter table public.connect_codes enable row level security;
revoke all on public.connect_codes from anon, authenticated;

-- The app's name for a return address, or null when the address isn't one of ours.
create or replace function public.connect_app(p_redirect text)
returns text language sql stable security definer set search_path = '' as $$
  select name from public.connect_apps where redirect_uri = p_redirect
$$;

-- The signed-in person agrees to continue to an app.
create or replace function public.connect_new_code(p_redirect text, p_challenge text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  v_code text := translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/=', '-_');
begin
  -- The other app trusts the email address, so it must be a confirmed one.
  if me is null or not exists (select 1 from auth.users where id = me and email is not null and email_confirmed_at is not null) then
    raise exception 'Confirm your email first.';
  end if;
  if not exists (select 1 from public.connect_apps where redirect_uri = p_redirect) then
    raise exception 'Unknown app.';
  end if;
  if p_challenge is null or p_challenge !~ '^[A-Za-z0-9_-]{43}$' then
    raise exception 'Bad request.';
  end if;
  delete from public.connect_codes where user_id = me or expires_at < now();
  insert into public.connect_codes (code_hash, user_id, redirect_uri, challenge, expires_at)
  values (private.sha(v_code), me, p_redirect, p_challenge, now() + interval '2 minutes');
  return v_code;
end $$;

-- The app's server trades the code for who signed in. Any failed try also uses the code up.
create or replace function public.connect_redeem(p_code text, p_verifier text, p_redirect text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c record;
begin
  delete from public.connect_codes where code_hash = private.sha(coalesce(p_code, '')) returning * into c;
  if not found or c.expires_at < now() or c.redirect_uri is distinct from p_redirect
     or c.challenge is distinct from rtrim(translate(encode(extensions.digest(convert_to(coalesce(p_verifier, ''), 'UTF8'), 'sha256'), 'base64'), '+/', '-_'), '=') then
    return null;
  end if;
  return (
    select jsonb_build_object('id', u.id, 'email', lower(u.email), 'name', coalesce(u.raw_user_meta_data ->> 'full_name', ''))
    from auth.users u where u.id = c.user_id and u.email_confirmed_at is not null
  );
end $$;

revoke execute on function public.connect_new_code(text, text) from public, anon;
grant execute on function public.connect_new_code(text, text) to authenticated;
revoke execute on function public.connect_app(text) from public;
grant execute on function public.connect_app(text) to anon, authenticated;
-- Called by the other app's server without a session; the code and its secret are the permission.
revoke execute on function public.connect_redeem(text, text, text) from public;
grant execute on function public.connect_redeem(text, text, text) to anon, authenticated;

-- Parent HQ: one small document per person, readable and writable only by them.
create table public.parent_hq (
  user_id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  doc jsonb not null check (jsonb_typeof(doc) = 'object' and pg_column_size(doc) < 32768),
  updated_at timestamptz not null default now()
);
alter table public.parent_hq enable row level security;
revoke all on public.parent_hq from anon, authenticated;
grant select, insert, update, delete on public.parent_hq to authenticated;
create policy parent_hq_select on public.parent_hq for select to authenticated using (user_id = (select auth.uid()));
create policy parent_hq_insert on public.parent_hq for insert to authenticated with check (user_id = (select auth.uid()));
create policy parent_hq_update on public.parent_hq for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy parent_hq_delete on public.parent_hq for delete to authenticated using (user_id = (select auth.uid()));
