-- Apply once after schema.sql. Existing courses and entries are unchanged.
begin;

-- Only replace the text the student actually reviewed. RLS still applies.
create or replace function public.replace_entry_content(
  p_entry_id integer, p_original text, p_replacement text
) returns boolean
language plpgsql security invoker set search_path = ''
as $$
begin
  update public.entries set content = p_replacement
    where id = p_entry_id and content = p_original;
  return found;
end;
$$;
revoke all on function public.replace_entry_content(integer, text, text) from public, anon;
grant execute on function public.replace_entry_content(integer, text, text) to authenticated;

-- Store a counter, never prompts or responses. One row per user across all workers.
create table if not exists public.assistant_usage (
  user_id uuid primary key references auth.users on delete cascade,
  window_start timestamptz not null,
  requests integer not null
);
alter table public.assistant_usage enable row level security;
revoke all on public.assistant_usage from public, anon, authenticated;

-- The owner may increment the caller's counter, but clients cannot reset it.
create or replace function public.take_assistant_request() returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  minute_start timestamptz := date_trunc('minute', now());
begin
  if caller is null then return false; end if;
  insert into public.assistant_usage as usage (user_id, window_start, requests)
    values (caller, minute_start, 1)
    on conflict (user_id) do update
      set window_start = minute_start,
          requests = case when usage.window_start < minute_start then 1 else usage.requests + 1 end
      where usage.window_start < minute_start or usage.requests < 5;
  return found;
end;
$$;
revoke all on function public.take_assistant_request() from public, anon;
grant execute on function public.take_assistant_request() to authenticated;

commit;
