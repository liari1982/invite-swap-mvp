-- 表示名未設定ユーザーの display_name にメールアドレス由来の文字列が
-- 入らないようにする。
--
-- これまでは登録時に表示名が未入力だと、メールアドレスの @ より前が
-- display_name に自動で入っていた。そのため画面側で「メール由来らしい
-- 表示名」を隠す判定が必要になり、本人が設定した表示名まで隠れてしまう
-- ことがあった。
--
-- このマイグレーションでは:
--   1. 新規登録時、表示名が未入力なら空文字を入れる（メール由来文字列を入れない）
--   2. 既存ユーザーで「登録時に表示名を入力しておらず、display_name が
--      メールアドレスの @ より前と一致する」ものだけを空文字に戻す
--      （本人が設定・変更した表示名はそのまま残る）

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
    coalesce(nullif(trim(new.raw_user_meta_data->>'display_name'), ''), ''),
    nullif(new.raw_user_meta_data->>'x_handle', '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

update public.users u
set display_name = ''
from auth.users a
where a.id = u.id
  and nullif(trim(coalesce(a.raw_user_meta_data->>'display_name', '')), '') is null
  and u.display_name = split_part(coalesce(a.email, ''), '@', 1);

-- メールアドレスそのものが表示名に入っているものも未設定に戻す
update public.users
set display_name = ''
where display_name like '%@%';
