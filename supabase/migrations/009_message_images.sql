-- メッセージ画像添付（非公開バケット message-images + 署名付きURL表示）
-- パス設計: 送信者ID/UUID.拡張子
-- 一斉送信では同じパスを全員分のメッセージ行に入れるため、閲覧ポリシーは
-- 「そのパスを参照するメッセージの当事者（募集主・参加者）」で判定する。

alter table public.messages
  add column if not exists image_path text;

-- 画像のみの送信を可能にする（本文か画像のどちらかは必須）
alter table public.messages
  alter column body drop not null;

alter table public.messages
  drop constraint if exists messages_body_or_image;
alter table public.messages
  add constraint messages_body_or_image
  check (body is not null or image_path is not null);

-- image_path は送信者自身のフォルダ配下のみ許可（他人の画像パスの流用防止）
create or replace function public.enforce_message_image_path()
returns trigger
language plpgsql
as $$
begin
  if new.image_path is not null
     and split_part(new.image_path, '/', 1) <> new.sender_id::text then
    raise exception '画像パスが送信者と一致しません';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_messages_image_path on public.messages;
create trigger trg_messages_image_path
  before insert or update on public.messages
  for each row
  execute function public.enforce_message_image_path();

-- 非公開バケット（SQLで作成可能。ダッシュボード操作は不要）
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'message-images',
  'message-images',
  false,
  10485760,
  array['image/jpeg', 'image/png', 'image/webp', 'image/gif']
)
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- アップロード: ログインユーザーが自分のフォルダにのみ
drop policy if exists "message_images_insert_own" on storage.objects;
create policy "message_images_insert_own"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'message-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- 閲覧（署名付きURL取得）: 送信者本人、またはその画像を参照する
-- メッセージの当事者（募集主・参加者）。一斉送信の受信者全員が該当する。
drop policy if exists "message_images_select_participant" on storage.objects;
create policy "message_images_select_participant"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'message-images'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (
        select 1
        from public.messages m
        join public.matches mt on mt.id = m.match_id
        where m.image_path = storage.objects.name
          and (mt.host_id = auth.uid() or mt.guest_id = auth.uid())
      )
    )
  );

-- 削除: 自分のフォルダのみ（送信失敗時の後始末用）
drop policy if exists "message_images_delete_own" on storage.objects;
create policy "message_images_delete_own"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'message-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );
