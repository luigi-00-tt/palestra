-- 16/12/2026: la ricerca dell'assistente dava quasi solo manuali (su 12 domande di prova le meta-analisi non
-- entravano mai nei primi 5 su proteine, recuperi e volume). Ora circa 5 brani su 8 vengono dagli studi e 3 dai
-- libri (codici L..), al massimo 2 per fonte. Stessi permessi di prima: la usa solo la funzione `assistente`.
-- Confronto esatto su tutte le righe («+ 0» esclude l'indice hnsw): l'indice restituisce 40 righe in tutto, spesso di
-- soli libri, e i parametri per allargarlo non si possono impostare su Supabase.
create or replace function public.cerca_pezzi(domanda extensions.halfvec(384), quanti integer default 8)
returns table (codice text, pagina integer, testo text)
language sql stable set search_path = '' as $$
  with n as (select least(greatest(coalesce(quanti, 8), 1), 12) as tot),
  vicini as (
    (select p.id, p.codice, 0 as libro, (p.embedding operator(extensions.<=>) domanda) + 0 as d
     from public.pezzi_libri p where p.codice not like 'L%' order by d limit 40)
    union all
    (select p.id, p.codice, 1, (p.embedding operator(extensions.<=>) domanda) + 0 as d
     from public.pezzi_libri p where p.codice like 'L%' order by d limit 40)),
  scelti as (select v.*, row_number() over (partition by v.codice order by v.d) as k from vicini v),
  ordinati as (select s.*, row_number() over (partition by s.libro order by s.d) as posto from scelti s where s.k <= 2)
  select p.codice, p.pagina, p.testo
  from ordinati o join public.pezzi_libri p on p.id = o.id, n
  where o.posto <= case when o.libro = 0 then ceil(n.tot * 0.625) else floor(n.tot * 0.375) end
  order by o.libro, o.d
$$;
revoke execute on function public.cerca_pezzi(extensions.halfvec, integer) from public, anon, authenticated;
grant execute on function public.cerca_pezzi(extensions.halfvec, integer) to service_role;
