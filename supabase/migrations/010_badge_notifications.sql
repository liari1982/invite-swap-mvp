-- ==========================================
-- サイト内バッジ（未読メッセージ＋新しい申込）
--
-- matches に既読・確認時刻を持たせる:
--   host_seen_at       … 募集主が申込（合意画面）を初めて開いた時刻。
--                        null の交渉中マッチが「新しい申込」として数えられる
--   host_last_read_at  … 募集主がメッセージを最後に読んだ時刻
--   guest_last_read_at … 参加者がメッセージを最後に読んだ時刻
--
-- 既存マッチは実行時点で既読・確認済みにして、過去分が一斉に
-- バッジに出ないようにする。
--
-- このSQLの実行前でもアプリは壊れない。カラムが無い間は
-- 同じ端末のlocalStorageで既読を代用する（端末を変えると既読は引き継がれない）。
-- ==========================================

alter table public.matches
  add column if not exists host_seen_at timestamptz,
  add column if not exists host_last_read_at timestamptz,
  add column if not exists guest_last_read_at timestamptz;

comment on column public.matches.host_seen_at is '募集主が申込を確認した時刻。null は未確認（新しい申込）';
comment on column public.matches.host_last_read_at is '募集主がメッセージを最後に読んだ時刻';
comment on column public.matches.guest_last_read_at is '参加者がメッセージを最後に読んだ時刻';

update public.matches
   set host_seen_at = coalesce(host_seen_at, now()),
       host_last_read_at = coalesce(host_last_read_at, now()),
       guest_last_read_at = coalesce(guest_last_read_at, now());

-- 相手の既読・確認時刻は書き換えられないようにする
create or replace function public.enforce_badge_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
begin
  if actor is null then
    return new;
  end if;

  if actor = old.host_id then
    if new.guest_last_read_at is distinct from old.guest_last_read_at then
      raise exception 'この項目は招待される側のみ変更できます';
    end if;
  elsif actor = old.guest_id then
    if new.host_seen_at is distinct from old.host_seen_at
       or new.host_last_read_at is distinct from old.host_last_read_at then
      raise exception 'この項目は招待する側のみ変更できます';
    end if;
  else
    raise exception 'マッチの当事者以外は更新できません';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_matches_badge_columns on public.matches;
create trigger trg_matches_badge_columns
  before update on public.matches
  for each row
  execute function public.enforce_badge_columns();
