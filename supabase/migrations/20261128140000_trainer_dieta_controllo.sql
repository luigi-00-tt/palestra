-- v31: invia_dieta accettava un piano senza «voci» (jsonb_typeof(null) è null e il controllo non scattava).
create or replace function public.invia_dieta(p_cliente uuid, p_dieta jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid())) then
    raise exception 'questo cliente non è collegato a te';
  end if;
  if coalesce(jsonb_typeof(p_dieta -> 'voci'), '') <> 'array' or jsonb_array_length(p_dieta -> 'voci') > 300 then
    raise exception 'piano non valido';
  end if;
  insert into public.diete_trainer (cliente_id, trainer_id, dieta) values (p_cliente, (select auth.uid()), p_dieta)
  on conflict (cliente_id) do update set trainer_id = excluded.trainer_id, dieta = excluded.dieta, aggiornata_il = now();
end $$;
