-- 募集に開演時間（任意）を追加
alter table public.posts
  add column if not exists start_time time;

comment on column public.posts.start_time is '開演時間。null は未設定';
