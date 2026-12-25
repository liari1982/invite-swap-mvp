-- ==========================================
-- 合意0人の募集は、申請が付いていても削除できるようにする
--
-- 背景:
-- * 交換申請で提示した募集を削除すると、matches.exchange_post_id が
--   ON DELETE SET NULL で null になり、013 の「提示募集は変更できない」
--   トリガーがその更新を止めるため、募集を削除できなかった。
-- * 受けた申請（matches.post_id 側）は cascade で消えるが、合意済みの
--   相手がいる募集まで消えてしまうため、削除前に合意有無の確認が要る。
--
-- このRPCは募集主本人だけが実行でき、1トランザクションで:
--   1. 募集と関係するマッチをロックする
--   2. 合意済み（agreed / completed、または双方合意済み）が1件でも
--      あれば例外で止める（募集も申請も消えない）
--   3. 合意前の申請・キャンセル済みの履歴（提示募集側も含む）を消す
--   4. 募集を消す
-- 相手側の一覧に募集情報のない行は残らない。
--
-- このSQLの実行前でもアプリは壊れない。申請が付いていない募集は
-- 従来通り削除でき、申請が付いた募集は「準備がまだ完了していません」
-- と案内されるだけになる。
-- ==========================================

create or replace function public.delete_post_if_no_agreed(p_post_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_author uuid;
  v_agreed integer;
  v_deleted_matches integer;
begin
  if v_uid is null then
    raise exception 'ログインしてください';
  end if;

  select author_id into v_author
    from public.posts
   where id = p_post_id
   for update;

  if not found then
    raise exception '募集が見つかりません';
  end if;

  if v_author <> v_uid then
    raise exception '自分の募集だけ削除できます';
  end if;

  -- 関係するマッチ（受けた申請・提示した交換申請・旧形式の
  -- agreement 内記録）をロックしてから合意有無を見る。
  -- 合意操作と競合しても、どちらか一方だけが成立する。
  perform 1
    from public.matches
   where post_id = p_post_id
      or exchange_post_id = p_post_id
      or agreement ->> 'exchange_post_id' = p_post_id::text
   for update;

  select count(*) into v_agreed
    from public.matches
   where (post_id = p_post_id
       or exchange_post_id = p_post_id
       or agreement ->> 'exchange_post_id' = p_post_id::text)
     and (
       status in ('agreed', 'completed')
       or (
         status <> 'cancelled'
         and coalesce((agreement ->> 'host_agreed')::boolean, false)
         and coalesce((agreement ->> 'guest_agreed')::boolean, false)
       )
     );

  if v_agreed > 0 then
    raise exception '合意済みの相手がいるため削除できません';
  end if;

  delete from public.matches
   where post_id = p_post_id
      or exchange_post_id = p_post_id
      or agreement ->> 'exchange_post_id' = p_post_id::text;
  get diagnostics v_deleted_matches = row_count;

  delete from public.posts
   where id = p_post_id
     and author_id = v_uid;

  return jsonb_build_object(
    'deleted_post_id', p_post_id,
    'deleted_matches', v_deleted_matches
  );
end;
$$;

revoke all on function public.delete_post_if_no_agreed(uuid) from public;
revoke all on function public.delete_post_if_no_agreed(uuid) from anon;
grant execute on function public.delete_post_if_no_agreed(uuid) to authenticated;
