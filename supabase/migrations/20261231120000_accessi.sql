-- v32 (31/12/2026): i tentativi di accesso con il nome utente, contati per la funzione «account».
-- PRIMA questa migrazione, POI `functions deploy account`: la funzione nuova senza queste funzioni non fa entrare nessuno con il nome utente.
-- Dal telefono non si legge né si chiama niente: solo service_role. Le chiavi sono impronte HMAC, niente nomi né indirizzi.
create table public.tentativi_accesso (
  chiave text primary key check (chiave ~ '^[0-9a-f]{64}$'),
  n integer not null check (n >= 0),
  dal timestamptz not null default now()
);
create index tentativi_accesso_dal on public.tentativi_accesso (dal);
alter table public.tentativi_accesso enable row level security;
revoke all on public.tentativi_accesso from public, anon, authenticated;

-- conta un tentativo e dice se si può andare avanti; finito il periodo il conto riparte da uno
create function public.conta_tentativo(p_chiave text, p_massimo integer, p_minuti integer) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  k integer;
begin
  insert into public.tentativi_accesso as t (chiave, n) values (p_chiave, 1)
  on conflict (chiave) do update set
    n = case when t.dal < now() - make_interval(mins => p_minuti) then 1 else least(t.n + 1, 1000000) end,
    dal = case when t.dal < now() - make_interval(mins => p_minuti) then now() else t.dal end
  returning t.n into k;
  return k <= p_massimo;
end $$;
revoke execute on function public.conta_tentativo(text, integer, integer) from public, anon, authenticated;
grant execute on function public.conta_tentativo(text, integer, integer) to service_role;

-- password giusta: il conto di quel nome da quell'indirizzo si azzera, quello del nome perde il tentativo appena contato
create function public.accesso_riuscito(p_nome_ip text, p_nome text) returns void
language sql security definer set search_path = '' as $$
  delete from public.tentativi_accesso where chiave = p_nome_ip;
  update public.tentativi_accesso set n = greatest(n - 1, 0) where chiave = p_nome;
$$;
revoke execute on function public.accesso_riuscito(text, text) from public, anon, authenticated;
grant execute on function public.accesso_riuscito(text, text) to service_role;

-- pulizia ogni notte: è un lavoro del database (pg_cron c'è già per i promemoria), non del computer
select cron.schedule('tentativi_accesso', '20 3 * * *', $cron$ delete from public.tentativi_accesso where dal < now() - interval '1 day' $cron$);
