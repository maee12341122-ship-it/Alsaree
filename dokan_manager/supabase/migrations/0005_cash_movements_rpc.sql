-- Controlled cash deposits, withdrawals and adjustments. Never grant direct ledger writes.
begin;
create or replace function public.record_cash_movement(
  p_shop_id uuid,p_session_id uuid,p_movement_type text,p_direction text,
  p_amount numeric,p_description text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.can_shop(p_shop_id,'cash.manage') then raise exception 'ليس لديك صلاحية إدارة حركة الصندوق'; end if;
  if p_movement_type not in ('deposit_in','withdrawal_out','adjustment') then raise exception 'نوع حركة الصندوق غير صحيح'; end if;
  if p_direction not in ('in','out') or p_amount is null or p_amount<=0 then raise exception 'قيمة الحركة أو اتجاهها غير صحيح'; end if;
  if not exists(select 1 from public.cash_sessions where shop_id=p_shop_id and id=p_session_id and status='open') then raise exception 'افتح وردية قبل تسجيل الحركة'; end if;
  if p_direction='out' and (select expected_amount from public.cash_sessions where shop_id=p_shop_id and id=p_session_id) < p_amount then
    raise exception 'مبلغ السحب أكبر من الرصيد المتوقع في الصندوق';
  end if;
  insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,description)
  values(p_shop_id,p_session_id,p_movement_type,p_direction,p_amount,'YER',nullif(trim(coalesce(p_description,'')),'')) returning id into v_id;
  update public.cash_sessions set expected_amount=expected_amount+case when p_direction='in' then p_amount else -p_amount end where shop_id=p_shop_id and id=p_session_id;
  return v_id;
end;
$$;
revoke all on function public.record_cash_movement(uuid,uuid,text,text,numeric,text) from public;
grant execute on function public.record_cash_movement(uuid,uuid,text,text,numeric,text) to authenticated;
commit;
