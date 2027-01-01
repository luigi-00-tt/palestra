-- v33 (01/01/2027, decisioni di Luigi, TASK-V33 punti 5 e 7): iscrizione senza caselle, consenso ai dati di salute chiesto dopo, accesso con Google.
-- PRIMA questa migrazione, POI l'app nuova, POI il pulsante di Google nel pannello: senza, chi entra con Google riceve un errore.
-- L'app pubblicata prima continua a funzionare: manda ancora il consenso all'iscrizione e qui si registra come sempre.

-- ---------------------------------------------------------------- consenso
-- Nullo = mai dato, o ritirato (allora c'è la data del ritiro). Chi l'ha già dato resta com'è.
alter table public.profili
  alter column consenso_salute_il drop not null,
  alter column consenso_versione drop not null,
  add column consenso_revocato_il timestamptz,
  add constraint profili_consenso_con_versione check (consenso_salute_il is null or consenso_versione is not null);

-- I dati senza la salute: solo queste chiavi, scritte una per una, così un campo nuovo dell'app resta fuori finché non si aggiunge qui.
-- Lo stesso elenco è in app/src/cloud.js (SENZA_SALUTE): si cambiano insieme, lo controlla app/prove/test-consenso-db.js.
create function public.senza_salute(d jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select public.solo_chiavi(d, array['v', 'idLocale', 'ultimo', 'exExtra', 'prefEsercizi', 'luoghi', 'promemoria', 'prodotti', 'dispensa', 'spesa', 'spesaPresi', 'preferiti'])
    || jsonb_build_object(
      'profilo', public.solo_chiavi(d -> 'profilo', array['inizio', 'inizioManuale', 'regoleViste', 'ultimoBackup']),
      'log', public.giorni_con(d -> 'log', '', array['giorno', 'serie', 'inizio', 'fine', 'extra', 'ultimoPrima']),
      'senzaSalute', true)
$$;
revoke execute on function public.senza_salute(jsonb) from public, anon, authenticated;

-- Senza consenso il resto non si scrive, nemmeno se lo manda un'app non aggiornata.
create function public.togli_salute() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profili where id = new.id and consenso_salute_il is not null) then
    new.dati := public.senza_salute(new.dati);
    new.scheda := null;
  end if;
  return new;
end $$;
revoke execute on function public.togli_salute() from public, anon, authenticated;
create trigger dati_utente_consenso before insert or update on public.dati_utente
  for each row execute function public.togli_salute();

-- La risposta della persona. Il ritiro toglie subito i dati di salute dalla copia, spegne quello che vedeva chi la segue
-- e cancella le segnalazioni automatiche con i suoi problemi di salute.
create function public.consenso_salute(p_si boolean, p_versione text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
begin
  if io is null then raise exception 'non autenticato'; end if;
  if p_si is null or p_versione is null or p_versione !~ '^[0-9-]{4,20}$' then raise exception 'risposta non valida'; end if;
  if p_si then
    update public.profili set consenso_salute_il = now(), consenso_versione = p_versione, consenso_revocato_il = null
      where id = io and consenso_salute_il is null;
  else
    update public.profili set consenso_salute_il = null, consenso_revocato_il = now() where id = io;
    update public.dati_utente set dati = dati where id = io;   -- passa da togli_salute
    update public.trainer_clienti set vede_peso = false, vede_diario = false, vede_dolori = false where cliente_id = io;
    delete from public.segnalazioni where utente = io and testo like 'Condizione senza regole nel motore:%';
  end if;
end $$;
revoke execute on function public.consenso_salute(boolean, text) from public, anon;
grant execute on function public.consenso_salute(boolean, text) to authenticated;

-- ------------------------------------------------- registrazione -> profilo
-- Con email e password il nome utente lo manda l'app. Con Google non c'è: si ricava dal nome («Mario Rossi» -> mario.rossi, mario.rossi2…),
-- mai dall'email, che così si leggerebbe nel nome utente.
create or replace function public.crea_profilo() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  nome text := lower(m ->> 'username');
  si boolean := (m ->> 'consenso_salute') is not distinct from 'true';   -- solo le app di prima
  base text;
begin
  if nome is not null then
    if nome !~ '^[a-z0-9_.]{3,30}$' then raise exception 'username non valido'; end if;
    insert into public.profili (id, username, consenso_salute_il, consenso_versione)
    values (new.id, nome, case when si then now() end, case when si then coalesce(m ->> 'consenso_versione', '?') end);
    return new;
  end if;
  base := translate(lower(coalesce(m ->> 'full_name', m ->> 'name', '')), 'àáâãäåèéêëìíîïòóôõöùúûüçñýÿ', 'aaaaaaeeeeiiiiooooouuuucnyy');
  base := trim(both '.' from left(trim(both '.' from regexp_replace(base, '[^a-z0-9]+', '.', 'g')), 24));
  if length(base) < 3 then base := 'utente'; end if;
  for i in 1..30 loop
    nome := base || case when i = 1 then '' when i < 20 then i::text else (10000 + floor(random() * 90000))::int::text end;
    insert into public.profili (id, username) values (new.id, nome) on conflict (username) do nothing;
    if found then return new; end if;
  end loop;
  raise exception 'nessun nome utente libero';
end $$;
revoke execute on function public.crea_profilo() from public, anon, authenticated;

-- Il nome utente ricavato si può cambiare, ma solo nel primo giorno: dopo lo conoscono gli altri, e un nome lasciato libero lo prenderebbe chiunque.
create function public.cambia_username(p_nome text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'non autenticato'; end if;
  if p_nome is null or p_nome !~ '^[a-z0-9_.]{3,30}$' then raise exception 'username non valido'; end if;
  update public.profili set username = p_nome where id = (select auth.uid()) and creato_il > now() - interval '1 day';
  if not found then raise exception 'troppo tardi per cambiare il nome utente'; end if;
end $$;
revoke execute on function public.cambia_username(text) from public, anon;
grant execute on function public.cambia_username(text) to authenticated;
