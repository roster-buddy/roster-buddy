create or replace function roster_private.push_notice_detail(source text, book_on time without time zone, book_off time without time zone, turn_number text)
returns text language sql immutable set search_path to '' as $function$
 select concat_ws(' ',case source when '48_hour' then '48HR' when '7_day' then '7D' when '10_day' then '10D' else 'BASE' end,
 case when book_on is not null and book_off is not null then to_char(book_on,'HH24MI')||'–'||to_char(book_off,'HH24MI') end,
 case when upper(trim(turn_number)) in ('221','222','223','224','225','226','RR') then 'RR'
 when upper(trim(turn_number)) in ('217','218','219','220','616','617','SP','SPARE') then 'Spare'
 when upper(trim(turn_number)) in ('227','228','229','230','BRIEF') then 'Brief'
 when nullif(trim(turn_number),'') is not null then 'T'||trim(turn_number) end)
$function$;
