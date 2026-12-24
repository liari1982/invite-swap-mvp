-- ==========================================
-- 合意画面の記入権限と、双方合意後の変更禁止をDB側でも担保する
--
-- ルール:
--   * 交換条件 (agreement.exchange_request) は招待される側 (guest) のみ変更可
--   * 集合場所・時間 (agreement.meetup_place_time) と
--     キャンセル連絡ルール (agreement.cancel_policy) は招待する側 (host) のみ変更可
--   * 合意フラグ・キャンセル申請・評価は本人の分のみ変更可
--   * 双方が合意した後は、合意画面の項目と合意フラグを変更不可
--     (キャンセル申請・当日評価・完了/キャンセルへの状態遷移は引き続き可)
--   * post_id / host_id / guest_id は変更不可
--
-- 新規カラムは追加しない。実行前でもアプリはUI側の制御で動作し、
-- このSQLを実行すると直接APIを叩いた場合も含めてDBで拒否される。
-- ==========================================


-- agreement JSONB のキー比較。キーが無い状態と null / false は同じものとして扱う
-- (古いマッチでは一部のキーが存在しないため)
create or replace function public.agreement_value_changed(old_ag jsonb, new_ag jsonb, key text)
returns boolean
language sql
immutable
as $$
  select case
    when key in ('host_agreed', 'guest_agreed', 'host_cancel_agreed',
                 'guest_cancel_agreed', 'newbie_rule_checked',
                 'counted_for_completion')
      then coalesce((old_ag ->> key)::boolean, false)
           is distinct from coalesce((new_ag ->> key)::boolean, false)
    else coalesce(old_ag -> key, 'null'::jsonb)
         is distinct from coalesce(new_ag -> key, 'null'::jsonb)
  end;
$$;

create or replace function public.enforce_agreement_permissions()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  old_ag jsonb := coalesce(old.agreement, '{}'::jsonb);
  new_ag jsonb := coalesce(new.agreement, '{}'::jsonb);
  both_agreed boolean :=
    coalesce((old_ag ->> 'host_agreed')::boolean, false)
    and coalesce((old_ag ->> 'guest_agreed')::boolean, false);
  key text;
begin
  -- SQL Editor / service role など、ログインユーザーがいない更新は通す
  if actor is null then
    return new;
  end if;

  if new.post_id is distinct from old.post_id
     or new.host_id is distinct from old.host_id
     or new.guest_id is distinct from old.guest_id then
    raise exception 'マッチの当事者は変更できません';
  end if;

  -- 双方合意後は合意画面の項目と合意フラグを変更不可
  if both_agreed then
    foreach key in array array[
      'exchange_request', 'payment_method', 'meetup_place_time',
      'cancel_policy', 'newbie_rule_checked',
      'host_agreed', 'guest_agreed'
    ]
    loop
      if public.agreement_value_changed(old_ag, new_ag, key) then
        raise exception '双方が合意済みのため、合意画面の内容は変更できません';
      end if;
    end loop;

    if old.status = 'agreed' and new.status not in ('agreed', 'completed', 'cancelled') then
      raise exception '双方が合意済みのため、合意状態は変更できません';
    end if;
  end if;

  if actor = old.host_id then
    -- 招待する側は交換条件と、相手(guest)のフラグ・評価を変更できない
    foreach key in array array[
      'exchange_request', 'guest_agreed', 'guest_cancel_agreed', 'guest_review'
    ]
    loop
      if public.agreement_value_changed(old_ag, new_ag, key) then
        raise exception 'この項目は招待される側のみ変更できます';
      end if;
    end loop;
    if new.guest_completed is distinct from old.guest_completed then
      raise exception 'この項目は招待される側のみ変更できます';
    end if;
  elsif actor = old.guest_id then
    -- 招待される側は集合場所・時間、キャンセル連絡ルールと、
    -- 相手(host)のフラグ・評価を変更できない
    foreach key in array array[
      'meetup_place_time', 'cancel_policy',
      'host_agreed', 'host_cancel_agreed', 'host_review'
    ]
    loop
      if public.agreement_value_changed(old_ag, new_ag, key) then
        raise exception 'この項目は招待する側のみ変更できます';
      end if;
    end loop;
    if new.host_completed is distinct from old.host_completed then
      raise exception 'この項目は招待する側のみ変更できます';
    end if;
  else
    raise exception 'マッチの当事者以外は更新できません';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_matches_agreement_permissions on public.matches;
create trigger trg_matches_agreement_permissions
  before update on public.matches
  for each row
  execute function public.enforce_agreement_permissions();
