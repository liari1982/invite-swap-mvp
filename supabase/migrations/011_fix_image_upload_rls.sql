-- 画像アップロード時の "new row violates row-level security policy" 対策
-- Storageのポリシーを冪等に再適用する（009の再実行＋募集画像 post-images 分）。
-- 本番でポリシーが欠けていた／古い定義のままだった場合もこれで揃う。
-- パス設計は従来通り 送信者ID/UUID.拡張子 で、クライアントも送信直前に
-- 認証ユーザーを取り直してフォルダ名と auth.uid() を一致させるよう修正済み。

-- バケットが無ければ作る（既存の場合は設定を変えない）
insert into storage.buckets (id, name, public)
values ('message-images', 'message-images', false)
on conflict (id) do nothing;

insert into storage.buckets (id, name, public)
values ('post-images', 'post-images', true)
on conflict (id) do nothing;

-- メッセージ画像: アップロードは自分のフォルダのみ
drop policy if exists "message_images_insert_own" on storage.objects;
create policy "message_images_insert_own"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'message-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- メッセージ画像: 上書き・削除も自分のフォルダのみ（失敗時の後始末用）
drop policy if exists "message_images_update_own" on storage.objects;
create policy "message_images_update_own"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'message-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'message-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "message_images_delete_own" on storage.objects;
create policy "message_images_delete_own"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'message-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- メッセージ画像: 閲覧（署名付きURL取得）は送信者本人、または
-- その画像を参照するメッセージの当事者（募集主・参加者）のみ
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

-- 募集画像: アップロード・上書き・削除は自分のフォルダのみ
-- （閲覧は公開バケットのためポリシー不要）
drop policy if exists "post_images_insert_own" on storage.objects;
create policy "post_images_insert_own"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'post-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "post_images_update_own" on storage.objects;
create policy "post_images_update_own"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'post-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'post-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "post_images_delete_own" on storage.objects;
create policy "post_images_delete_own"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'post-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );
