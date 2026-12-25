-- アカウントのトプ画（プロフィール画像）
--
-- users.avatar_url に公開URLを入れる。画像本体は既存の公開バケット
-- post-images の自分のフォルダ（ユーザーID/avatar-*.jpg）に保存するので、
-- Storage側の追加設定は不要（011のポリシーで自分のフォルダのみ
-- アップロード・削除可、閲覧は公開バケットのため誰でも可）。
-- users の更新は既存ポリシー users_update_own で自分の行のみ。
--
-- このSQLを実行する前でもアプリは壊れない（avatar_url取得に失敗したら
-- 従来の項目だけで表示し、トプ画設定は「準備がまだ完了していません」と案内する）。

alter table public.users
  add column if not exists avatar_url text;
