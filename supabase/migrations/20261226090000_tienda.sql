-- Colombia Tires: medidas, pedidos y permisos.
-- El público solo ve medidas disponibles y crea pedidos pendientes.
-- Solo los administradores ven pedidos y cambian cantidades o precios.

create schema if not exists interno;
revoke all on schema interno from public;
grant usage on schema interno to anon, authenticated;

create table interno.administradores (
  user_id uuid primary key references auth.users (id) on delete cascade,
  creado timestamptz not null default now()
);
alter table interno.administradores enable row level security;
revoke all on interno.administradores from public, anon, authenticated;

create function interno.es_admin() returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from interno.administradores a where a.user_id = (select auth.uid())) $$;
revoke all on function interno.es_admin() from public;
grant execute on function interno.es_admin() to authenticated;

create table public.medidas (
  id bigint generated always as identity primary key,
  ancho smallint not null check (ancho between 100 and 400),
  perfil smallint not null check (perfil between 20 and 95),
  rin smallint not null check (rin between 10 and 30),
  cantidad integer not null default 0 check (cantidad between 0 and 100000),
  precio numeric(8,2) check (precio > 0),
  actualizado timestamptz not null default now(),
  unique (ancho, perfil, rin)
);

create table public.pedidos (
  id bigint generated always as identity (start with 1001) primary key,
  estado text not null default 'pendiente' check (estado in ('pendiente','confirmado','cancelado')),
  entrega text not null check (entrega in ('envio','recogida')),
  zip text check (zip ~ '^[0-9]{5}$'),
  total numeric(10,2),
  creado timestamptz not null default now(),
  actualizado timestamptz not null default now(),
  check ((entrega = 'envio') = (zip is not null))
);
create index pedidos_estado_creado on public.pedidos (estado, creado desc);
create index pedidos_creado on public.pedidos (creado desc);

create table public.pedido_llantas (
  pedido_id bigint not null references public.pedidos (id) on delete cascade,
  medida_id bigint references public.medidas (id) on delete set null,
  medida text not null,
  cantidad integer not null check (cantidad > 0),
  precio numeric(8,2),
  primary key (pedido_id, medida)
);
create index pedido_llantas_medida on public.pedido_llantas (medida_id);

alter table public.medidas enable row level security;
alter table public.pedidos enable row level security;
alter table public.pedido_llantas enable row level security;
revoke all on public.medidas, public.pedidos, public.pedido_llantas from public, anon, authenticated;

grant select on public.medidas to anon, authenticated;
grant insert (ancho, perfil, rin, cantidad, precio), update (cantidad, precio, actualizado), delete on public.medidas to authenticated;
grant select, update (estado, actualizado) on public.pedidos to authenticated;
grant select on public.pedido_llantas to authenticated;

create policy "publico ve disponibles" on public.medidas for select to anon using (cantidad > 0);
create policy "con sesion ve disponibles o todo si es admin" on public.medidas for select to authenticated using (cantidad > 0 or (select interno.es_admin()));
create policy "admin agrega" on public.medidas for insert to authenticated with check ((select interno.es_admin()));
create policy "admin cambia" on public.medidas for update to authenticated using ((select interno.es_admin())) with check ((select interno.es_admin()));
create policy "admin borra" on public.medidas for delete to authenticated using ((select interno.es_admin()));
create policy "admin ve pedidos" on public.pedidos for select to authenticated using ((select interno.es_admin()));
create policy "admin cambia pedidos" on public.pedidos for update to authenticated using ((select interno.es_admin())) with check ((select interno.es_admin()));
create policy "admin ve llantas de pedidos" on public.pedido_llantas for select to authenticated using ((select interno.es_admin()));

