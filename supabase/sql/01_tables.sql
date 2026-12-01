-- 01: tables and lock-down. Run once, on a new project, in Supabase > SQL Editor.
-- All shop data lives in the "app" schema, which the website's API cannot reach.
-- The website can only call the functions we explicitly allow (file 02 onwards).
begin;

create extension if not exists pgcrypto with schema extensions;

create schema app;
revoke all on schema app from public, anon, authenticated;

-- new functions are closed unless we open them one by one
alter default privileges revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from anon, authenticated;

-- shared helper: remembers when a row last changed (used later for the Sheets backup)
create function app.touch() returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end $$;

/* ---------- catalogue (Google Sheets is the master) ---------- */
create table app.settings (
  key   text primary key,
  value text not null default '',
  notes text not null default ''
);

create table app.categories (
  name  text primary key,
  te    text not null default '',
  icon  text not null default '',
  image text not null default '',
  sort  int  not null default 0
);

create table app.items (
  id          text primary key,
  te          text    not null default '',
  en          text    not null,
  unit        text    not null default 'kg',
  step        numeric not null default 1  check (step > 0),
  min_qty     numeric not null default 1  check (min_qty > 0),
  max_qty     numeric not null default 10 check (max_qty > 0),
  price       numeric not null default 0  check (price >= 0),
  available   boolean not null default false,
  sort        int     not null default 0,
  icon        text    not null default '',
  image       text    not null default '',
  category    text    not null default '',
  translit    text    not null default '',
  tags        text    not null default '',
  pack_note   text    not null default '',
  off1kg_pct  numeric not null default 0 check (off1kg_pct between 0 and 100),
  off2kg_pct  numeric not null default 0 check (off2kg_pct between 0 and 100)
);

create table app.zones (
  name         text primary key,
  max_km       numeric not null default 0,
  min_order    numeric not null default 0,
  delivery_fee numeric not null default 0,
  free_above   numeric not null default 0,
  tier         int     not null default 99,
  active       boolean not null default true,
  polygon      jsonb,   -- [[[lng,lat],...]] ; extra rings are holes
  notes        text    not null default ''
);

/* ---------- customers (private) ---------- */
create table app.customers (
  phone      text primary key check (phone ~ '^[0-9]{10}$'),
  name       text not null default '',
  pin_hash   text,               -- bcrypt; never the PIN itself
  pin_fails  int  not null default 0,
  joined     timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table app.sessions (
  token_hash   text primary key,  -- only a fingerprint of the login token is stored
  phone        text not null references app.customers(phone) on delete cascade,
  created_at   timestamptz not null default now(),
  last_used_at timestamptz not null default now()
);
create index on app.sessions (phone);

create table app.login_failures (
  ip        text not null,
  failed_at timestamptz not null default now()
);
create index on app.login_failures (ip, failed_at);

create table app.addresses (
  id             text primary key,
  phone          text not null references app.customers(phone) on delete cascade,
  label          text not null default 'Home',
  lat            double precision not null,
  lng            double precision not null,
  flat           text not null default '',
  landmark       text not null default '',
  leave_at       text not null default 'At door',
  receiver_name  text not null default '',
  receiver_phone text not null default '',
  distance_km    numeric,
  zone           text not null default '',
  active         boolean not null default true,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index on app.addresses (phone);

/* ---------- orders and money (private) ----------
   No link to app.customers on purpose: money history must survive even if a customer row is removed. */
create table app.orders (
  id             text primary key,
  placed_at      timestamptz not null default now(),
  delivery_date  date not null,
  phone          text not null,
  name           text not null default '',
  addr_id        text not null default '',
  label          text not null default '',
  address        text not null default '',
  landmark       text not null default '',
  leave_at       text not null default '',
  receiver       text not null default '',
  receiver_phone text not null default '',
  lat            double precision,
  lng            double precision,
  distance_km    numeric,
  zone           text not null default '',
  pay_id         text not null default '',
  pay_mode       text not null default '',
  updated_at     timestamptz not null default now()
);
create index on app.orders (phone);
create index on app.orders (delivery_date);
create index on app.orders (updated_at);

-- status is per line, as in your Orders tab today
create table app.order_lines (
  order_id     text    not null references app.orders(id) on delete cascade,
  line_no      int     not null,
  item_id      text    not null,   -- 'FEE' = delivery fee
  item         text    not null default '',
  qty          numeric not null default 0,
  unit         text    not null default '',
  price        numeric not null default 0,
  line_total   numeric not null default 0,
  list_total   numeric,
  discount_pct numeric not null default 0,
  status       text    not null default 'Placed' check (status in ('Placed','Delivered','Cancelled','Replaced')),
  updated_at   timestamptz not null default now(),
  primary key (order_id, line_no)
);
create index on app.order_lines (updated_at);

create table app.payments (
  id         text primary key,    -- PNF-ddMM-001
  kind       text not null check (kind in ('Order','Topup')),
  order_id   text not null default '',
  phone      text not null,
  name       text not null default '',
  created_at timestamptz not null default now(),
  due        numeric not null,
  payable    numeric not null,
  status     text not null default 'Unpaid' check (status in ('Unpaid','Check','Paid','Cancelled')),
  tapped_at  timestamptz,
  note       text not null default '',
  updated_at timestamptz not null default now()
);
create index on app.payments (phone);
create index on app.payments (updated_at);

create table app.topups (          -- older top-ups
  id         bigint generated by default as identity primary key,
  created_at timestamptz not null default now(),
  phone      text not null,
  name       text not null default '',
  amount     numeric not null,
  utr        text not null default '',
  status     text not null default 'Pending' check (status in ('Pending','Verified','Rejected')),
  note       text not null default ''
);
create index on app.topups (phone);

create table app.adjustments (
  id         bigint generated by default as identity primary key,
  created_at timestamptz not null default now(),
  phone      text not null,
  amount     numeric not null,
  reason     text not null default '',
  sheet_key  text unique           -- lets the Sheet re-send a row without adding it twice
);
create index on app.adjustments (phone);

create table app.waitlist (
  id          bigint generated by default as identity primary key,
  created_at  timestamptz not null default now(),
  name        text not null default '',
  phone       text not null,
  lat         double precision,
  lng         double precision,
  distance_km numeric,
  note        text not null default ''
);

-- 'live' = 'yes' blocks the import script from wiping real data after switch-over
create table app.meta (key text primary key, value text not null);
insert into app.meta values ('live', 'no');

/* ---------- change tracking, row level security, server access ---------- */
do $$
declare t text;
begin
  foreach t in array array['customers','addresses','orders','order_lines','payments'] loop
    execute format('create trigger touch before update on app.%I for each row execute function app.touch()', t);
  end loop;
  -- second lock: security on with no policy, so nothing is allowed even if access were granted by mistake
  for t in select tablename from pg_tables where schemaname = 'app' loop
    execute format('alter table app.%I enable row level security', t);
  end loop;
end $$;

-- only the secret server key (used by Apps Script) may use these tables
grant usage on schema app to service_role;
grant all on all tables in schema app to service_role;
grant usage, select on all sequences in schema app to service_role;

commit;
