-- ==========================================
-- 1. auth.users 作成時に public.users へ自動登録
-- ==========================================
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.users (id, display_name, x_handle)
  values (
    new.id,
    coalesce(
      nullif(new.raw_user_meta_data->>'display_name', ''),
      split_part(coalesce(new.email, 'user'), '@', 1)
    ),
    nullif(new.raw_user_meta_data->>'x_handle', '')
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ==========================================
-- 2. RLS 有効化
-- ==========================================
alter table public.users enable row level security;
alter table public.posts enable row level security;
alter table public.matches enable row level security;
alter table public.messages enable row level security;

-- ==========================================
-- 3. users ポリシー（閲覧は全員可、自分の行のみ更新可）
-- ==========================================
create policy "users_select_all"
  on public.users for select
  using (true);

create policy "users_update_own"
  on public.users for update
  using (auth.uid() = id)
  with check (auth.uid() = id);

-- ==========================================
-- 4. posts ポリシー（閲覧は全員可、作成・更新・削除は投稿者のみ）
-- ==========================================
create policy "posts_select_all"
  on public.posts for select
  using (true);

create policy "posts_insert_own"
  on public.posts for insert
  with check (auth.uid() = author_id);

create policy "posts_update_own"
  on public.posts for update
  using (auth.uid() = author_id)
  with check (auth.uid() = author_id);

create policy "posts_delete_own"
  on public.posts for delete
  using (auth.uid() = author_id);

-- ==========================================
-- 5. matches ポリシー（当事者のみ閲覧・作成・更新可）
-- ==========================================
create policy "matches_select_participant"
  on public.matches for select
  using (auth.uid() = host_id or auth.uid() = guest_id);

create policy "matches_insert_guest"
  on public.matches for insert
  with check (
    auth.uid() = guest_id
    and host_id <> guest_id
  );

create policy "matches_update_participant"
  on public.matches for update
  using (auth.uid() = host_id or auth.uid() = guest_id)
  with check (auth.uid() = host_id or auth.uid() = guest_id);

-- ==========================================
-- 6. messages ポリシー（マッチ当事者のみ閲覧・送信可）
-- ==========================================
create policy "messages_select_participant"
  on public.messages for select
  using (
    exists (
      select 1
      from public.matches m
      where m.id = messages.match_id
        and (m.host_id = auth.uid() or m.guest_id = auth.uid())
    )
  );

create policy "messages_insert_participant"
  on public.messages for insert
  with check (
    sender_id = auth.uid()
    and exists (
      select 1
      from public.matches m
      where m.id = messages.match_id
        and (m.host_id = auth.uid() or m.guest_id = auth.uid())
    )
  );