-- Crear pedido. El precio y la medida salen de la base, nunca de lo que mande el navegador.
-- Usa security definer porque el público no puede escribir ni leer pedidos directamente.
create function interno.crear_pedido(p_llantas jsonb, p_entrega text, p_zip text)
returns table (numero bigint, total numeric)
language plpgsql security definer set search_path = ''
as $$
declare v_id bigint; v_total numeric; v_n int; v_ok int;
begin
  if p_llantas is null or jsonb_typeof(p_llantas) <> 'array' or jsonb_array_length(p_llantas) not between 1 and 30 then
    raise exception 'pedido_invalido' using errcode = 'P0001';
  end if;
  if (select count(*) from public.pedidos p where p.creado > now() - interval '1 hour') >= 100 then
    raise exception 'demasiados_pedidos' using errcode = 'P0001';
  end if;
  select count(*), count(*) filter (where m.id is not null and x.cantidad between 1 and m.cantidad)
    into v_n, v_ok
    from jsonb_to_recordset(p_llantas) as x(id bigint, cantidad int)
    left join public.medidas m on m.id = x.id;
  if v_n <> v_ok then raise exception 'sin_existencias' using errcode = 'P0001'; end if;

  insert into public.pedidos (entrega, zip) values (p_entrega, case when p_entrega = 'envio' then p_zip end) returning id into v_id;
  insert into public.pedido_llantas (pedido_id, medida_id, medida, cantidad, precio)
    select v_id, m.id, m.ancho || '/' || m.perfil || ' R' || m.rin, x.cantidad, m.precio
    from jsonb_to_recordset(p_llantas) as x(id bigint, cantidad int) join public.medidas m on m.id = x.id;
  select case when bool_and(l.precio is not null) then sum(l.precio * l.cantidad) end into v_total
    from public.pedido_llantas l where l.pedido_id = v_id;
  update public.pedidos p set total = v_total where p.id = v_id;
  return query select v_id, v_total;
end $$;
revoke all on function interno.crear_pedido(jsonb, text, text) from public;
grant execute on function interno.crear_pedido(jsonb, text, text) to anon, authenticated;

create function public.crear_pedido(p_llantas jsonb, p_entrega text, p_zip text default null)
returns table (numero bigint, total numeric)
language sql security invoker set search_path = ''
as $$ select * from interno.crear_pedido(p_llantas, p_entrega, p_zip) $$;

-- Sumar o restar llantas sin pisar el cambio de otra persona.
create function public.ajustar_cantidad(p_medida bigint, p_cambio int) returns integer
language sql security invoker set search_path = ''
as $$ update public.medidas set cantidad = greatest(0, cantidad + p_cambio), actualizado = now() where id = p_medida returning cantidad $$;

-- Confirmar resta las llantas; cancelar un pedido ya confirmado las devuelve.
create function public.cambiar_pedido(p_pedido bigint, p_estado text) returns text
language plpgsql security invoker set search_path = ''
as $$
declare v_antes text; r record;
begin
  if p_estado not in ('confirmado','cancelado') then raise exception 'estado_invalido' using errcode = 'P0001'; end if;
  select estado into v_antes from public.pedidos where id = p_pedido for update;
  if not found then raise exception 'pedido_no_encontrado' using errcode = 'P0001'; end if;
  if v_antes = p_estado then return v_antes; end if;
  if v_antes = 'cancelado' then raise exception 'pedido_cancelado' using errcode = 'P0001'; end if;
  for r in select l.medida_id, l.medida, l.cantidad from public.pedido_llantas l where l.pedido_id = p_pedido order by l.medida_id loop
    if p_estado = 'confirmado' then
      update public.medidas set cantidad = cantidad - r.cantidad, actualizado = now() where id = r.medida_id and cantidad >= r.cantidad;
      if not found then raise exception 'faltan_llantas' using errcode = 'P0001', detail = r.medida; end if;
    elsif v_antes = 'confirmado' then
      update public.medidas set cantidad = cantidad + r.cantidad, actualizado = now() where id = r.medida_id;
    end if;
  end loop;
  update public.pedidos set estado = p_estado, actualizado = now() where id = p_pedido;
  return p_estado;
end $$;

create function public.soy_admin() returns boolean
language sql stable security invoker set search_path = ''
as $$ select interno.es_admin() $$;

revoke all on function public.crear_pedido(jsonb, text, text), public.ajustar_cantidad(bigint, int), public.cambiar_pedido(bigint, text), public.soy_admin() from public, anon, authenticated;
grant execute on function public.crear_pedido(jsonb, text, text) to anon, authenticated;
grant execute on function public.ajustar_cantidad(bigint, int), public.cambiar_pedido(bigint, text), public.soy_admin() to authenticated;
