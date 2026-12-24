-- Only server-side SQL can access purchases. No grants to the browser Data API.
create table public.tide_orders (
  payment text primary key,
  session_hash text unique not null,
  key_hash text unique not null,
  proof text,
  created_at timestamptz not null default now(),
  sending_until timestamptz,
  sent_at timestamptz
);
create table public.tide_refunds (payment text primary key);
alter table public.tide_orders enable row level security;
alter table public.tide_refunds enable row level security;
revoke all on public.tide_orders, public.tide_refunds from public, anon, authenticated;
