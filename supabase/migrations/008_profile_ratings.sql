-- ==========================================
-- アカウントごとの評価実績（良い/普通/悪い の内訳）を公開する
--
-- matches の評価 (agreement.host_review / guest_review) は
-- 当事者しか読めないため、集計だけを返す RPC を用意する。
-- 個別の評価コメントや、誰が付けたかは返さない。
--
-- 集計の定義:
--   * 「双方が評価を送信済み」のマッチだけ数える
--     (片方だけの評価は未確定として数えない)
--   * 受けた評価で数える
--     - 募集主(host) は guest_review の rating
--     - 参加者(guest) は host_review の rating
--   * rating が good / ok / bad のものだけ数える
-- ==========================================

create or replace function public.get_user_rating_summaries(user_ids uuid[])
returns table (
  user_id uuid,
  good_count bigint,
  ok_count bigint,
  bad_count bigint,
  total_count bigint
)
language sql
stable
security definer
set search_path = public
as $$
  with received as (
    -- 募集主が受けた評価（参加者が付けた guest_review）
    select m.host_id as uid,
           m.agreement -> 'guest_review' ->> 'rating' as rating
      from public.matches m
     where m.host_id = any(user_ids)
       and m.agreement -> 'host_review' ->> 'rating' in ('good', 'ok', 'bad')
       and m.agreement -> 'guest_review' ->> 'rating' in ('good', 'ok', 'bad')
    union all
    -- 参加者が受けた評価（募集主が付けた host_review）
    select m.guest_id as uid,
           m.agreement -> 'host_review' ->> 'rating' as rating
      from public.matches m
     where m.guest_id = any(user_ids)
       and m.agreement -> 'host_review' ->> 'rating' in ('good', 'ok', 'bad')
       and m.agreement -> 'guest_review' ->> 'rating' in ('good', 'ok', 'bad')
  )
  select ids.uid as user_id,
         count(r.rating) filter (where r.rating = 'good') as good_count,
         count(r.rating) filter (where r.rating = 'ok') as ok_count,
         count(r.rating) filter (where r.rating = 'bad') as bad_count,
         count(r.rating) as total_count
    from unnest(user_ids) as ids(uid)
    left join received r on r.uid = ids.uid
   group by ids.uid;
$$;

revoke all on function public.get_user_rating_summaries(uuid[]) from public;
grant execute on function public.get_user_rating_summaries(uuid[]) to anon, authenticated;
