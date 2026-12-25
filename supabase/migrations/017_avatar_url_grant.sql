-- トプ画保存時の "permission denied for table users" 対策
--
-- 016で users.avatar_url カラムを追加したが、そのカラムへの
-- SELECT / UPDATE 権限（GRANT）が付いておらず、トプ画の保存・削除が
-- 権限エラーで弾かれていた（本番で実際に発生）。
-- （RLSポリシー users_update_own は002で定義済み。権限が無いとポリシー
--   以前に permission denied になる。migrations内にGRANTの定義は無かった。）
--
-- avatar_url の閲覧は募集カード等で未ログインでも表示するため anon にも許可。
-- 更新はログイン中ユーザーのみで、自分の行だけという制限はRLSが担う。
-- ついでに既存のプロフィール項目（表示名・X ID）の権限も冪等に揃える。

grant select (id, display_name, x_handle, completed_count, avatar_url)
  on public.users to anon, authenticated;

grant update (display_name, x_handle, avatar_url)
  on public.users to authenticated;

-- 自分の行のみ更新可（002の再適用。既にあれば同じ定義で置き換わる）
drop policy if exists "users_update_own" on public.users;
create policy "users_update_own"
  on public.users for update
  using (auth.uid() = id)
  with check (auth.uid() = id);
