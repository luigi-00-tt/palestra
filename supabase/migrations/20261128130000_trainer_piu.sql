-- v31 (Luigi, 28/11: Beatrice fa da trainer al suo ragazzo): il trainer vede lo storico delle schede mandate, scrive
-- messaggi al cliente (e il cliente a lui), gli manda anche il piano alimentare e può scollegarlo.
-- Come nella migrazione del 19/11: nessuna tabella si legge o si scrive dal telefono, solo funzioni che controllano
-- il legame trainer-cliente.

-- ------------------------------------------------------- storico delle schede
create table public.schede_trainer_storia (
  id bigint generated always as identity primary key,
  cliente_id uuid not null references public.profili (id) on delete cascade,
  trainer_id uuid not null references public.profili (id) on delete cascade,
  scheda jsonb not null check (jsonb_typeof(scheda) = 'object' and octet_length(scheda::text) < 500000),
  inviata_il timestamptz not null default now()
);
create index schede_trainer_storia_cliente on public.schede_trainer_storia (cliente_id, inviata_il desc);
alter table public.schede_trainer_storia enable row level security;
revoke all on public.schede_trainer_storia from anon, authenticated;

-- invia_scheda ora tiene anche lo storico (le ultime 20 per cliente)
create or replace function public.invia_scheda(p_cliente uuid, p_scheda jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
begin
  if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io) then
    raise exception 'questo cliente non è collegato a te';
  end if;
  insert into public.schede_trainer (cliente_id, trainer_id, scheda) values (p_cliente, io, p_scheda)
  on conflict (cliente_id) do update set trainer_id = excluded.trainer_id, scheda = excluded.scheda, aggiornata_il = now();
  insert into public.schede_trainer_storia (cliente_id, trainer_id, scheda) values (p_cliente, io, p_scheda);
  delete from public.schede_trainer_storia where cliente_id = p_cliente and id not in (
    select id from public.schede_trainer_storia where cliente_id = p_cliente order by inviata_il desc limit 20);
end $$;

create function public.storia_schede(p_cliente uuid)
returns table (id bigint, scheda jsonb, inviata_il timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid())) then
    raise exception 'questo cliente non è collegato a te';
  end if;
  return query select s.id, s.scheda, s.inviata_il from public.schede_trainer_storia s
    where s.cliente_id = p_cliente and s.trainer_id = (select auth.uid()) order by s.inviata_il desc limit 20;
end $$;
revoke execute on function public.storia_schede(uuid) from public, anon;
grant execute on function public.storia_schede(uuid) to authenticated;

-- ------------------------------------------------------- piano alimentare dal trainer
create table public.diete_trainer (
  cliente_id uuid primary key references public.trainer_clienti (cliente_id) on delete cascade,
  trainer_id uuid not null references public.profili (id) on delete cascade,
  dieta jsonb not null check (jsonb_typeof(dieta) = 'object' and octet_length(dieta::text) < 200000),
  aggiornata_il timestamptz not null default now()
);
alter table public.diete_trainer enable row level security;
revoke all on public.diete_trainer from anon, authenticated;

create function public.invia_dieta(p_cliente uuid, p_dieta jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid())) then
    raise exception 'questo cliente non è collegato a te';
  end if;
  if jsonb_typeof(p_dieta -> 'voci') <> 'array' or jsonb_array_length(p_dieta -> 'voci') > 300 then
    raise exception 'piano non valido';
  end if;
  insert into public.diete_trainer (cliente_id, trainer_id, dieta) values (p_cliente, (select auth.uid()), p_dieta)
  on conflict (cliente_id) do update set trainer_id = excluded.trainer_id, dieta = excluded.dieta, aggiornata_il = now();
end $$;
revoke execute on function public.invia_dieta(uuid, jsonb) from public, anon;
grant execute on function public.invia_dieta(uuid, jsonb) to authenticated;

create function public.dieta_dal_trainer() returns table (dieta jsonb, aggiornata_il timestamptz, trainer text)
language sql stable security definer set search_path = '' as $$
  select d.dieta, d.aggiornata_il, p.username
  from public.diete_trainer d join public.trainer_clienti c on c.cliente_id = d.cliente_id and c.trainer_id = d.trainer_id
  join public.profili p on p.id = d.trainer_id
  where d.cliente_id = (select auth.uid())
$$;
revoke execute on function public.dieta_dal_trainer() from public, anon;
grant execute on function public.dieta_dal_trainer() to authenticated;

