-- v31 (Luigi, 28/11): le ricette degli utenti (torta proteica, pancake…), con foto, titolo e descrizione.
-- Decisione del grill-me: visibili subito a chi ha l'account; chiunque può segnalarne una, con 3 segnalazioni si
-- nasconde da sola e l'amministratore decide. La foto è piccola (compressa sul telefono, al massimo ~110 kB in
-- base64) e sta nella riga: niente bucket da proteggere. Come per il trainer: la tabella non si tocca dal
-- telefono, solo le funzioni.

create table public.ricette_utenti (
  id bigint generated always as identity primary key,
  autore uuid not null references public.profili (id) on delete cascade,
  titolo text not null check (char_length(titolo) between 3 and 80),
  descrizione text not null default '' check (char_length(descrizione) <= 1000),
  ingredienti jsonb not null default '[]' check (jsonb_typeof(ingredienti) = 'array' and jsonb_array_length(ingredienti) <= 40
                                                and octet_length(ingredienti::text) < 8000),
  procedimento text not null default '' check (char_length(procedimento) <= 4000),
  foto text check (foto is null or (foto ~ '^data:image/(jpeg|webp);base64,[A-Za-z0-9+/=]+$' and octet_length(foto) < 150000)),
  kcal integer check (kcal is null or kcal between 0 and 3000),
  prot integer check (prot is null or prot between 0 and 300),
  nascosta boolean not null default false,
  creata_il timestamptz not null default now()
);
create index ricette_utenti_recenti on public.ricette_utenti (creata_il desc) where not nascosta;
alter table public.ricette_utenti enable row level security;
revoke all on public.ricette_utenti from anon, authenticated;

create table public.segnalazioni_ricette (
  ricetta_id bigint not null references public.ricette_utenti (id) on delete cascade,
  da uuid not null references public.profili (id) on delete cascade,
  motivo text not null check (char_length(motivo) between 1 and 300),
  creata_il timestamptz not null default now(),
  primary key (ricetta_id, da)
);
alter table public.segnalazioni_ricette enable row level security;
revoke all on public.segnalazioni_ricette from anon, authenticated;

create function public.pubblica_ricetta(p_titolo text, p_descrizione text, p_ingredienti jsonb, p_procedimento text,
                                         p_foto text, p_kcal integer, p_prot integer) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  n bigint;
begin
  if io is null then raise exception 'serve l''account'; end if;
  -- al massimo 10 ricette al giorno a testa: basta per chi cucina, ferma chi riempie la bacheca
  if (select count(*) from public.ricette_utenti where autore = io and creata_il > now() - interval '1 day') >= 10 then
    raise exception 'hai già pubblicato 10 ricette oggi: riprova domani';
  end if;
  insert into public.ricette_utenti (autore, titolo, descrizione, ingredienti, procedimento, foto, kcal, prot)
  values (io, btrim(p_titolo), btrim(coalesce(p_descrizione, '')), coalesce(p_ingredienti, '[]'), btrim(coalesce(p_procedimento, '')),
          nullif(p_foto, ''), p_kcal, p_prot)
  returning id into n;
  return n;
end $$;
revoke execute on function public.pubblica_ricetta(text, text, jsonb, text, text, integer, integer) from public, anon;
grant execute on function public.pubblica_ricetta(text, text, jsonb, text, text, integer, integer) to authenticated;

