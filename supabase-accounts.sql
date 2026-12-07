-- HouseSplit with accounts. Paste ALL of this into Supabase → SQL Editor → Run.
-- Safe to run more than once.
--
-- Who can see what:
--   • Everyone signed in can see other people's name and @username (that's how friend search works),
--     but never their email. Searching by email only finds an exact match.
--   • You only see groups you're a member of, and expenses you're part of (or that are in your groups).

-- ---------- Tables ----------
create table if not exists profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null,
  username text not null unique check (username ~ '^[a-z0-9_.]{3,20}$'),
  email text not null,
  currency text not null default '£',
  created_at timestamptz not null default now()
);

create table if not exists friendships (
  user_id uuid not null references profiles(id) on delete cascade,
  friend_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, friend_id)
);

create table if not exists groups (
  id text primary key,
  name text not null,
  icon text not null default '🏠',
  created_by uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists group_members (
  group_id text not null references groups(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  primary key (group_id, user_id)
);

-- Expenses and payments. "participants" = everyone involved, used to decide who can see it.
create table if not exists items (
  id text primary key,
  group_id text references groups(id) on delete cascade,
  data jsonb not null,
  participants uuid[] not null,
  created_by uuid not null references profiles(id) on delete cascade,
  at bigint not null
);

create index if not exists group_members_user on group_members(user_id);
create index if not exists items_group on items(group_id);
create index if not exists items_participants on items using gin(participants);

-- ---------- New sign-ups get a profile automatically ----------
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, name, username, email)
  values (new.id,
          coalesce(nullif(trim(new.raw_user_meta_data->>'name'), ''), split_part(new.email, '@', 1)),
          lower(new.raw_user_meta_data->>'username'),
          lower(new.email));
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function handle_new_user();

-- ---------- Helper functions ----------
create or replace function is_member(g text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from group_members where group_id = g and user_id = auth.uid())
$$;

create or replace function username_taken(u text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where username = lower(trim(u)))
$$;

-- Find people by @username or name (starts with / contains), or by their exact email.
create or replace function search_people(q text) returns table (id uuid, name text, username text)
language sql stable security definer set search_path = public as $$
  with t as (select lower(trim(leading '@' from trim(q))) as s)
  select p.id, p.name, p.username
  from profiles p, t
  where auth.uid() is not null and p.id <> auth.uid() and length(t.s) >= 2
    and (p.username like t.s || '%' or p.name ilike '%' || t.s || '%' or p.email = t.s)
  order by (p.username like t.s || '%') desc, p.name
  limit 20
$$;

create or replace function add_friend(f uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or f = auth.uid() then raise exception 'not allowed'; end if;
  insert into friendships (user_id, friend_id) values (auth.uid(), f), (f, auth.uid())
  on conflict do nothing;
end $$;

create or replace function remove_friend(f uuid) returns void
language sql security definer set search_path = public as $$
  delete from friendships
  where (user_id = auth.uid() and friend_id = f) or (user_id = f and friend_id = auth.uid())
$$;

-- ---------- Access rules ----------
alter table profiles enable row level security;
alter table friendships enable row level security;
alter table groups enable row level security;
alter table group_members enable row level security;
alter table items enable row level security;

-- profiles: names/usernames visible to signed-in users; emails hidden; you edit only your own name/currency
revoke all on profiles from anon, authenticated;
grant select (id, name, username, currency, created_at) on profiles to authenticated;
grant update (name, currency) on profiles to authenticated;
drop policy if exists profiles_read on profiles;
drop policy if exists profiles_update on profiles;
create policy profiles_read on profiles for select to authenticated using (true);
create policy profiles_update on profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- friendships: you see your own; adding/removing goes through add_friend / remove_friend
revoke insert, update, delete on friendships from anon, authenticated;
drop policy if exists friendships_read on friendships;
create policy friendships_read on friendships for select to authenticated using (user_id = auth.uid());

-- groups
drop policy if exists groups_read on groups;
drop policy if exists groups_insert on groups;
drop policy if exists groups_update on groups;
drop policy if exists groups_delete on groups;
create policy groups_read on groups for select to authenticated using (created_by = auth.uid() or is_member(id));
create policy groups_insert on groups for insert to authenticated with check (created_by = auth.uid());
create policy groups_update on groups for update to authenticated using (is_member(id));
create policy groups_delete on groups for delete to authenticated using (is_member(id));

-- group members
drop policy if exists members_read on group_members;
drop policy if exists members_insert on group_members;
drop policy if exists members_delete on group_members;
create policy members_read on group_members for select to authenticated using (is_member(group_id));
create policy members_insert on group_members for insert to authenticated with check (
  is_member(group_id) or exists (select 1 from groups g where g.id = group_id and g.created_by = auth.uid()));
create policy members_delete on group_members for delete to authenticated using (is_member(group_id));

-- expenses and payments
drop policy if exists items_read on items;
drop policy if exists items_insert on items;
drop policy if exists items_update on items;
drop policy if exists items_delete on items;
create policy items_read on items for select to authenticated
  using (auth.uid() = any(participants) or (group_id is not null and is_member(group_id)));
create policy items_insert on items for insert to authenticated with check (
  created_by = auth.uid() and
  (case when group_id is null then auth.uid() = any(participants) else is_member(group_id) end));
create policy items_update on items for update to authenticated
  using (auth.uid() = any(participants) or (group_id is not null and is_member(group_id)));
create policy items_delete on items for delete to authenticated
  using (auth.uid() = any(participants) or (group_id is not null and is_member(group_id)));

-- ---------- Give a profile to anyone who signed up before this script ran ----------
insert into profiles (id, name, username, email)
select u.id,
       coalesce(nullif(trim(u.raw_user_meta_data->>'name'), ''), split_part(u.email, '@', 1)),
       lower(u.raw_user_meta_data->>'username'),
       lower(u.email)
from auth.users u
where u.raw_user_meta_data->>'username' ~ '^[a-z0-9_.]{3,20}$'
on conflict do nothing;

-- Tell the API about the new tables right away
notify pgrst, 'reload schema';
