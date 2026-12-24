-- ==========================================
-- matches 完了時に双方の completed_count を +1 するトリガー
-- ==========================================
create or replace function public.handle_match_completed()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  was_completed boolean;
  now_completed boolean;
begin
  was_completed := coalesce(old.host_completed, false) and coalesce(old.guest_completed, false);
  now_completed := coalesce(new.host_completed, false) and coalesce(new.guest_completed, false);

  if (not was_completed) and now_completed then
    new.status := 'completed';
    new.updated_at := now();

    update public.users
       set completed_count = completed_count + 1
     where id in (new.host_id, new.guest_id);
  end if;

  return new;
end;
$$;

drop trigger if exists trg_matches_completed on public.matches;
create trigger trg_matches_completed
  before update of host_completed, guest_completed on public.matches
  for each row
  execute function public.handle_match_completed();
