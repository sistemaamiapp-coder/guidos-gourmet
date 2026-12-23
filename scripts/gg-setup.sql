-- ============================================================
-- Guido's Gourmet — banco online (Supabase)
-- Como aplicar: Supabase > SQL Editor > New query > colar > Run
-- Pode executar mais de uma vez sem apagar dados existentes.
-- ============================================================

create table if not exists public.gg_private (
  id int primary key default 1 check (id = 1),
  admin_pin text not null default '1234',
  updated_at timestamptz not null default now()
);
insert into public.gg_private (id, admin_pin) values (1, '1234')
  on conflict (id) do nothing;

alter table public.gg_private add column if not exists site_disabled boolean not null default false;
alter table public.gg_private add column if not exists admin_email text;
alter table public.gg_private drop column if exists control_key;

-- E-mail da conta de autenticação autorizada a desligar/religar o site
update public.gg_private set admin_email = 'sistemaamiapp@gmail.com'
  where id = 1 and admin_email is null;

create table if not exists public.gg_settings (
  id int primary key default 1 check (id = 1),
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.gg_categories (
  id text primary key,
  name text not null,
  icon text not null default 'cake',
  sort int not null default 0
);

create table if not exists public.gg_products (
  id text primary key,
  sort int not null default 0,
  data jsonb not null
);

create table if not exists public.gg_coupons (
  id text primary key,
  sort int not null default 0,
  data jsonb not null
);

create sequence if not exists public.gg_order_seq start with 1043;

create table if not exists public.gg_orders (
  id text primary key,
  code int not null default nextval('public.gg_order_seq'::regclass),
  status text not null default 'novo',
  created_at timestamptz not null default now(),
  data jsonb not null default '{}'::jsonb
);

create table if not exists public.gg_reviews (
  id text primary key,
  order_id text,
  approved boolean not null default true,
  created_at timestamptz not null default now(),
  data jsonb not null default '{}'::jsonb
);

alter table public.gg_private enable row level security;
alter table public.gg_settings enable row level security;
alter table public.gg_categories enable row level security;
alter table public.gg_products enable row level security;
alter table public.gg_coupons enable row level security;
alter table public.gg_orders enable row level security;
alter table public.gg_reviews enable row level security;

revoke all on public.gg_private, public.gg_settings, public.gg_categories,
  public.gg_products, public.gg_coupons, public.gg_orders, public.gg_reviews
  from anon, authenticated, public;

-- ---------- funções internas ----------
create or replace function public.gg_check_pin(p_pin text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from gg_private where id = 1 and admin_pin = p_pin)
$$;

create or replace function public.gg_is_disabled()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select site_disabled from gg_private where id = 1), false)
$$;

-- Troca o estado do site usando a sessão de administrador (devolve true se o site ficou ativo)
drop function if exists public.gg_toggle_site(text, boolean);
create or replace function public.gg_toggle_site(p_disabled boolean)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_email text := auth.jwt() ->> 'email';
begin
  if v_email is null then raise exception 'nao_autenticado'; end if;
  if v_email is distinct from (select admin_email from gg_private where id = 1) then
    raise exception 'sem_permissao';
  end if;
  update gg_private set site_disabled = coalesce(p_disabled, false), updated_at = now() where id = 1;
  return not coalesce(p_disabled, false);
end $$;

-- Catálogo público (sem dados privados)
create or replace function public.gg_public_catalog()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when gg_is_disabled() then jsonb_build_object('disabled', true)
  else jsonb_build_object(
    'settings', coalesce((select data from gg_settings where id = 1), '{}'::jsonb),
    'categories', coalesce((
      select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'icon', icon) order by sort)
      from gg_categories
    ), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(data order by sort) from gg_products), '[]'::jsonb),
    'coupons', coalesce((
      select jsonb_agg(data order by sort) from gg_coupons
      where coalesce((data->>'active')::boolean, false)
    ), '[]'::jsonb),
    'reviews', coalesce((
      select jsonb_agg(r.data order by r.created_at desc)
      from (select data, created_at from gg_reviews where approved order by created_at desc limit 60) r
    ), '[]'::jsonb)
  ) end
$$;

-- Login do administrador (verifica o PIN no servidor)
create or replace function public.gg_admin_check(p_pin text)
returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  return gg_check_pin(p_pin);
end $$;

