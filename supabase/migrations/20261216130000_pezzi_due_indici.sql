-- 16/12/2026: il confronto esatto della migrazione precedente a database freddo superava il tempo massimo (9 s).
-- Due indici parziali (studi e libri) al posto di quello unico: ogni metà della ricerca trova subito le sue 40 righe.
set statement_timeout = 0;
create index pezzi_studi_embedding on public.pezzi_libri
  using hnsw (embedding extensions.halfvec_cosine_ops) where (codice not like 'L%');
create index pezzi_soli_libri_embedding on public.pezzi_libri
  using hnsw (embedding extensions.halfvec_cosine_ops) where (codice like 'L%');
drop index public.pezzi_libri_embedding;

create or replace function public.cerca_pezzi(domanda extensions.halfvec(384), quanti integer default 8)
returns table (codice text, pagina integer, testo text)
language sql stable set search_path = '' as $$
  with n as (select least(greatest(coalesce(quanti, 8), 1), 12) as tot),
  vicini as (
    (select p.id, p.codice, 0 as libro, p.embedding operator(extensions.<=>) domanda as d
     from public.pezzi_libri p where p.codice not like 'L%'
     order by p.embedding operator(extensions.<=>) domanda limit 40)
    union all
    (select p.id, p.codice, 1, p.embedding operator(extensions.<=>) domanda
     from public.pezzi_libri p where p.codice like 'L%'
     order by p.embedding operator(extensions.<=>) domanda limit 40)),
  scelti as (select v.*, row_number() over (partition by v.codice order by v.d) as k from vicini v),
  ordinati as (select s.*, row_number() over (partition by s.libro order by s.d) as posto from scelti s where s.k <= 2)
  select p.codice, p.pagina, p.testo
  from ordinati o join public.pezzi_libri p on p.id = o.id, n
  where o.posto <= case when o.libro = 0 then ceil(n.tot * 0.625) else floor(n.tot * 0.375) end
  order by o.libro, o.d
$$;
revoke execute on function public.cerca_pezzi(extensions.halfvec, integer) from public, anon, authenticated;
grant execute on function public.cerca_pezzi(extensions.halfvec, integer) to service_role;
