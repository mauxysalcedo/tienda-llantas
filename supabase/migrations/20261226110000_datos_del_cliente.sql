-- El pedido guarda los datos del cliente. Solo los administradores pueden leerlos (políticas de pedidos).
alter table public.pedidos
  add column nombre text not null check (char_length(nombre) between 2 and 80),
  add column celular text not null check (celular ~ '^\+[0-9]{8,15}$'),
  add column direccion text check (char_length(direccion) between 5 and 160),
  add column ciudad text check (char_length(ciudad) between 2 and 80),
  add column region text check (region ~ '^[A-Z]{2}$'),
  add column correo text check (char_length(correo) <= 120 and correo ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  add column pago text not null check (pago in ('efectivo','transferencia')),
  add column nota text check (char_length(nota) <= 500),
  add column acepta_datos timestamptz not null,
  add constraint pedidos_direccion_si_envio check (
    (entrega = 'envio' and direccion is not null and ciudad is not null and region is not null)
    or (entrega = 'recogida' and direccion is null and ciudad is null and region is null));

drop function public.crear_pedido(jsonb, text, text);
drop function interno.crear_pedido(jsonb, text, text);

create function interno.crear_pedido(p_llantas jsonb, p_entrega text, p_datos jsonb)
returns table (numero bigint, total numeric)
language plpgsql security definer set search_path = ''
as $$
declare
  v_id bigint; v_total numeric; v_n int; v_ok int; v_envio boolean := p_entrega = 'envio';
  d jsonb := coalesce(p_datos, '{}'::jsonb);
begin
  if p_llantas is null or jsonb_typeof(p_llantas) <> 'array' or jsonb_array_length(p_llantas) not between 1 and 30 then
    raise exception 'pedido_invalido' using errcode = 'P0001';
  end if;
  if (d ->> 'acepta') is distinct from 'true' then raise exception 'falta_autorizacion' using errcode = 'P0001'; end if;
  if (select count(*) from public.pedidos p where p.creado > now() - interval '1 hour') >= 100 then
    raise exception 'demasiados_pedidos' using errcode = 'P0001';
  end if;
  select count(*), count(*) filter (where m.id is not null and x.cantidad between 1 and coalesce(m.cantidad, 20))
    into v_n, v_ok
    from jsonb_to_recordset(p_llantas) as x(id bigint, cantidad int)
    left join public.medidas m on m.id = x.id;
  if v_n <> v_ok then raise exception 'sin_existencias' using errcode = 'P0001'; end if;

  insert into public.pedidos (entrega, nombre, celular, direccion, ciudad, region, zip, correo, pago, nota, acepta_datos)
  values (p_entrega, btrim(d ->> 'nombre'), d ->> 'celular',
    case when v_envio then btrim(d ->> 'direccion') end, case when v_envio then btrim(d ->> 'ciudad') end,
    case when v_envio then d ->> 'region' end, case when v_envio then d ->> 'zip' end,
    nullif(btrim(d ->> 'correo'), ''), d ->> 'pago', nullif(btrim(d ->> 'nota'), ''), now())
  returning id into v_id;
  insert into public.pedido_llantas (pedido_id, medida_id, medida, cantidad, precio)
    select v_id, m.id, m.ancho || '/' || m.perfil || ' R' || m.rin, x.cantidad, m.precio
    from jsonb_to_recordset(p_llantas) as x(id bigint, cantidad int) join public.medidas m on m.id = x.id;
  select case when bool_and(l.precio is not null) then sum(l.precio * l.cantidad) end into v_total
    from public.pedido_llantas l where l.pedido_id = v_id;
  update public.pedidos p set total = v_total where p.id = v_id;
  return query select v_id, v_total;
end $$;
revoke all on function interno.crear_pedido(jsonb, text, jsonb) from public;
grant execute on function interno.crear_pedido(jsonb, text, jsonb) to anon, authenticated;

create function public.crear_pedido(p_llantas jsonb, p_entrega text, p_datos jsonb)
returns table (numero bigint, total numeric)
language sql security invoker set search_path = ''
as $$ select * from interno.crear_pedido(p_llantas, p_entrega, p_datos) $$;
revoke all on function public.crear_pedido(jsonb, text, jsonb) from public, anon, authenticated;
grant execute on function public.crear_pedido(jsonb, text, jsonb) to anon, authenticated;
