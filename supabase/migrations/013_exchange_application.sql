-- ==========================================
-- 交換申請（自分の募集を提示して申請し、双方合意で両側にマッチ成立）
--
-- matches.exchange_post_id … 交換申請で提示された、申請者（guest）側の募集。
--   恩返し参加（招待を受ける）のマッチでは null。
-- 交換申請のマッチで双方が合意したら、提示募集側の逆向きマッチ
--   (post = 提示募集, host = 申請者, guest = 相手) を合意済みで自動作成する。
--   これにより合意画面・メッセージ・一斉メッセージ・評価が両側で使える。
--
-- このSQLの実行前でもアプリは壊れない。交換申請は agreement 内の記録
-- (apply_type / exchange_post_id / exchange_request) で表示され、
-- 逆向きマッチの自動成立だけがこのSQL実行後から有効になる。
-- 実行時に、SQL未実行の間に作られた交換申請は agreement から backfill する。
-- ==========================================

alter table public.matches
  add column if not exists exchange_post_id uuid references public.posts(id) on delete set null;

comment on column public.matches.exchange_post_id is '交換申請で提示された申請者側の募集。恩返し参加ではnull';

create index if not exists idx_matches_exchange_post_id
  on public.matches (exchange_post_id)
  where exchange_post_id is not null;

-- SQL未実行の間に作られた交換申請を agreement から補完する
update public.matches m
   set exchange_post_id = (m.agreement ->> 'exchange_post_id')::uuid
 where m.exchange_post_id is null
   and m.agreement ->> 'exchange_post_id' is not null
   and exists (
     select 1 from public.posts p
      where p.id = (m.agreement ->> 'exchange_post_id')::uuid
   );

-- 提示募集は申請後に差し替えられないようにする
create or replace function public.enforce_exchange_post_immutable()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- null からの補完（逆向きマッチの自動成立時）だけは許可する
  if auth.uid() is not null
     and old.exchange_post_id is not null
     and new.exchange_post_id is distinct from old.exchange_post_id then
    raise exception '交換に提示した募集は変更できません';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_matches_exchange_post_immutable on public.matches;
create trigger trg_matches_exchange_post_immutable
  before update on public.matches
  for each row
  execute function public.enforce_exchange_post_immutable();

-- 交換申請で双方が合意したら、提示募集側の逆向きマッチを合意済みで作る
create or replace function public.create_reciprocal_exchange_match()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  old_both boolean :=
    coalesce((old.agreement ->> 'host_agreed')::boolean, false)
    and coalesce((old.agreement ->> 'guest_agreed')::boolean, false);
  new_both boolean :=
    coalesce((new.agreement ->> 'host_agreed')::boolean, false)
    and coalesce((new.agreement ->> 'guest_agreed')::boolean, false);
  orig_post record;
begin
  if new.exchange_post_id is null or old_both or not new_both then
    return new;
  end if;
  if new.status not in ('agreed', 'completed') then
    return new;
  end if;

  select offer_group, event_date into orig_post
    from public.posts where id = new.post_id;

  insert into public.matches (
    post_id, host_id, guest_id, status, agreement, exchange_post_id
  ) values (
    new.exchange_post_id,
    new.guest_id,
    new.host_id,
    'agreed',
    jsonb_build_object(
      'apply_type', 'exchange',
      'exchange_post_id', new.post_id,
      'exchange_request',
        '交換希望：'
        || coalesce(to_char(orig_post.event_date, 'FMMM/FMDD') || ' ', '')
        || coalesce(orig_post.offer_group, 'ライブ招待')
        || 'に招待で来てください！',
      'payment_method', null,
      'meetup_place_time', null,
      'cancel_policy', null,
      'newbie_rule_checked', false,
      'host_saved', true,
      'guest_saved', true,
      'host_agreed', true,
      'guest_agreed', true,
      'host_cancel_agreed', false,
      'guest_cancel_agreed', false,
      'cancel_reason', null,
      'host_review', null,
      'guest_review', null,
      'counted_for_completion', false
    ),
    new.post_id
  )
  on conflict (post_id, guest_id) do update
     set status = 'agreed',
         exchange_post_id = coalesce(public.matches.exchange_post_id, excluded.exchange_post_id),
         agreement = public.matches.agreement || jsonb_build_object(
           'apply_type', 'exchange',
           'exchange_post_id', excluded.exchange_post_id,
           'host_saved', true,
           'guest_saved', true,
           'host_agreed', true,
           'guest_agreed', true
         ),
         updated_at = now()
   where public.matches.status not in ('agreed', 'completed', 'cancelled');

  return new;
end;
$$;

drop trigger if exists trg_matches_reciprocal_exchange on public.matches;
create trigger trg_matches_reciprocal_exchange
  after update on public.matches
  for each row
  execute function public.create_reciprocal_exchange_match();