-- ------------------------------------------------------- messaggi trainer ↔ cliente
create table public.messaggi_trainer (
  id bigint generated always as identity primary key,
  cliente_id uuid not null references public.trainer_clienti (cliente_id) on delete cascade,
  -- con un trainer nuovo la conversazione riparte: ognuno vede solo la sua
  trainer_id uuid not null references public.profili (id) on delete cascade,
  dal_trainer boolean not null,
  testo text not null check (char_length(testo) between 1 and 1000),
  creato_il timestamptz not null default now(),
  letto boolean not null default false
);
create index messaggi_trainer_cliente on public.messaggi_trainer (cliente_id, creato_il desc);
alter table public.messaggi_trainer enable row level security;
revoke all on public.messaggi_trainer from anon, authenticated;

-- p_cliente: null se scrive il cliente (al suo trainer), l'id del cliente se scrive il trainer
create function public.manda_messaggio(p_cliente uuid, p_testo text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  t text := btrim(coalesce(p_testo, ''));
  tr uuid;
begin
  if io is null then raise exception 'non autenticato'; end if;
  if char_length(t) < 1 or char_length(t) > 1000 then raise exception 'messaggio vuoto o troppo lungo'; end if;
  if p_cliente is null then
    select trainer_id into tr from public.trainer_clienti where cliente_id = io;
    if tr is null then raise exception 'non hai un trainer'; end if;
    insert into public.messaggi_trainer (cliente_id, trainer_id, dal_trainer, testo) values (io, tr, false, t);
  else
    if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io) then
      raise exception 'questo cliente non è collegato a te';
    end if;
    insert into public.messaggi_trainer (cliente_id, trainer_id, dal_trainer, testo) values (p_cliente, io, true, t);
  end if;
end $$;
revoke execute on function public.manda_messaggio(uuid, text) from public, anon;
grant execute on function public.manda_messaggio(uuid, text) to authenticated;

-- gli ultimi 100 messaggi della conversazione; quelli dell'altro diventano letti
create function public.messaggi(p_cliente uuid)
returns table (id bigint, dal_trainer boolean, testo text, creato_il timestamptz, letto boolean)
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  c uuid;
  tr uuid;
  sono_trainer boolean;
begin
  if p_cliente is null then
    c := io; sono_trainer := false;
    select trainer_id into tr from public.trainer_clienti where cliente_id = io;
    if tr is null then raise exception 'non hai un trainer'; end if;
  else
    c := p_cliente; tr := io; sono_trainer := true;
    if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io) then
      raise exception 'questo cliente non è collegato a te';
    end if;
  end if;
  update public.messaggi_trainer m set letto = true
    where m.cliente_id = c and m.trainer_id = tr and m.dal_trainer <> sono_trainer and not m.letto;
  return query select m.id, m.dal_trainer, m.testo, m.creato_il, m.letto from public.messaggi_trainer m
    where m.cliente_id = c and m.trainer_id = tr order by m.creato_il desc limit 100;
end $$;
revoke execute on function public.messaggi(uuid) from public, anon;
grant execute on function public.messaggi(uuid) to authenticated;

-- quanti messaggi non letti (per il pallino): del trainer se chiama il cliente, dei clienti se chiama il trainer
create function public.messaggi_non_letti() returns integer
language sql stable security definer set search_path = '' as $$
  select (select count(*) from public.messaggi_trainer m join public.trainer_clienti c on c.cliente_id = m.cliente_id and c.trainer_id = m.trainer_id
          where m.cliente_id = (select auth.uid()) and m.dal_trainer and not m.letto)::integer
       + (select count(*) from public.messaggi_trainer m
          where m.trainer_id = (select auth.uid()) and not m.dal_trainer and not m.letto
            and exists (select 1 from public.trainer_clienti c where c.cliente_id = m.cliente_id and c.trainer_id = m.trainer_id))::integer
$$;
revoke execute on function public.messaggi_non_letti() from public, anon;
grant execute on function public.messaggi_non_letti() to authenticated;

-- ------------------------------------------------------- il trainer scollega un cliente
create function public.scollega_cliente(p_cliente uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid());
  if not found then raise exception 'questo cliente non è collegato a te'; end if;
end $$;
revoke execute on function public.scollega_cliente(uuid) from public, anon;
grant execute on function public.scollega_cliente(uuid) to authenticated;
