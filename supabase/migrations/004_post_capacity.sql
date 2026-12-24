-- 募集に招待枠の定員（何人まで招待できるか）を追加する
-- 既存の募集は capacity = null（未設定）のまま。表示側は未設定なら出さない。
alter table public.posts
  add column if not exists capacity integer
  check (capacity is null or capacity >= 1);

comment on column public.posts.capacity is '招待枠の定員（人）。null は未設定';
