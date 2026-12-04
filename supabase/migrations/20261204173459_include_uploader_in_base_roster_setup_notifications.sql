CREATE OR REPLACE FUNCTION roster_private.queue_base_roster_setup_actions()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.detected_type <> 'base_roster'
     or new.base_roster_commencement is null
     or new.processing_status <> 'processed' then
    return new;
  end if;

  if auth.uid() is not null and auth.uid() <> new.user_id then
    raise exception 'Uploader required';
  end if;

  insert into public.roster_push_events (
    user_id, document_id, duty_date, kind, title, body, event_key
  )
  select
    profile.user_id,
    new.id,
    null,
    'base_roster_action',
    'New Base Roster – setup required',
    'A Base Roster starting '
      || to_char(new.base_roster_commencement, 'DD/MM/YYYY')
      || ' has been published. Open Roster Buddy to choose your starting Sunday, numbered line and mutual-swap details.',
    'base-roster-setup|' || profile.user_id::text || '|' || new.id::text
  from public.driver_profiles profile
  join public.app_access access on access.user_id = profile.user_id
    and access.status = 'approved'
  where profile.setup_completed
    and lower(trim(profile.depot)) = new.depot
    and not exists (
      select 1 from public.base_rosters activation
      where activation.user_id = profile.user_id
        and activation.document_id = new.id::text
    )
  on conflict (event_key) do nothing;

  return new;
end;
$function$
;
revoke all on function roster_private.queue_base_roster_setup_actions() from public, anon, authenticated;
