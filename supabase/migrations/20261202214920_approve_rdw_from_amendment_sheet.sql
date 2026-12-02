create function roster_private.approve_sheet_rdw_requests(sheet_id uuid)
returns void
language sql
set search_path = ''
as $$
  update public.shift_swaps s
     set status = 'approved'
    from public.driver_profiles p
   where s.user_id = p.user_id
     and s.status = 'pending'
     and split_part(s.notes, chr(10), 1) = 'TYPE=Rest day work request'
     and exists (
       select 1
       from (
         select d.document_id, d.duty_type, d.book_on, d.book_off, d.created_at
         from public.document_duties d
         join public.roster_documents r on r.id = d.document_id
         where d.duty_date = s.original_date
           and d.source in ('10_day', '7_day', '48_hour')
           and r.processing_status = 'processed'
           and (r.user_id = s.user_id or r.depot = lower(trim(p.depot)))
           and roster_private.pay_matches(d.payroll_number, p.payroll_number)
         order by case d.source when '48_hour' then 3 when '7_day' then 2 else 1 end desc,
           d.created_at desc, d.id desc
         limit 1
       ) amendment
       where (sheet_id is null or amendment.document_id = sheet_id)
         and amendment.created_at >= s.created_at
         and amendment.duty_type in ('working', 'training', 'medical')
         and amendment.book_on is not null
         and amendment.book_off is not null
         and amendment.book_on <> amendment.book_off
     );
$$;

create function roster_private.approve_rdw_on_processed_sheet()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform roster_private.approve_sheet_rdw_requests(new.id);
  return new;
end;
$$;

revoke all on function roster_private.approve_sheet_rdw_requests(uuid),
  roster_private.approve_rdw_on_processed_sheet() from public, anon, authenticated;

create trigger approve_rdw_on_processed_sheet
after update of processing_status on public.roster_documents
for each row when (old.processing_status is distinct from new.processing_status
  and new.processing_status = 'processed')
execute function roster_private.approve_rdw_on_processed_sheet();

select roster_private.approve_sheet_rdw_requests(null::uuid);
