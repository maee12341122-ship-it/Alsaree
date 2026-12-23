-- Idempotent cash movements for safe offline queue replay.
begin;

alter table public.cash_movements
  add column if not exists idempotency_key uuid;

create unique index if not exists cash_movements_shop_idempotency_uidx
  on public.cash_movements(shop_id, idempotency_key)
  where idempotency_key is not null;

drop function if exists public.record_cash_movement(uuid,uuid,text,text,numeric,text);

create or replace function public.record_cash_movement(
  p_shop_id uuid,
  p_session_id uuid,
  p_movement_type text,
  p_direction text,
  p_amount numeric,
  p_description text,
  p_idempotency_key uuid
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_existing public.cash_movements%rowtype;
  v_session public.cash_sessions%rowtype;
begin
  if not public.can_shop(p_shop_id,'cash.manage') then
    raise exception 'ليس لديك صلاحية إدارة حركة الصندوق';
  end if;
  if p_idempotency_key is null then
    raise exception 'مفتاح منع التكرار مطلوب';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text || ':' || p_idempotency_key::text, 0));

  select * into v_existing
  from public.cash_movements
  where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return v_existing.id; end if;

  if p_movement_type not in ('deposit_in','withdrawal_out','adjustment') then
    raise exception 'نوع حركة الصندوق غير صحيح';
  end if;
  if p_direction not in ('in','out') or p_amount is null or p_amount<=0 then
    raise exception 'قيمة الحركة أو اتجاهها غير صحيح';
  end if;
  select * into v_session
  from public.cash_sessions
  where shop_id=p_shop_id and id=p_session_id and status='open'
  for update;
  if not found then
    raise exception 'افتح وردية قبل تسجيل الحركة';
  end if;
  if p_direction='out' and v_session.expected_amount < p_amount then
    raise exception 'مبلغ السحب أكبر من الرصيد المتوقع في الصندوق';
  end if;

  insert into public.cash_movements(
    shop_id,session_id,movement_type,direction,amount,currency,description,idempotency_key
  ) values (
    p_shop_id,p_session_id,p_movement_type,p_direction,p_amount,'YER',
    nullif(trim(coalesce(p_description,'')),''),p_idempotency_key
  ) returning id into v_id;

  update public.cash_sessions
  set expected_amount=expected_amount+case when p_direction='in' then p_amount else -p_amount end
  where shop_id=p_shop_id and id=p_session_id;

  return v_id;
end;
$$;

revoke all on function public.record_cash_movement(uuid,uuid,text,text,numeric,text,uuid) from public;
grant execute on function public.record_cash_movement(uuid,uuid,text,text,numeric,text,uuid) to authenticated;
commit;
