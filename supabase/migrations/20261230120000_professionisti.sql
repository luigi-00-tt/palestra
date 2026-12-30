-- v32 (R4, decisioni di Luigi del 30/12/2026): istruttori e nutrizionisti.
-- * Due ruoli distinti, anche insieme: istruttore = il vecchio «trainer» (chi lo è già resta tale), nutrizionista = colonna nuova.
-- * Si diventa professionista con una richiesta (titolo o numero di albo) che approva l'amministratore.
-- * La persona sceglie che cosa vede ognuno dei due: allenamenti e carichi, peso e misure, alimentazione, salute e sintomi.
--   Tutto spento all'inizio. Le foto restano solo sul telefono. Il filtro sta qui dentro (dati_cliente), non nella schermata: ciò che è spento non parte dal server.
-- * L'istruttore manda la scheda, il nutrizionista il piano; la persona dà le stelle a quello che riceve.
-- Come nelle migrazioni del 19/11 e del 28/11: RLS attiva, nessun permesso diretto sulle tabelle, si passa solo dalle funzioni.
-- I nomi delle funzioni e degli argomenti di prima restano validi: l'app non ancora aggiornata continua a funzionare.

-- ------------------------------------------------------------------ ruoli
alter table public.profili add column nutrizionista boolean not null default false;

-- p_tipo: 'istruttore' o 'nutrizionista'; l'amministratore li ha entrambi
create function public.ha_ruolo(u uuid, p_tipo text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select case p_tipo when 'istruttore' then ruolo in ('trainer', 'admin') when 'nutrizionista' then nutrizionista or ruolo = 'admin' end
                   from public.profili where id = u), false)
$$;
revoke execute on function public.ha_ruolo(uuid, text) from public, anon, authenticated;

-- --------------------------------------- consensi già dati: non si allargano da soli
-- Da qui vede_dolori porta anche condizioni, sintomi, bagno e farmaci, e vede_peso anche le misure: chi li aveva accesi aveva detto sì
-- a meno di così. Si spengono e l'app lo dice una volta (consensi_azzerati); la persona riaccende quello che vuole.
alter table public.trainer_clienti add column consensi_azzerati boolean not null default false;
update public.trainer_clienti set consensi_azzerati = true, vede_dolori = false, vede_peso = false where vede_dolori or vede_peso;

-- ------------------------------------------- un legame per ogni professionista
-- Prima una persona aveva un trainer solo (chiave = cliente_id). Ora può avere un istruttore e un nutrizionista.
alter table public.schede_trainer drop constraint schede_trainer_cliente_id_fkey;
alter table public.diete_trainer drop constraint diete_trainer_cliente_id_fkey;
alter table public.messaggi_trainer drop constraint messaggi_trainer_cliente_id_fkey;
alter table public.trainer_clienti drop constraint trainer_clienti_pkey;
alter table public.trainer_clienti
  add column tipo text not null default 'istruttore' check (tipo in ('istruttore', 'nutrizionista')),
  add primary key (cliente_id, tipo);

alter table public.schede_trainer
  add column tipo text not null default 'istruttore' check (tipo = 'istruttore'),
  add foreign key (cliente_id, tipo) references public.trainer_clienti (cliente_id, tipo) on delete cascade;
-- i piani mandati finora sono di un trainer: restano alla persona, ma da qui in poi li manda solo il nutrizionista (invia_dieta)
alter table public.diete_trainer
  add column tipo text not null default 'istruttore' check (tipo in ('istruttore', 'nutrizionista')),
  add foreign key (cliente_id, tipo) references public.trainer_clienti (cliente_id, tipo) on delete cascade;
alter table public.messaggi_trainer
  add column tipo text not null default 'istruttore' check (tipo in ('istruttore', 'nutrizionista')),
  add foreign key (cliente_id, tipo) references public.trainer_clienti (cliente_id, tipo) on delete cascade;

alter table public.codici_trainer drop constraint codici_trainer_pkey;
alter table public.codici_trainer drop constraint codici_trainer_codice_check;
alter table public.codici_trainer
  add column tipo text not null default 'istruttore' check (tipo in ('istruttore', 'nutrizionista')),
  add primary key (trainer_id, tipo),
  add constraint codici_trainer_codice_check check (codice ~ '^(PT|NU)-[0-9A-Z]{6}$');

