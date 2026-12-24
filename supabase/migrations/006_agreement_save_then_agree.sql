-- ==========================================
-- 合意フローを「条件・メモを保存 → 双方保存済み → 合意」に変更する
-- (005_agreement_permissions.sql のトリガーを更新)
--
-- ルール:
--   * 保存状態は agreement.host_saved / agreement.guest_saved で持つ
--     (フラグが無い既存マッチは未保存として扱う)
--   * 自分の保存フラグだけ変更可。相手の保存フラグは変更不可。
--     一度保存済みになったフラグは未保存に戻せない
--   * 合意フラグを false -> true にできるのは、双方が保存済みのときだけ。
--     保存と合意を同じ更新で行うこと(内容変更と同時の合意)も不可
--   * 内容(交換条件・精算方法・集合場所・時間・キャンセル連絡ルール・
--     新規レギュレーション確認)を変更して保存する場合は、双方の合意を
--     リセット(false)しなければならない。相手の合意フラグは
--     このリセット(true -> false、内容変更を伴う場合)のみ変更可
--   * 005 のルール(記入権限、双方合意後の変更禁止など)はそのまま維持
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
    when key in ('host_saved', 'guest_saved',
                 'host_agreed', 'guest_agreed', 'host_cancel_agreed',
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
  both_saved boolean :=
    coalesce((old_ag ->> 'host_saved')::boolean, false)
    and coalesce((old_ag ->> 'guest_saved')::boolean, false);
  content_changed boolean :=
    public.agreement_value_changed(old_ag, new_ag, 'exchange_request')
    or public.agreement_value_changed(old_ag, new_ag, 'payment_method')
    or public.agreement_value_changed(old_ag, new_ag, 'meetup_place_time')
    or public.agreement_value_changed(old_ag, new_ag, 'cancel_policy')
    or public.agreement_value_changed(old_ag, new_ag, 'newbie_rule_checked');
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

  -- 双方合意後は合意画面の項目と保存・合意フラグを変更不可
  if both_agreed then
    foreach key in array array[
      'exchange_request', 'payment_method', 'meetup_place_time',
      'cancel_policy', 'newbie_rule_checked',
      'host_saved', 'guest_saved', 'host_agreed', 'guest_agreed'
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

  -- 内容を変更して保存する場合は、古い条件への合意を残さない
  if content_changed
     and (coalesce((new_ag ->> 'host_agreed')::boolean, false)
          or coalesce((new_ag ->> 'guest_agreed')::boolean, false)) then
    raise exception '条件を変更した場合は合意がリセットされます。再度保存してから合意してください';
  end if;

  if actor = old.host_id then
    -- 招待する側は交換条件と、相手(guest)の保存・キャンセル・評価を変更できない。
    -- 相手の合意フラグは、内容変更に伴うリセット(true -> false)のみ可。
    foreach key in array array[
      'exchange_request', 'guest_saved', 'guest_cancel_agreed', 'guest_review'
    ]
    loop
      if public.agreement_value_changed(old_ag, new_ag, key) then
        raise exception 'この項目は招待される側のみ変更できます';
      end if;
    end loop;
    if public.agreement_value_changed(old_ag, new_ag, 'guest_agreed')
       and not (content_changed
                and coalesce((old_ag ->> 'guest_agreed')::boolean, false)
                and not coalesce((new_ag ->> 'guest_agreed')::boolean, false)) then
      raise exception 'この項目は招待される側のみ変更できます';
    end if;
    if coalesce((old_ag ->> 'host_saved')::boolean, false)
       and not coalesce((new_ag ->> 'host_saved')::boolean, false) then
      raise exception '保存済みの状態は戻せません';
    end if;
    -- 合意は双方保存済みのときだけ。保存と同時の合意も不可。
    if not coalesce((old_ag ->> 'host_agreed')::boolean, false)
       and coalesce((new_ag ->> 'host_agreed')::boolean, false) then
      if content_changed then
        raise exception '先に条件・メモを保存してください';
      end if;
      if not both_saved then
        raise exception '双方が条件・メモを保存してから合意できます';
      end if;
    end if;
    if new.guest_completed is distinct from old.guest_completed then
      raise exception 'この項目は招待される側のみ変更できます';
    end if;
  elsif actor = old.guest_id then
    -- 招待される側は集合場所・時間、キャンセル連絡ルールと、
    -- 相手(host)の保存・キャンセル・評価を変更できない。
    -- 相手の合意フラグは、内容変更に伴うリセット(true -> false)のみ可。
    foreach key in array array[
      'meetup_place_time', 'cancel_policy',
      'host_saved', 'host_cancel_agreed', 'host_review'
    ]
    loop
      if public.agreement_value_changed(old_ag, new_ag, key) then
        raise exception 'この項目は招待する側のみ変更できます';
      end if;
    end loop;
    if public.agreement_value_changed(old_ag, new_ag, 'host_agreed')
       and not (content_changed
                and coalesce((old_ag ->> 'host_agreed')::boolean, false)
                and not coalesce((new_ag ->> 'host_agreed')::boolean, false)) then
      raise exception 'この項目は招待する側のみ変更できます';
    end if;
    if coalesce((old_ag ->> 'guest_saved')::boolean, false)
       and not coalesce((new_ag ->> 'guest_saved')::boolean, false) then
      raise exception '保存済みの状態は戻せません';
    end if;
    if not coalesce((old_ag ->> 'guest_agreed')::boolean, false)
       and coalesce((new_ag ->> 'guest_agreed')::boolean, false) then
      if content_changed then
        raise exception '先に条件・メモを保存してください';
      end if;
      if not both_saved then
        raise exception '双方が条件・メモを保存してから合意できます';
      end if;
    end if;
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