-- l'elenco, senza le foto (si chiedono una per una): 30 per pagina, le più recenti prima
create function public.ricette_community(p_cerca text default '', p_salta integer default 0)
returns table (id bigint, autore text, titolo text, descrizione text, ingredienti jsonb, procedimento text, kcal integer, prot integer,
               ha_foto boolean, mia boolean, nascosta boolean, creata_il timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
  adm boolean := public.ruolo_di(io) = 'admin';
begin
  if io is null then raise exception 'serve l''account'; end if;
  return query
    select r.id, p.username, r.titolo, r.descrizione, r.ingredienti, r.procedimento, r.kcal, r.prot, r.foto is not null, r.autore = io, r.nascosta, r.creata_il
    from public.ricette_utenti r join public.profili p on p.id = r.autore
    where (not r.nascosta or r.autore = io or adm)
      and (coalesce(p_cerca, '') = '' or r.titolo ilike '%' || left(p_cerca, 40) || '%' or r.ingredienti::text ilike '%' || left(p_cerca, 40) || '%')
    order by r.creata_il desc
    limit 30 offset greatest(0, least(coalesce(p_salta, 0), 3000));
end $$;
revoke execute on function public.ricette_community(text, integer) from public, anon;
grant execute on function public.ricette_community(text, integer) to authenticated;

create function public.foto_ricetta(p_id bigint) returns text
language sql stable security definer set search_path = '' as $$
  select r.foto from public.ricette_utenti r
  where r.id = p_id and (select auth.uid()) is not null
    and (not r.nascosta or r.autore = (select auth.uid()) or public.ruolo_di((select auth.uid())) = 'admin')
$$;
revoke execute on function public.foto_ricetta(bigint) from public, anon;
grant execute on function public.foto_ricetta(bigint) to authenticated;

create function public.elimina_ricetta(p_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.ricette_utenti where id = p_id
    and (autore = (select auth.uid()) or public.ruolo_di((select auth.uid())) = 'admin');
  if not found then raise exception 'puoi eliminare solo le tue ricette'; end if;
end $$;
revoke execute on function public.elimina_ricetta(bigint) from public, anon;
grant execute on function public.elimina_ricetta(bigint) to authenticated;

-- con 3 segnalazioni la ricetta si nasconde da sola; l'admin la rimette o la cancella
create function public.segnala_ricetta(p_id bigint, p_motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  io uuid := (select auth.uid());
begin
  if io is null then raise exception 'serve l''account'; end if;
  if not exists (select 1 from public.ricette_utenti where id = p_id and autore <> io) then raise exception 'ricetta non trovata'; end if;
  insert into public.segnalazioni_ricette (ricetta_id, da, motivo) values (p_id, io, left(btrim(coalesce(nullif(p_motivo, ''), 'non adatta')), 300))
  on conflict (ricetta_id, da) do nothing;
  if (select count(*) from public.segnalazioni_ricette where ricetta_id = p_id) >= 3 then
    update public.ricette_utenti set nascosta = true where id = p_id;
  end if;
end $$;
revoke execute on function public.segnala_ricetta(bigint, text) from public, anon;
grant execute on function public.segnala_ricetta(bigint, text) to authenticated;

create function public.nascondi_ricetta(p_id bigint, p_nascosta boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if public.ruolo_di((select auth.uid())) <> 'admin' then raise exception 'solo l''amministratore'; end if;
  update public.ricette_utenti set nascosta = coalesce(p_nascosta, true) where id = p_id;
  if coalesce(p_nascosta, true) = false then delete from public.segnalazioni_ricette where ricetta_id = p_id; end if;
end $$;
revoke execute on function public.nascondi_ricetta(bigint, boolean) from public, anon;
grant execute on function public.nascondi_ricetta(bigint, boolean) to authenticated;

create function public.ricette_segnalate()
returns table (id bigint, titolo text, autore text, segnalazioni bigint, motivi text, nascosta boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if public.ruolo_di((select auth.uid())) <> 'admin' then raise exception 'solo l''amministratore'; end if;
  return query
    select r.id, r.titolo, p.username, count(s.da), string_agg(s.motivo, ' · '), r.nascosta
    from public.ricette_utenti r join public.profili p on p.id = r.autore join public.segnalazioni_ricette s on s.ricetta_id = r.id
    group by r.id, r.titolo, p.username, r.nascosta order by count(s.da) desc limit 100;
end $$;
revoke execute on function public.ricette_segnalate() from public, anon;
grant execute on function public.ricette_segnalate() to authenticated;
