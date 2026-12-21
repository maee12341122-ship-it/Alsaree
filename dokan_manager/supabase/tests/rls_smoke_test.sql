-- Run only in a disposable local Supabase project after replacing fixture UUIDs.
-- Expected: queries cannot see shop B rows for a member of shop A, and a default
-- cashier cannot read product_costs. The commented INSERT must raise a permission error.

begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;

select count(*) as rows_from_other_shop
from public.products
where shop_id='10000000-0000-0000-0000-000000000002';
-- Expected: 0.

select count(*) as visible_cost_rows from public.product_costs;
-- Expected: 0 for a default cashier account.

-- Expected to fail: inventory tables are writable only through checked RPCs.
-- insert into public.inventory_balances(shop_id,product_id,on_hand)
-- values ('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001',999);

rollback;