-- Pedidos e avaliações completos para o painel
create or replace function public.gg_admin_data(p_pin text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  return jsonb_build_object(
    'orders', coalesce((
      select jsonb_agg(o.data || jsonb_build_object(
        'id', o.id, 'code', o.code, 'status', o.status, 'createdAt', o.created_at
      ) order by o.created_at desc)
      from gg_orders o
    ), '[]'::jsonb),
    'reviews', coalesce((
      select jsonb_agg(r.data || jsonb_build_object('id', r.id, 'approved', r.approved) order by r.created_at desc)
      from gg_reviews r
    ), '[]'::jsonb)
  );
end $$;

-- Criação de pedido pelo cliente
create or replace function public.gg_create_order(payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_id text;
  v_code int;
  v_now timestamptz := now();
  v_items jsonb := coalesce(payload->'items', '[]'::jsonb);
  v_status text;
  v_created timestamptz;
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if jsonb_typeof(payload) <> 'object' then raise exception 'pedido_invalido'; end if;
  if jsonb_array_length(v_items) < 1 or jsonb_array_length(v_items) > 60 then raise exception 'itens_invalidos'; end if;
  if coalesce(length(payload->'customer'->>'name'), 0) < 2 then raise exception 'cliente_invalido'; end if;
  if coalesce((payload->>'total')::numeric, 0) <= 0 then raise exception 'total_invalido'; end if;

  v_id := coalesce(nullif(payload->>'id', ''), 'o-' || encode(gen_random_bytes(8), 'hex'));
  v_code := nextval('public.gg_order_seq');

  insert into gg_orders (id, code, status, created_at, data)
  values (
    v_id, v_code, 'novo', v_now,
    (payload - 'status' - 'code')
      || jsonb_build_object(
        'statusHistory', jsonb_build_array(jsonb_build_object('status', 'novo', 'at', v_now)),
        'rated', false
      )
  )
  on conflict (id) do nothing;

  if not found then
    select code, status, created_at into v_code, v_status, v_created
    from gg_orders where id = v_id;
    return jsonb_build_object('id', v_id, 'code', v_code, 'status', v_status, 'createdAt', v_created);
  end if;

  return jsonb_build_object('id', v_id, 'code', v_code, 'status', 'novo', 'createdAt', v_now);
end $$;

-- Acompanhamento do pedido pelo cliente
create or replace function public.gg_order_track(p_id text)
returns jsonb language sql stable security definer set search_path = public as $$
  select o.data || jsonb_build_object('id', o.id, 'code', o.code, 'status', o.status, 'createdAt', o.created_at)
  from gg_orders o where o.id = p_id
$$;

-- Registra uso do cupom
create or replace function public.gg_coupon_used(p_code text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  update gg_coupons
  set data = jsonb_set(data, '{uses}', to_jsonb(coalesce((data->>'uses')::int, 0) + 1))
  where upper(data->>'code') = upper(p_code);
end $$;

-- Avaliação enviada pelo cliente
create or replace function public.gg_rate_order(p_order_id text, p_review jsonb)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare
  v_data jsonb;
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  select data into v_data from gg_orders where id = p_order_id for update;
  if v_data is null then raise exception 'pedido_nao_encontrado'; end if;
  if coalesce((v_data->>'rated')::boolean, false) then raise exception 'ja_avaliado'; end if;

  insert into gg_reviews (id, order_id, approved, created_at, data)
  values (
    coalesce(nullif(p_review->>'id', ''), 'r-' || encode(gen_random_bytes(6), 'hex')),
    p_order_id, true, now(), p_review
  );

  update gg_orders set data = data || '{"rated": true}'::jsonb where id = p_order_id;
end $$;

-- Salva cardápio, cupons e configurações (somente administrador)
create or replace function public.gg_admin_save_catalog(
  p_pin text, p_categories jsonb, p_products jsonb, p_coupons jsonb, p_settings jsonb
)
returns void language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  if jsonb_typeof(p_categories) <> 'array' or jsonb_typeof(p_products) <> 'array'
     or jsonb_typeof(p_coupons) <> 'array' then
    raise exception 'dados_invalidos';
  end if;
  if jsonb_array_length(p_products) > 500 then raise exception 'muitos_produtos'; end if;

  delete from gg_categories where true;
  insert into gg_categories (id, name, icon, sort)
  select coalesce(e->>'id', ''), coalesce(e->>'name', ''), coalesce(nullif(e->>'icon', ''), 'cake'), (ord - 1)::int
  from jsonb_array_elements(p_categories) with ordinality as t(e, ord)
  where coalesce(e->>'id', '') <> '';

  delete from gg_products where true;
  insert into gg_products (id, sort, data)
  select e->>'id', (ord - 1)::int, e
  from jsonb_array_elements(p_products) with ordinality as t(e, ord)
  where coalesce(e->>'id', '') <> '';

  delete from gg_coupons where true;
  insert into gg_coupons (id, sort, data)
  select e->>'id', (ord - 1)::int, e
  from jsonb_array_elements(p_coupons) with ordinality as t(e, ord)
  where coalesce(e->>'id', '') <> '';

  insert into gg_settings (id, data, updated_at)
  values (1, coalesce(p_settings, '{}'::jsonb) - 'adminPin', now())
  on conflict (id) do update set data = excluded.data, updated_at = now();
end $$;

-- Mudança de status de um pedido
create or replace function public.gg_admin_set_status(p_pin text, p_id text, p_status text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  if p_status not in ('novo', 'preparo', 'pronto', 'entrega', 'concluido', 'cancelado') then
    raise exception 'status_invalido';
  end if;
  update gg_orders
  set status = p_status,
      data = data || jsonb_build_object(
        'statusHistory',
        coalesce(data->'statusHistory', '[]'::jsonb)
          || jsonb_build_array(jsonb_build_object('status', p_status, 'at', now()))
      )
  where id = p_id;
end $$;

-- Exclusão de avaliação
create or replace function public.gg_admin_delete_review(p_pin text, p_id text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  delete from gg_reviews where id = p_id;
end $$;

-- Exclusão de pedido (manutenção)
create or replace function public.gg_admin_delete_order(p_pin text, p_id text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  delete from gg_orders where id = p_id;
end $$;

-- Troca do PIN do administrador
create or replace function public.gg_admin_change_pin(p_pin text, p_new text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  if p_new is null or length(btrim(p_new)) < 4 or length(p_new) > 64 then raise exception 'pin_formato'; end if;
  update gg_private set admin_pin = btrim(p_new), updated_at = now() where id = 1;
end $$;

-- ---------- permissões ----------
revoke all on function public.gg_check_pin(text) from public, anon, authenticated;
revoke all on function public.gg_is_disabled() from public, anon, authenticated;

revoke all on function public.gg_toggle_site(boolean) from public, anon;
grant execute on function public.gg_toggle_site(boolean) to authenticated;

revoke all on function public.gg_public_catalog() from public;
grant execute on function public.gg_public_catalog() to anon;

revoke all on function public.gg_admin_check(text) from public;
grant execute on function public.gg_admin_check(text) to anon;

revoke all on function public.gg_admin_data(text) from public;
grant execute on function public.gg_admin_data(text) to anon;

revoke all on function public.gg_create_order(jsonb) from public;
grant execute on function public.gg_create_order(jsonb) to anon;

revoke all on function public.gg_order_track(text) from public;
grant execute on function public.gg_order_track(text) to anon;

revoke all on function public.gg_coupon_used(text) from public;
grant execute on function public.gg_coupon_used(text) to anon;

revoke all on function public.gg_rate_order(text, jsonb) from public;
grant execute on function public.gg_rate_order(text, jsonb) to anon;

revoke all on function public.gg_admin_save_catalog(text, jsonb, jsonb, jsonb, jsonb) from public;
grant execute on function public.gg_admin_save_catalog(text, jsonb, jsonb, jsonb, jsonb) to anon;

revoke all on function public.gg_admin_set_status(text, text, text) from public;
grant execute on function public.gg_admin_set_status(text, text, text) to anon;

revoke all on function public.gg_admin_delete_review(text, text) from public;
grant execute on function public.gg_admin_delete_review(text, text) to anon;

revoke all on function public.gg_admin_delete_order(text, text) from public;
grant execute on function public.gg_admin_delete_order(text, text) to anon;

revoke all on function public.gg_admin_change_pin(text, text) from public;
grant execute on function public.gg_admin_change_pin(text, text) to anon;

-- ---------- mídias (Reels) ----------
create table if not exists public.gg_media_store (
  id int primary key default 1 check (id = 1),
  items jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.gg_media_store enable row level security;

revoke all on public.gg_media_store from anon, authenticated, public;

insert into public.gg_media_store (id, items) values (1, '[]'::jsonb)
  on conflict (id) do nothing;

-- Bucket dos arquivos enviados pelo painel. O envio fica aberto à chave pública
-- (limitada por tipo e tamanho); a exclusão usa a Storage API, restrita à pasta guidos/.
do $$
begin
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('gg-media', 'gg-media', true, 20971520,
          array['video/mp4', 'video/webm', 'image/jpeg', 'image/png', 'image/webp'])
  on conflict (id) do nothing;
exception when undefined_column then
  insert into storage.buckets (id, name, public) values ('gg-media', 'gg-media', true)
  on conflict (id) do nothing;
end $$;

drop policy if exists "gg-media leitura" on storage.objects;
create policy "gg-media leitura" on storage.objects
  for select to anon, authenticated using (bucket_id = 'gg-media');

drop policy if exists "gg-media envio" on storage.objects;
create policy "gg-media envio" on storage.objects
  for insert to anon with check (bucket_id = 'gg-media');

-- Exclusão de arquivos pelo painel, via Storage API, só na pasta da loja
drop policy if exists "gg-media exclusao" on storage.objects;
create policy "gg-media exclusao" on storage.objects
  for delete to anon using (bucket_id = 'gg-media' and name like 'guidos/%');

-- Catálogo público, agora com a lista de mídias
create or replace function public.gg_public_catalog()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when gg_is_disabled() then jsonb_build_object('disabled', true)
  else jsonb_build_object(
    'settings', coalesce((select data from gg_settings where id = 1), '{}'::jsonb),
    'categories', coalesce((
      select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'icon', icon) order by sort)
      from gg_categories
    ), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(data order by sort) from gg_products), '[]'::jsonb),
    'coupons', coalesce((
      select jsonb_agg(data order by sort) from gg_coupons
      where coalesce((data->>'active')::boolean, false)
    ), '[]'::jsonb),
    'reviews', coalesce((
      select jsonb_agg(r.data order by r.created_at desc)
      from (select data, created_at from gg_reviews where approved order by created_at desc limit 60) r
    ), '[]'::jsonb),
    'media', coalesce((select items from gg_media_store where id = 1), '[]'::jsonb)
  ) end
$$;

-- Painel: pedidos, avaliações e mídias
create or replace function public.gg_admin_data(p_pin text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  return jsonb_build_object(
    'orders', coalesce((
      select jsonb_agg(o.data || jsonb_build_object(
        'id', o.id, 'code', o.code, 'status', o.status, 'createdAt', o.created_at
      ) order by o.created_at desc)
      from gg_orders o
    ), '[]'::jsonb),
    'reviews', coalesce((
      select jsonb_agg(r.data || jsonb_build_object('id', r.id, 'approved', r.approved) order by r.created_at desc)
      from gg_reviews r
    ), '[]'::jsonb),
    'media', coalesce((select items from gg_media_store where id = 1), '[]'::jsonb)
  );
end $$;

-- Grava a lista de mídias (ordem, legenda e visibilidade)
create or replace function public.gg_admin_save_media(p_pin text, p_items jsonb)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_items jsonb := coalesce(p_items, '[]'::jsonb);
  v_clean jsonb := '[]'::jsonb;
  v_item jsonb;
begin
  if gg_is_disabled() then raise exception 'site_desativado'; end if;
  if not gg_check_pin(p_pin) then raise exception 'pin_invalido'; end if;
  if jsonb_typeof(v_items) <> 'array' then raise exception 'formato_invalido'; end if;
  if jsonb_array_length(v_items) > 30 then raise exception 'limite_excedido'; end if;
  for v_item in select value from jsonb_array_elements(v_items) loop
    if jsonb_typeof(v_item) <> 'object' then raise exception 'item_invalido'; end if;
    if coalesce(v_item->>'kind', '') not in ('video', 'photo') then raise exception 'item_invalido'; end if;
    if length(coalesce(v_item->>'src', '')) < 8 or length(coalesce(v_item->>'src', '')) > 600 then
      raise exception 'item_invalido';
    end if;
    v_clean := v_clean || jsonb_build_object(
      'id', left(coalesce(v_item->>'id', ''), 40),
      'kind', v_item->>'kind',
      'src', v_item->>'src',
      'poster', left(coalesce(v_item->>'poster', ''), 600),
      'caption', left(coalesce(v_item->>'caption', ''), 90),
      'visible', coalesce((v_item->>'visible')::boolean, true),
      'addedAt', coalesce(v_item->>'addedAt',
        to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))
    );
  end loop;
  update gg_media_store set items = v_clean, updated_at = now() where id = 1;
  return true;
end $$;

-- A exclusão de arquivos passa pela Storage API (política "gg-media exclusao" acima):
-- a plataforma bloqueia DELETE direto em storage.objects (erro 42501) e mesmo
-- assim deixaria o arquivo órfão no bucket.
drop function if exists public.gg_admin_delete_media(text, text);

revoke all on function public.gg_admin_save_media(text, jsonb) from public;
grant execute on function public.gg_admin_save_media(text, jsonb) to anon;
