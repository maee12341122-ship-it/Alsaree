import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.57.0'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const url = Deno.env.get('SUPABASE_URL')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!url || !anonKey || !serviceRoleKey) return json({ error: 'Function secrets are not configured' }, 500)

  const authorization = request.headers.get('Authorization')
  if (!authorization) return json({ error: 'Authorization header is required' }, 401)

  const caller = createClient(url, anonKey, { global: { headers: { Authorization: authorization } } })
  const admin = createClient(url, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } })

  const { data: userData, error: userError } = await caller.auth.getUser()
  if (userError || !userData.user) return json({ error: 'Invalid session' }, 401)

  let body: { shop_id?: string; email?: string; full_name?: string; role?: string }
  try { body = await request.json() } catch { return json({ error: 'Invalid JSON body' }, 400) }
  const { shop_id, email, full_name, role } = body
  if (!shop_id || !email || !role || !['manager', 'cashier', 'inventory'].includes(role)) {
    return json({ error: 'shop_id, email and a supported role are required' }, 400)
  }

  const { data: allowed, error: permissionError } = await caller.rpc('can_shop', {
    p_shop_id: shop_id,
    p_permission: 'members.manage',
  })
  if (permissionError || allowed !== true) return json({ error: 'Only an authorized shop owner can invite users' }, 403)

  const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
    data: { full_name: full_name ?? '' },
  })
  if (inviteError || !invited.user) return json({ error: inviteError?.message ?? 'Invitation failed' }, 400)

  const { error: memberError } = await admin.from('shop_members').insert({
    shop_id,
    user_id: invited.user.id,
    role,
    invited_by: userData.user.id,
  })
  if (memberError) {
    await admin.auth.admin.deleteUser(invited.user.id)
    return json({ error: `Membership creation failed: ${memberError.message}` }, 400)
  }

  return json({ user_id: invited.user.id, email, role, invited: true }, 200)

  function json(value: unknown, status = 200) {
    return new Response(JSON.stringify(value), {
      status,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})
