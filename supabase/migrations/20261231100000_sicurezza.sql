-- v32 (31/12/2026): difetti trovati nel controllo di sicurezza prima dell'apertura. L'app e le funzioni pubblicate continuano a funzionare.

-- 1. Con «<> 'admin'» un ruolo nullo passa: chi eliminava il proprio account e usava il token ancora valido (fino a un'ora) leggeva
--    le segnalazioni delle ricette e nascondeva quelle degli altri. «is distinct from», come già in imposta_ruolo.
create or replace function public.nascondi_ricetta(p_id bigint, p_nascosta boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if public.ruolo_di((select auth.uid())) is distinct from 'admin' then raise exception 'solo l''amministratore'; end if;
  update public.ricette_utenti set nascosta = coalesce(p_nascosta, true) where id = p_id;
  if coalesce(p_nascosta, true) = false then delete from public.segnalazioni_ricette where ricetta_id = p_id; end if;
end $$;

create or replace function public.ricette_segnalate()
returns table (id bigint, titolo text, autore text, segnalazioni bigint, motivi text, nascosta boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if public.ruolo_di((select auth.uid())) is distinct from 'admin' then raise exception 'solo l''amministratore'; end if;
  return query
    select r.id, r.titolo, p.username, count(s.da), string_agg(s.motivo, ' · '), r.nascosta
    from public.ricette_utenti r join public.profili p on p.id = r.autore join public.segnalazioni_ricette s on s.ricetta_id = r.id
    group by r.id, r.titolo, p.username, r.nascosta order by count(s.da) desc limit 100;
end $$;

-- 2. rendi_domanda si chiama dal telefono: alternata a usa_domanda dava domande senza fine e consumava la quota di tutti.
--    Al massimo 3 restituzioni al giorno a testa; oltre, la domanda resta contata.
alter table public.assistente_uso add column rese integer not null default 0 check (rese between 0 and 3);
create or replace function public.rendi_domanda() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'serve l''account'; end if;
  update public.assistente_uso set domande = domande - 1, rese = rese + 1
  where utente = (select auth.uid()) and giorno = current_date and domande > 0 and rese < 3;
end $$;

-- 3. Messaggi senza limite: al massimo 100 al giorno per chi scrive, in ogni conversazione.
create function public.limita_messaggi() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.messaggi_trainer where cliente_id = new.cliente_id and trainer_id = new.trainer_id
      and dal_trainer = new.dal_trainer and creato_il > now() - interval '1 day') >= 100 then
    raise exception 'hai mandato troppi messaggi oggi: riprova domani';
  end if;
  return new;
end $$;
revoke execute on function public.limita_messaggi() from public, anon, authenticated;
create trigger messaggi_limite before insert on public.messaggi_trainer for each row execute function public.limita_messaggi();

-- 4. Finito il legame (scollegati, o passati a un altro con un codice nuovo) restavano lo storico delle schede e, nel cambio, anche messaggi,
--    scheda e piano di prima: nessuno li vedeva, ma ricomparivano ricollegandosi. Vale da qui in poi: le righe già rimaste non si toccano.
create function public.pulisci_legame() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.tipo = 'istruttore' then
    delete from public.schede_trainer_storia where cliente_id = old.cliente_id and trainer_id = old.trainer_id;
    delete from public.schede_trainer where cliente_id = old.cliente_id and trainer_id = old.trainer_id;
  end if;
  delete from public.diete_trainer where cliente_id = old.cliente_id and trainer_id = old.trainer_id and tipo = old.tipo;
  delete from public.messaggi_trainer where cliente_id = old.cliente_id and trainer_id = old.trainer_id and tipo = old.tipo;
  return null;
end $$;
revoke execute on function public.pulisci_legame() from public, anon, authenticated;
create trigger legame_finito after delete on public.trainer_clienti for each row execute function public.pulisci_legame();
create trigger legame_cambiato after update of trainer_id on public.trainer_clienti for each row
  when (old.trainer_id <> new.trainer_id) execute function public.pulisci_legame();
