-- Add the annual HPA record to the existing owner-only pay sync.
-- Its date is the start of the four-week period receiving the payment.
alter table public.pay_records
  drop constraint pay_records_item_check,
  add constraint pay_records_item_check check (
    item ~ '^(rate|slip|overtime-minutes|excluded-rest-days|hpa)\.[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  );
