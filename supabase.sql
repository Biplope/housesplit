-- HouseSplit database. Paste all of this into Supabase → SQL Editor → Run.
-- Each household has a secret code. The app sends it in an "x-house" header,
-- and these rules only show rows whose household matches that code, so
-- nobody can see another house's data without its link.

create table if not exists households (
  id text primary key,
  currency text not null default '$',
  created_at timestamptz not null default now()
);

create table if not exists people (
  id text primary key,
  household text not null references households(id) on delete cascade,
  name text not null,
  removed boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists entries (
  id text primary key,
  household text not null references households(id) on delete cascade,
  data jsonb not null,
  at bigint not null
);

create index if not exists people_household on people(household);
create index if not exists entries_household on entries(household);

create or replace function current_house() returns text language sql stable as $$
  select coalesce(current_setting('request.headers', true)::json ->> 'x-house', '')
$$;

alter table households enable row level security;
alter table people enable row level security;
alter table entries enable row level security;

drop policy if exists house_access on households;
drop policy if exists house_access on people;
drop policy if exists house_access on entries;
create policy house_access on households for all to anon using (id = current_house()) with check (id = current_house());
create policy house_access on people     for all to anon using (household = current_house()) with check (household = current_house());
create policy house_access on entries    for all to anon using (household = current_house()) with check (household = current_house());
