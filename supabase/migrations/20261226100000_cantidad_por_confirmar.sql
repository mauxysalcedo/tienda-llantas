-- cantidad null = "por confirmar": la medida sale en la tienda y la disponibilidad se confirma por WhatsApp.
alter table public.medidas alter column cantidad drop not null;

alter policy "publico ve disponibles" on public.medidas using (cantidad is null or cantidad > 0);
alter policy "con sesion ve disponibles o todo si es admin" on public.medidas using (cantidad is null or cantidad > 0 or (select interno.es_admin()));

create or replace function interno.crear_pedido(p_llantas jsonb, p_entrega text, p_zip text)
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
  select count(*), count(*) filter (where m.id is not null and x.cantidad between 1 and coalesce(m.cantidad, 20))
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

create or replace function public.ajustar_cantidad(p_medida bigint, p_cambio int) returns integer
language sql security invoker set search_path = ''
as $$ update public.medidas set cantidad = greatest(0, coalesce(cantidad, 0) + p_cambio), actualizado = now() where id = p_medida returning cantidad $$;

create or replace function public.cambiar_pedido(p_pedido bigint, p_estado text) returns text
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
      update public.medidas set cantidad = cantidad - r.cantidad, actualizado = now() where id = r.medida_id and (cantidad is null or cantidad >= r.cantidad);
      if not found then raise exception 'faltan_llantas' using errcode = 'P0001', detail = r.medida; end if;
    elsif v_antes = 'confirmado' then
      update public.medidas set cantidad = cantidad + r.cantidad, actualizado = now() where id = r.medida_id;
    end if;
  end loop;
  update public.pedidos set estado = p_estado, actualizado = now() where id = p_pedido;
  return p_estado;
end $$;
