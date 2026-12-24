-- ==========================================
-- 申請取り消し（合意前に申請者が間違えた申請を取り消せるようにする）
--
-- * matches に DELETE ポリシーが無かったため、合意前（negotiating かつ
--   双方合意前）の申請だけ、申請者（guest）本人が削除できるようにする。
--   合意後・完了・キャンセル済みは削除できない（既存のキャンセル申請を使う）。
-- * このSQLの実行前でもアプリは壊れない。取り消しボタンは表示され、
--   削除できない間は status='cancelled' + agreement.withdrawn=true にして
--   申請者・募集主どちらの一覧からも隠す（再申請もできる）。
--   このSQLを実行すると、そうして残った取り消し済み行も掃除され、
--   以後は取り消しで申請そのものが消える。
-- * 取り消し済み（cancelled）からの再申請では、交換に提示する募集の
--   差し替えを許可する（013 の不変トリガーの例外）。
-- ==========================================

drop policy if exists "matches_delete_guest_before_agree" on public.matches;
create policy "matches_delete_guest_before_agree"
  on public.matches for delete
  using (
    auth.uid() = guest_id
    and status = 'negotiating'
    and not (
      coalesce((agreement ->> 'host_agreed')::boolean, false)
      and coalesce((agreement ->> 'guest_agreed')::boolean, false)
    )
  );

-- SQL未実行の間に「取り消し済み」として残った行を掃除する
-- （合意前なのでメッセージは付いていない想定。付いていても cascade で消える）
delete from public.matches
 where status = 'cancelled'
   and agreement ->> 'withdrawn' = 'true';

-- 提示募集は申請後に差し替えられない。ただし取り消し済みからの再申請
-- （old.status = 'cancelled'）のときだけ差し替えを許可する。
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
     and new.exchange_post_id is distinct from old.exchange_post_id
     and old.status <> 'cancelled' then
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
