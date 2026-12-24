-- Periodic financial report data for the analytics screen.
-- Dates are shop-local calendar dates; p_to_exclusive is exclusive.
begin;

create or replace function public.report_financial_series(
  p_shop_id uuid,
  p_from date,
  p_to_exclusive date,
  p_granularity text,
  p_report_currency char(3),
  p_report_fx_to_yer numeric
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_timezone text;
  v_cursor date;
  v_next date;
  v_segment_start date;
  v_segment_end date;
  v_rows jsonb := '[]'::jsonb;
  v_summary jsonb;
begin
  if not public.can_shop(p_shop_id, 'reports.profit') then
    raise exception 'ليس لديك صلاحية عرض التقارير المالية';
  end if;
  if p_from is null or p_to_exclusive is null or p_to_exclusive <= p_from then
    raise exception 'الفترة الزمنية غير صحيحة';
  end if;
  if p_granularity not in ('day', 'week', 'month', 'year') then
    raise exception 'طريقة تجميع التقرير غير صحيحة';
  end if;
  if p_report_currency not in ('YER', 'USD') or p_report_fx_to_yer is null or p_report_fx_to_yer <= 0 then
    raise exception 'عملة التقرير أو سعر الصرف غير صحيح';
  end if;

  select s.timezone into v_timezone
  from public.shops s
  where s.id = p_shop_id;
  if v_timezone is null then
    raise exception 'المحل غير موجود';
  end if;

  v_cursor := case p_granularity
    when 'day' then p_from
    when 'week' then date_trunc('week', p_from::timestamp)::date
    when 'month' then date_trunc('month', p_from::timestamp)::date
    when 'year' then date_trunc('year', p_from::timestamp)::date
  end;

  while v_cursor < p_to_exclusive loop
    v_next := case p_granularity
      when 'day' then v_cursor + 1
      when 'week' then v_cursor + 7
      when 'month' then (v_cursor + interval '1 month')::date
      when 'year' then (v_cursor + interval '1 year')::date
    end;
    v_segment_start := greatest(v_cursor, p_from);
    v_segment_end := least(v_next, p_to_exclusive);

    v_summary := public.report_financial_summary(
      p_shop_id,
      (v_segment_start::timestamp at time zone v_timezone),
      (v_segment_end::timestamp at time zone v_timezone),
      p_report_currency,
      p_report_fx_to_yer
    );

    v_rows := v_rows || jsonb_build_array(jsonb_build_object(
      'period_start', v_segment_start,
      'period_end_exclusive', v_segment_end,
      'net_sales', coalesce((v_summary ->> 'net_sales')::numeric, 0),
      'gross_profit', coalesce((v_summary ->> 'gross_profit')::numeric, 0),
      'net_profit', coalesce((v_summary ->> 'net_profit')::numeric, 0),
      'operating_expenses_paid', coalesce((v_summary ->> 'operating_expenses_paid')::numeric, 0),
      'returns', coalesce((v_summary ->> 'returns')::numeric, 0)
    ));
    v_cursor := v_next;
  end loop;

  return v_rows;
end;
$$;

revoke all on function public.report_financial_series(uuid, date, date, text, char, numeric) from public;
grant execute on function public.report_financial_series(uuid, date, date, text, char, numeric) to authenticated;

-- Date-based wrapper keeps report boundaries in the shop timezone, not the phone timezone.
create or replace function public.report_financial_summary_by_dates(
  p_shop_id uuid,
  p_from date,
  p_to_exclusive date,
  p_report_currency char(3),
  p_report_fx_to_yer numeric
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_timezone text;
begin
  if not public.can_shop(p_shop_id, 'reports.profit') then
    raise exception 'ليس لديك صلاحية عرض التقارير المالية';
  end if;
  if p_from is null or p_to_exclusive is null or p_to_exclusive <= p_from then
    raise exception 'الفترة الزمنية غير صحيحة';
  end if;
  select s.timezone into v_timezone from public.shops s where s.id = p_shop_id;
  if v_timezone is null then
    raise exception 'المحل غير موجود';
  end if;
  return public.report_financial_summary(
    p_shop_id,
    (p_from::timestamp at time zone v_timezone),
    (p_to_exclusive::timestamp at time zone v_timezone),
    p_report_currency,
    p_report_fx_to_yer
  );
end;
$$;

revoke all on function public.report_financial_summary_by_dates(uuid, date, date, char, numeric) from public;
grant execute on function public.report_financial_summary_by_dates(uuid, date, date, char, numeric) to authenticated;

commit;
