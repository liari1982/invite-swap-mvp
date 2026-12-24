-- ==========================================
-- 実績加算を「良い・普通を受けた人だけ」に変更する
-- (003_match_completed_trigger.sql のトリガーを置き換え)
--
-- ルール:
--   * 双方が当日評価を送信した時点で判定する(片方だけでは加算しない)
--   * 相手から受けた評価が 良い(good) / 普通(ok) の人だけ
--     completed_count を +1 する。悪い(bad) を付けられた人は加算なし
--     - 募集主(host) は guest_review の rating で判定
--     - 参加者(guest) は host_review の rating で判定
--   * 加算はこのトリガーだけが行う。クライアント側の加算は
--     同PRで削除済み(二重カウント解消)
--   * 二重加算防止:
--     - host_completed / guest_completed が両方 false→true に
--       なった更新でのみ判定する
--     - agreement.counted_for_completion が true のマッチは再判定しない
--     - 判定したら counted_for_completion を true にする
--     - ユーザーが counted_for_completion を直接書き換えることは
--       ガードトリガーで禁止する(評価の再送信・変更や
--       completed フラグの付け外しでも再加算されない)
--   * 過去に加算済みの実績は遡って変更しない
-- ==========================================

-- counted_for_completion はトリガーだけが変更できるようにする。
-- トリガーは名前順に実行されるため、このガード
-- (trg_matches_agreement_counted_guard) は合意権限トリガー
-- (trg_matches_agreement_permissions) と完了トリガー
-- (trg_matches_completed) より先に実行され、完了トリガー自身が
-- counted_for_completion を true にする更新は妨げない。
create or replace function public.guard_counted_for_completion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- SQL Editor / service role など、ログインユーザーがいない更新は通す
  if auth.uid() is null then
    return new;
  end if;

  if coalesce((old.agreement ->> 'counted_for_completion')::boolean, false)
     is distinct from
     coalesce((new.agreement ->> 'counted_for_completion')::boolean, false) then
    raise exception '実績の加算状態は変更できません';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_matches_agreement_counted_guard on public.matches;
create trigger trg_matches_agreement_counted_guard
  before update on public.matches
  for each row
  execute function public.guard_counted_for_completion();

create or replace function public.handle_match_completed()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  was_completed boolean;
  now_completed boolean;
  already_counted boolean;
  host_received_rating text;
  guest_received_rating text;
begin
  was_completed := coalesce(old.host_completed, false) and coalesce(old.guest_completed, false);
  now_completed := coalesce(new.host_completed, false) and coalesce(new.guest_completed, false);
  already_counted := coalesce((old.agreement ->> 'counted_for_completion')::boolean, false);

  if (not was_completed) and now_completed then
    new.status := 'completed';
    new.updated_at := now();

    if not already_counted then
      -- 受けた評価で判定する。評価が無い/不明な場合は加算しない。
      host_received_rating := new.agreement -> 'guest_review' ->> 'rating';
      guest_received_rating := new.agreement -> 'host_review' ->> 'rating';

      if host_received_rating in ('good', 'ok') then
        update public.users
           set completed_count = completed_count + 1
         where id = new.host_id;
      end if;

      if guest_received_rating in ('good', 'ok') then
        update public.users
           set completed_count = completed_count + 1
         where id = new.guest_id;
      end if;

      new.agreement := coalesce(new.agreement, '{}'::jsonb)
        || jsonb_build_object('counted_for_completion', true);
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_matches_completed on public.matches;
create trigger trg_matches_completed
  before update of host_completed, guest_completed on public.matches
  for each row
  execute function public.handle_match_completed();
