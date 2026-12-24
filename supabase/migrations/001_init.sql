create table users (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  x_handle text,
  completed_count integer not null default 0,
  is_banned boolean not null default false,
  created_at timestamptz not null default now()
);

create table posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references users(id) on delete cascade,
  offer_group text not null,
  event_date date not null,
  venue text not null,
  benefit_summary text not null,
  newbie_policy text not null default 'unknown',
  ticket_policy text not null default 'negotiable',
  want_group text not null,
  status text not null default 'open',
  created_at timestamptz not null default now()
);

create table matches (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references posts(id) on delete cascade,
  host_id uuid not null references users(id),
  guest_id uuid not null references users(id),
  status text not null default 'negotiating',
  agreement jsonb not null default '{
    "payment_method": null,
    "meetup_place_time": null,
    "newbie_rule_checked": false,
    "cancel_policy": null,
    "host_agreed": false,
    "guest_agreed": false
  }'::jsonb,
  host_completed boolean not null default false,
  guest_completed boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (post_id, guest_id)
);

create table messages (
  id uuid primary key default gen_random_uuid(),
  match_id uuid not null references matches(id) on delete cascade,
  sender_id uuid not null references users(id),
  body text not null,
  created_at timestamptz not null default now()
);
