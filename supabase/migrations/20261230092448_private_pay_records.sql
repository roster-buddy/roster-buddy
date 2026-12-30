-- Keep attachment bytes out of normal dashboard reads. A null payload
-- is a tombstone so an older device cannot resurrect cleared overtime/rates.
create table public.pay_records (
  user_id uuid not null references auth.users(id) on delete cascade,
  item text not null check (item ~ '^(rate|slip|overtime-minutes|excluded-rest-days)\.[0-9]{4}-[0-9]{2}-[0-9]{2}$'),
  revision text not null check (revision ~ '^[0-9a-f]{32}$'),
  payload jsonb check (octet_length(payload::text) <= 16384),
  attachment text check (attachment is null or
    (item like 'slip.%' and octet_length(attachment) <= 2796204)),
  primary key (user_id, item)
);

alter table public.pay_records enable row level security;
revoke all on public.pay_records from public, anon, authenticated;
grant select, insert, update on public.pay_records to authenticated;
create policy pay_owner on public.pay_records for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy app_access_required on public.pay_records as restrictive
  for all to authenticated
  using ((select roster_private.has_approved_app_access()))
  with check ((select roster_private.has_approved_app_access()));
