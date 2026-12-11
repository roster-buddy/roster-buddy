-- Hide an exact dated roster entry for one account without modifying the
-- uploaded roster, another driver's entries or the original audit history.
create table public.roster_history_hidden_entries (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  duty_date date not null,
  entry_key text not null check (length(entry_key) between 1 and 400),
  created_at timestamptz not null default now(),
  primary key (user_id, duty_date, entry_key)
);

alter table public.roster_history_hidden_entries enable row level security;

revoke all on table public.roster_history_hidden_entries from public, anon, authenticated;
grant select, insert on table public.roster_history_hidden_entries to authenticated;

create policy "Drivers read their own roster exclusions"
  on public.roster_history_hidden_entries
  for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "Drivers add their own roster exclusions"
  on public.roster_history_hidden_entries
  for insert to authenticated
  with check ((select auth.uid()) = user_id);