-- -------------------------------------------- richieste di diventare professionista
create table public.richieste_professionista (
  id bigint generated always as identity primary key,
  utente_id uuid not null references public.profili (id) on delete cascade,
  tipo text not null check (tipo in ('istruttore', 'nutrizionista')),
  nome text not null check (char_length(nome) between 3 and 80),
  titolo text not null check (char_length(titolo) between 5 and 300),   -- titolo di studio o numero di albo
  stato text not null default 'attesa' check (stato in ('attesa', 'approvata', 'rifiutata')),
  motivo text not null default '' check (char_length(motivo) <= 300),
  creata_il timestamptz not null default now(),
  decisa_il timestamptz
);
create unique index richieste_professionista_una on public.richieste_professionista (utente_id, tipo) where stato = 'attesa';
alter table public.richieste_professionista enable row level security;
revoke all on public.richieste_professionista from anon, authenticated;

create function public.chiedi_ruolo(p_tipo text, p_nome text, p_titolo text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  n text := btrim(coalesce(p_nome, ''));
  t text := btrim(coalesce(p_titolo, ''));
begin
  if io is null then raise exception 'non autenticato'; end if;
  if p_tipo is null or p_tipo not in ('istruttore', 'nutrizionista') then raise exception 'ruolo non valido'; end if;
  if char_length(n) not between 3 and 80 then raise exception 'richiesta: scrivi nome e cognome'; end if;
  if char_length(t) not between 5 and 300 then raise exception 'richiesta: scrivi il titolo di studio o il numero di albo'; end if;
  if public.ha_ruolo(io, p_tipo) then raise exception 'richiesta: hai già questo ruolo'; end if;
  if exists (select 1 from public.richieste_professionista where utente_id = io and tipo = p_tipo and stato = 'attesa') then
    raise exception 'richiesta già mandata: aspetta la risposta';
  end if;
  if (select count(*) from public.richieste_professionista where utente_id = io and creata_il > now() - interval '30 days') >= 4 then
    raise exception 'richiesta: ne hai già mandate troppe in questo mese';
  end if;
  insert into public.richieste_professionista (utente_id, tipo, nome, titolo) values (io, p_tipo, n, t);
end $$;
revoke execute on function public.chiedi_ruolo(text, text, text) from public, anon;
grant execute on function public.chiedi_ruolo(text, text, text) to authenticated;

-- i propri ruoli e l'ultima richiesta per ogni tipo
create function public.mio_stato_professionista() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('ruolo', p.ruolo, 'nutrizionista', p.nutrizionista, 'richieste', coalesce((
    select jsonb_agg(to_jsonb(r)) from (
      select distinct on (q.tipo) q.tipo, q.stato, q.motivo, q.creata_il from public.richieste_professionista q
      where q.utente_id = p.id order by q.tipo, q.creata_il desc) r), '[]'::jsonb))
  from public.profili p where p.id = (select auth.uid())
$$;
revoke execute on function public.mio_stato_professionista() from public, anon;
grant execute on function public.mio_stato_professionista() to authenticated;

create function public.richieste_admin()
returns table (id bigint, username text, tipo text, nome text, titolo text, creata_il timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if public.ruolo_di((select auth.uid())) is distinct from 'admin' then raise exception 'solo per l''amministratore'; end if;
  return query select r.id, p.username, r.tipo, r.nome, r.titolo, r.creata_il
    from public.richieste_professionista r join public.profili p on p.id = r.utente_id
    where r.stato = 'attesa' order by r.creata_il limit 100;
end $$;
revoke execute on function public.richieste_admin() from public, anon;
grant execute on function public.richieste_admin() to authenticated;

-- ------------------------------------------------------- amministratore: i ruoli
drop function public.imposta_ruolo(uuid, text);
-- p_nutrizionista: null = lascia com'è
create function public.imposta_ruolo(p_utente uuid, p_ruolo text, p_nutrizionista boolean default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  -- «is distinct from»: senza accesso il ruolo è null e un semplice <> lascerebbe passare
  if public.ruolo_di((select auth.uid())) is distinct from 'admin' then raise exception 'solo l''amministratore cambia i ruoli'; end if;
  if p_ruolo is null or p_ruolo not in ('cliente', 'trainer') then raise exception 'ruolo non valido'; end if;
  if public.ruolo_di(p_utente) = 'admin' then raise exception 'l''amministratore non si cambia da qui'; end if;
  update public.profili set ruolo = p_ruolo, nutrizionista = coalesce(p_nutrizionista, nutrizionista) where id = p_utente;
  -- chi perde un ruolo perde codice e persone seguite in quel ruolo; loro tengono scheda e piano che hanno sul telefono
  if p_ruolo = 'cliente' then
    delete from public.codici_trainer where trainer_id = p_utente and tipo = 'istruttore';
    delete from public.trainer_clienti where trainer_id = p_utente and tipo = 'istruttore';
  end if;
  if p_nutrizionista = false then
    delete from public.codici_trainer where trainer_id = p_utente and tipo = 'nutrizionista';
    delete from public.trainer_clienti where trainer_id = p_utente and tipo = 'nutrizionista';
  end if;
end $$;
revoke execute on function public.imposta_ruolo(uuid, text, boolean) from public, anon;
grant execute on function public.imposta_ruolo(uuid, text, boolean) to authenticated;

create function public.decidi_richiesta(p_id bigint, p_approva boolean, p_motivo text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  r public.richieste_professionista;
begin
  if public.ruolo_di((select auth.uid())) is distinct from 'admin' then raise exception 'solo l''amministratore decide le richieste'; end if;
  update public.richieste_professionista set stato = case when p_approva is true then 'approvata' else 'rifiutata' end,
    motivo = left(btrim(coalesce(p_motivo, '')), 300), decisa_il = now()
  where id = p_id and stato = 'attesa' returning * into r;
  if r.id is null then raise exception 'richiesta non trovata o già decisa'; end if;
  if p_approva is true then
    if r.tipo = 'istruttore' then perform public.imposta_ruolo(r.utente_id, 'trainer');
    else perform public.imposta_ruolo(r.utente_id, public.ruolo_di(r.utente_id), true); end if;
  end if;
end $$;
revoke execute on function public.decidi_richiesta(bigint, boolean, text) from public, anon;
grant execute on function public.decidi_richiesta(bigint, boolean, text) to authenticated;

drop function public.utenti_admin(text);
create function public.utenti_admin(p_cerca text default '')
returns table (id uuid, username text, ruolo text, creato_il timestamptz, nutrizionista boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if public.ruolo_di((select auth.uid())) is distinct from 'admin' then raise exception 'solo per l''amministratore'; end if;
  return query
    select p.id, p.username, p.ruolo, p.creato_il, p.nutrizionista from public.profili p
    where coalesce(p_cerca, '') = '' or p.username like '%' || lower(left(p_cerca, 30)) || '%'
    order by (p.ruolo <> 'cliente' or p.nutrizionista) desc, p.username limit 200;
end $$;
revoke execute on function public.utenti_admin(text) from public, anon;
grant execute on function public.utenti_admin(text) to authenticated;

-- ------------------------------------------------------- la persona seguita
drop function public.genera_codice_trainer();
create function public.genera_codice_trainer(p_tipo text default 'istruttore') returns text
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  c text;
begin
  if not public.ha_ruolo(io, p_tipo) then raise exception 'il codice invito è solo per istruttori e nutrizionisti approvati'; end if;
  loop
    c := case p_tipo when 'nutrizionista' then 'NU-' else 'PT-' end
      || upper(substr(translate(encode(extensions.gen_random_bytes(8), 'base64'), '+/=OIl01', ''), 1, 6));
    exit when c ~ '^(PT|NU)-[0-9A-Z]{6}$' and not exists (select 1 from public.codici_trainer where codice = c);
  end loop;
  insert into public.codici_trainer (trainer_id, tipo, codice, scade_il) values (io, p_tipo, c, now() + interval '7 days')
  on conflict (trainer_id, tipo) do update set codice = excluded.codice, scade_il = excluded.scade_il;
  return c;
end $$;
revoke execute on function public.genera_codice_trainer(text) from public, anon;
grant execute on function public.genera_codice_trainer(text) to authenticated;

create or replace function public.collega_trainer(p_codice text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  c public.codici_trainer;
begin
  if io is null then raise exception 'non autenticato'; end if;
  if p_codice is null or upper(p_codice) !~ '^(PT|NU)-[0-9A-Z]{6}$' then raise exception 'codice non valido'; end if;
  select * into c from public.codici_trainer where codice = upper(p_codice) and scade_il > now();
  if c.trainer_id is null then raise exception 'codice sbagliato o scaduto: chiedine uno nuovo'; end if;
  if c.trainer_id = io then raise exception 'questo è il tuo codice: dallo alla persona che segui'; end if;
  if not public.ha_ruolo(c.trainer_id, c.tipo) then raise exception 'questo codice non vale più'; end if;
  insert into public.trainer_clienti as l (cliente_id, trainer_id, tipo) values (io, c.trainer_id, c.tipo)
  on conflict (cliente_id, tipo) do update set trainer_id = excluded.trainer_id, dal = now(),
    vede_carichi = false, vede_peso = false, vede_diario = false, vede_dolori = false, consensi_azzerati = false
    -- lo stesso codice scritto due volte non azzera le scelte già fatte
    where l.trainer_id <> excluded.trainer_id;
  return jsonb_build_object('username', (select username from public.profili where id = c.trainer_id), 'tipo', c.tipo);
end $$;

drop function public.mio_trainer();
create function public.mio_trainer()
returns table (username text, dal timestamptz, vede_carichi boolean, vede_peso boolean, vede_diario boolean, vede_dolori boolean, tipo text, consensi_azzerati boolean)
language sql stable security definer set search_path = '' as $$
  select p.username, c.dal, c.vede_carichi, c.vede_peso, c.vede_diario, c.vede_dolori, c.tipo, c.consensi_azzerati
  from public.trainer_clienti c join public.profili p on p.id = c.trainer_id
  where c.cliente_id = (select auth.uid()) order by c.tipo
$$;
revoke execute on function public.mio_trainer() from public, anon;
grant execute on function public.mio_trainer() to authenticated;

-- vede_carichi = allenamenti e carichi, vede_peso = peso e misure, vede_diario = alimentazione, vede_dolori = salute e sintomi
drop function public.imposta_consensi(boolean, boolean, boolean, boolean);
create function public.imposta_consensi(p_vede_carichi boolean, p_vede_peso boolean, p_vede_diario boolean, p_vede_dolori boolean,
                                        p_tipo text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'non autenticato'; end if;
  -- senza p_tipo chiama l'app non ancora aggiornata, che mostra solo il primo legame di mio_trainer: qui e più sotto vale quello.
  --  lì «peso» e «dolori» promettevano meno di quello che ora parte, quindi restano spenti.
  -- Non si dà errore: spegnere le altre voci deve riuscire sempre
  update public.trainer_clienti set vede_carichi = coalesce(p_vede_carichi, false), vede_diario = coalesce(p_vede_diario, false),
    vede_peso = p_tipo is not null and coalesce(p_vede_peso, false), vede_dolori = p_tipo is not null and coalesce(p_vede_dolori, false),
    consensi_azzerati = consensi_azzerati and p_tipo is null
  where cliente_id = (select auth.uid()) and tipo = coalesce(p_tipo, (select min(x.tipo) from public.trainer_clienti x where x.cliente_id = (select auth.uid())));
end $$;
revoke execute on function public.imposta_consensi(boolean, boolean, boolean, boolean, text) from public, anon;
grant execute on function public.imposta_consensi(boolean, boolean, boolean, boolean, text) to authenticated;

drop function public.scollega_trainer();
create function public.scollega_trainer(p_tipo text default null) returns void
language sql security definer set search_path = '' as $$
  delete from public.trainer_clienti where cliente_id = (select auth.uid()) and tipo = coalesce(p_tipo, (select min(x.tipo) from public.trainer_clienti x where x.cliente_id = (select auth.uid())))
$$;
revoke execute on function public.scollega_trainer(text) from public, anon;
grant execute on function public.scollega_trainer(text) to authenticated;

create or replace function public.scheda_dal_trainer() returns table (scheda jsonb, aggiornata_il timestamptz, trainer text)
language sql stable security definer set search_path = '' as $$
  select s.scheda, s.aggiornata_il, p.username
  from public.schede_trainer s join public.trainer_clienti c on c.cliente_id = s.cliente_id and c.tipo = s.tipo and c.trainer_id = s.trainer_id
  join public.profili p on p.id = s.trainer_id
  where s.cliente_id = (select auth.uid())
$$;

create or replace function public.dieta_dal_trainer() returns table (dieta jsonb, aggiornata_il timestamptz, trainer text)
language sql stable security definer set search_path = '' as $$
  select d.dieta, d.aggiornata_il, p.username
  from public.diete_trainer d join public.trainer_clienti c on c.cliente_id = d.cliente_id and c.tipo = d.tipo and c.trainer_id = d.trainer_id
  join public.profili p on p.id = d.trainer_id
  where d.cliente_id = (select auth.uid())
$$;

-- ------------------------------------------------------- il professionista
drop function public.miei_clienti();
create function public.miei_clienti()
returns table (cliente_id uuid, username text, dal timestamptz, vede_carichi boolean, vede_peso boolean, vede_diario boolean, vede_dolori boolean,
               tipi text[])
language sql stable security definer set search_path = '' as $$
  -- una riga per persona: chi è seguito dallo stesso professionista nei due ruoli compare una volta
  select c.cliente_id, p.username, min(c.dal), bool_or(c.vede_carichi), bool_or(c.vede_peso), bool_or(c.vede_diario), bool_or(c.vede_dolori),
    array_agg(c.tipo order by c.tipo)
  from public.trainer_clienti c join public.profili p on p.id = c.cliente_id
  where c.trainer_id = (select auth.uid())
  group by c.cliente_id, p.username order by p.username
$$;
revoke execute on function public.miei_clienti() from public, anon;
grant execute on function public.miei_clienti() to authenticated;

-- Come in 20261230110000 (stesse funzioni di aiuto), con due legami possibili e la scheda sotto l'interruttore degli allenamenti.
create or replace function public.dati_cliente(p_cliente uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  c record;
  d jsonb;
  s jsonb;
  dal text := to_char(now() - interval '120 days', 'YYYY-MM-DD');
  out jsonb := '{}'::jsonb;
begin
  select count(*) n, bool_or(vede_carichi) carichi, bool_or(vede_peso) peso, bool_or(vede_diario) diario, bool_or(vede_dolori) dolori into c
    from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid());
  if c.n = 0 then raise exception 'questa persona non è collegata a te'; end if;
  select dati, scheda into d, s from public.dati_utente where id = p_cliente;
  d := coalesce(d, '{}'::jsonb);
  if c.carichi or c.diario then
    out := jsonb_build_object('obiettivo', coalesce(d -> 'questionario' -> 'obiettivo', d -> 'profilo' -> 'obiettivo'));
  end if;
  if c.carichi then
    out := out || jsonb_build_object('scheda', public.scheda_essenziale(s), 'log', public.giorni_con(d -> 'log', dal, array['giorno', 'serie', 'inizio', 'fine']),
      'esercizi', (select coalesce(jsonb_object_agg(e.key, public.solo_chiavi(e.value, array['nome', 'gruppo', 'muscolo'])), '{}'::jsonb)
                   from jsonb_each(case when jsonb_typeof(d -> 'exExtra') = 'object' then d -> 'exExtra' else '{}'::jsonb end) e));
  end if;
  if c.peso then out := out || jsonb_build_object('pesate', d -> 'profilo' -> 'pesate', 'misure', d -> 'profilo' -> 'misure'); end if;
  if c.diario then out := out || jsonb_build_object('diario', public.giorni_con(d -> 'diario', dal, array['cibo', 'acqua'])); end if;
  -- gli integratori stanno qui: nell'elenco ci sono anche i farmaci per lo stomaco
  if c.dolori then
    out := out || jsonb_build_object('dolori', d -> 'dolori', 'condizioni', d -> 'questionario' -> 'condizioni',
      'sintomi', public.giorni_con(d -> 'diario', dal, array['dolore', 'reflusso', 'note', 'bagno', 'bristol', 'postDef', 'gaviscon', 'integratori']),
      'note', public.giorni_con(d -> 'log', dal, array['note', 'voto', 'checkin']));
  end if;
  return out;
end $$;

-- per l'elenco: le serie delle ultime 5 settimane e l'ultima seduta, solo di chi condivide gli allenamenti
create function public.riepilogo_clienti() returns table (cliente_id uuid, ultima text, log jsonb)
language sql stable security definer set search_path = '' as $$
  select c.cliente_id,
    (select max(e.key) from jsonb_each(l.j) e where e.key ~ '^\d{4}-\d\d-\d\d$' and jsonb_path_exists(e.value, '$.serie.*[*] ? (@.fatto == true)')),
    public.giorni_con(l.j, to_char(now() - interval '35 days', 'YYYY-MM-DD'), array['giorno', 'serie'])
  from (select distinct t.cliente_id from public.trainer_clienti t where t.trainer_id = (select auth.uid()) and t.vede_carichi) c
  join public.dati_utente d on d.id = c.cliente_id
  cross join lateral (select case when jsonb_typeof(d.dati -> 'log') = 'object' then d.dati -> 'log' else '{}'::jsonb end) l(j)
$$;
revoke execute on function public.riepilogo_clienti() from public, anon;
grant execute on function public.riepilogo_clienti() to authenticated;

create or replace function public.invia_scheda(p_cliente uuid, p_scheda jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
begin
  if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io and tipo = 'istruttore') then
    raise exception 'la scheda la manda l''istruttore collegato a questa persona';
  end if;
  insert into public.schede_trainer (cliente_id, trainer_id, scheda) values (p_cliente, io, p_scheda)
  on conflict (cliente_id) do update set trainer_id = excluded.trainer_id, scheda = excluded.scheda, aggiornata_il = now();
  insert into public.schede_trainer_storia (cliente_id, trainer_id, scheda) values (p_cliente, io, p_scheda);
  delete from public.schede_trainer_storia where cliente_id = p_cliente and id not in (
    select id from public.schede_trainer_storia where cliente_id = p_cliente order by inviata_il desc limit 20);
end $$;

-- Il piano lo manda e lo cambia solo il nutrizionista, anche se prima l'aveva mandato un trainer (Luigi, 30/12): quello vecchio
-- resta alla persona finché un nutrizionista non lo sostituisce.
create or replace function public.invia_dieta(p_cliente uuid, p_dieta jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
begin
  if not exists (select 1 from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io and tipo = 'nutrizionista') then
    raise exception 'il piano alimentare lo manda solo il nutrizionista, non più il trainer: chiedi l''abilitazione in «Istruttore e nutrizionista»';
  end if;
  if coalesce(jsonb_typeof(p_dieta -> 'voci'), '') <> 'array' or jsonb_array_length(p_dieta -> 'voci') > 300 then
    raise exception 'piano non valido';
  end if;
  insert into public.diete_trainer (cliente_id, trainer_id, tipo, dieta) values (p_cliente, io, 'nutrizionista', p_dieta)
  on conflict (cliente_id) do update set trainer_id = excluded.trainer_id, tipo = excluded.tipo, dieta = excluded.dieta, aggiornata_il = now();
end $$;

-- il piano mandato da me a questa persona (per rivederlo), o niente
create function public.dieta_mandata(p_cliente uuid) returns table (dieta jsonb, aggiornata_il timestamptz)
language sql stable security definer set search_path = '' as $$
  select d.dieta, d.aggiornata_il from public.diete_trainer d
  join public.trainer_clienti c on c.cliente_id = d.cliente_id and c.tipo = d.tipo and c.trainer_id = d.trainer_id
  where d.cliente_id = p_cliente and d.trainer_id = (select auth.uid())
$$;
revoke execute on function public.dieta_mandata(uuid) from public, anon;
grant execute on function public.dieta_mandata(uuid) to authenticated;

drop function public.scollega_cliente(uuid);
-- p_tipo null: tutti e due i ruoli
create function public.scollega_cliente(p_cliente uuid, p_tipo text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid()) and (p_tipo is null or tipo = p_tipo);
  if not found then raise exception 'questa persona non è collegata a te'; end if;
end $$;
revoke execute on function public.scollega_cliente(uuid, text) from public, anon;
grant execute on function public.scollega_cliente(uuid, text) to authenticated;

-- ------------------------------------------------------- messaggi, con due professionisti
-- la conversazione è fra due persone (cliente, professionista); p_tipo serve al cliente per dire a chi dei due scrive
drop function public.manda_messaggio(uuid, text);
create function public.manda_messaggio(p_cliente uuid, p_testo text, p_tipo text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  t text := btrim(coalesce(p_testo, ''));
  l public.trainer_clienti;
begin
  if io is null then raise exception 'non autenticato'; end if;
  if char_length(t) < 1 or char_length(t) > 1000 then raise exception 'messaggio vuoto o troppo lungo'; end if;
  if p_cliente is null then
    select * into l from public.trainer_clienti where cliente_id = io and tipo = coalesce(p_tipo, (select min(x.tipo) from public.trainer_clienti x where x.cliente_id = io));
  else
    select * into l from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io order by tipo limit 1;
  end if;
  if l.cliente_id is null then raise exception 'non siete collegati'; end if;
  insert into public.messaggi_trainer (cliente_id, trainer_id, tipo, dal_trainer, testo)
  values (l.cliente_id, l.trainer_id, l.tipo, p_cliente is not null, t);
end $$;
revoke execute on function public.manda_messaggio(uuid, text, text) from public, anon;
grant execute on function public.manda_messaggio(uuid, text, text) to authenticated;

drop function public.messaggi(uuid);
create function public.messaggi(p_cliente uuid, p_tipo text default null)
returns table (id bigint, dal_trainer boolean, testo text, creato_il timestamptz, letto boolean)
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  l public.trainer_clienti;
begin
  if p_cliente is null then
    select * into l from public.trainer_clienti where cliente_id = io and tipo = coalesce(p_tipo, (select min(x.tipo) from public.trainer_clienti x where x.cliente_id = io));
  else
    select * into l from public.trainer_clienti where cliente_id = p_cliente and trainer_id = io order by tipo limit 1;
  end if;
  if l.cliente_id is null then raise exception 'non siete collegati'; end if;
  update public.messaggi_trainer m set letto = true
    where m.cliente_id = l.cliente_id and m.trainer_id = l.trainer_id and m.dal_trainer = (p_cliente is null) and not m.letto;
  return query select m.id, m.dal_trainer, m.testo, m.creato_il, m.letto from public.messaggi_trainer m
    where m.cliente_id = l.cliente_id and m.trainer_id = l.trainer_id order by m.creato_il desc limit 100;
end $$;
revoke execute on function public.messaggi(uuid, text) from public, anon;
grant execute on function public.messaggi(uuid, text) to authenticated;

-- con due ruoli la stessa coppia può avere due legami: «exists» invece del join, che conterebbe doppio
create or replace function public.messaggi_non_letti() returns integer
language sql stable security definer set search_path = '' as $$
  select count(*)::integer from public.messaggi_trainer m
  where not m.letto and ((m.cliente_id = (select auth.uid()) and m.dal_trainer) or (m.trainer_id = (select auth.uid()) and not m.dal_trainer))
    and exists (select 1 from public.trainer_clienti c where c.cliente_id = m.cliente_id and c.trainer_id = m.trainer_id)
$$;

-- ------------------------------------------------------- stelle a scheda e piano
create table public.valutazioni (
  cliente_id uuid not null references public.profili (id) on delete cascade,
  professionista_id uuid not null references public.profili (id) on delete cascade,
  tipo text not null check (tipo in ('scheda', 'piano')),
  inviata_il timestamptz not null,   -- quale scheda o piano: l'ora in cui è arrivato
  stelle smallint not null check (stelle between 1 and 5),
  piace text[] not null default '{}' check (cardinality(piace) <= 8 and piace <@ array['esercizi', 'durata', 'progressi', 'chiarezza', 'varieta', 'gusto', 'sazieta', 'pratico']),
  non_piace text[] not null default '{}' check (cardinality(non_piace) <= 8 and non_piace <@ array['lunga', 'dura', 'facile', 'fastidio', 'noiosa', 'attrezzi', 'confusa', 'fame', 'gusto', 'tempo', 'costo', 'troppo']),
  commento text not null default '' check (char_length(commento) <= 500),
  creata_il timestamptz not null default now(),
  primary key (cliente_id, tipo, inviata_il)
);
create index valutazioni_professionista on public.valutazioni (professionista_id, creata_il desc);
alter table public.valutazioni enable row level security;
revoke all on public.valutazioni from anon, authenticated;

-- p_inviata: la versione che la persona ha davanti. Se intanto ne è arrivata un'altra le stelle non finiscono su quella sbagliata
create function public.valuta(p_tipo text, p_inviata timestamptz, p_stelle integer, p_piace text[], p_non_piace text[], p_commento text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  pro uuid;
begin
  if io is null then raise exception 'non autenticato'; end if;
  if p_tipo = 'scheda' then
    select s.trainer_id into pro from public.schede_trainer s join public.trainer_clienti c on c.cliente_id = s.cliente_id and c.tipo = s.tipo and c.trainer_id = s.trainer_id
      where s.cliente_id = io and s.aggiornata_il = p_inviata;
  elsif p_tipo = 'piano' then
    select s.trainer_id into pro from public.diete_trainer s join public.trainer_clienti c on c.cliente_id = s.cliente_id and c.tipo = s.tipo and c.trainer_id = s.trainer_id
      where s.cliente_id = io and s.aggiornata_il = p_inviata;
  end if;
  if pro is null then raise exception 'questa versione non è più quella in uso: riapri la pagina e valuta la nuova'; end if;
  insert into public.valutazioni (cliente_id, professionista_id, tipo, inviata_il, stelle, piace, non_piace, commento)
  values (io, pro, p_tipo, p_inviata, p_stelle, coalesce(p_piace, '{}'), coalesce(p_non_piace, '{}'), btrim(coalesce(p_commento, '')))
  on conflict (cliente_id, tipo, inviata_il) do update set stelle = excluded.stelle, piace = excluded.piace, non_piace = excluded.non_piace,
    commento = excluded.commento, creata_il = now();
end $$;
revoke execute on function public.valuta(text, timestamptz, integer, text[], text[], text) from public, anon;
grant execute on function public.valuta(text, timestamptz, integer, text[], text[], text) to authenticated;

-- quello che ho ricevuto e si può valutare, con le stelle che ho già dato
create function public.da_valutare()
returns table (tipo text, username text, nome text, inviata_il timestamptz, stelle smallint, piace text[], non_piace text[], commento text)
language sql stable security definer set search_path = '' as $$
  select x.tipo, p.username, left(x.nome, 60), x.inviata_il, v.stelle, v.piace, v.non_piace, v.commento
  from (select 'scheda'::text as tipo, s.trainer_id, s.tipo as ruolo, s.scheda ->> 'nome' as nome, s.aggiornata_il as inviata_il from public.schede_trainer s where s.cliente_id = (select auth.uid())
        union all
        select 'piano', d.trainer_id, d.tipo, d.dieta ->> 'nome', d.aggiornata_il from public.diete_trainer d where d.cliente_id = (select auth.uid())) x
  join public.trainer_clienti c on c.cliente_id = (select auth.uid()) and c.tipo = x.ruolo and c.trainer_id = x.trainer_id
  join public.profili p on p.id = x.trainer_id
  left join public.valutazioni v on v.cliente_id = (select auth.uid()) and v.tipo = x.tipo and v.inviata_il = x.inviata_il
$$;
revoke execute on function public.da_valutare() from public, anon;
grant execute on function public.da_valutare() to authenticated;

-- le stelle ricevute; di chi si è scollegato restano senza nome
create function public.valutazioni_ricevute()
returns table (cliente_id uuid, username text, tipo text, stelle smallint, piace text[], non_piace text[], commento text, inviata_il timestamptz, creata_il timestamptz)
language sql stable security definer set search_path = '' as $$
  select c.cliente_id, case when c.cliente_id is not null then p.username end, v.tipo, v.stelle, v.piace, v.non_piace, v.commento, v.inviata_il, v.creata_il
  from public.valutazioni v join public.profili p on p.id = v.cliente_id
  left join lateral (select t.cliente_id from public.trainer_clienti t where t.cliente_id = v.cliente_id and t.trainer_id = v.professionista_id limit 1) c on true
  where v.professionista_id = (select auth.uid())
  order by v.creata_il desc limit 200
$$;
revoke execute on function public.valutazioni_ricevute() from public, anon;
grant execute on function public.valutazioni_ricevute() to authenticated;
