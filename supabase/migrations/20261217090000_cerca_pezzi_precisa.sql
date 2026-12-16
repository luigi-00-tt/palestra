-- 17/12/2026: con l'ampiezza predefinita (40) l'indice perdeva a volte lo studio migliore: «reflusso e panca» non
-- trovava J48, lo studio sui pesisti. Il parametro si può alzare solo a estensione già caricata, quindi la funzione fa
-- prima un confronto qualsiasi e poi lo imposta, per questa sola chiamata.
drop function public.cerca_pezzi(extensions.halfvec, integer);
create function public.cerca_pezzi(domanda extensions.halfvec(384), quanti integer default 8)
returns table (codice text, pagina integer, testo text)
language plpgsql volatile set search_path = '' as $$
declare tot integer := least(greatest(coalesce(quanti, 8), 1), 12);
begin
  perform domanda operator(extensions.<=>) domanda;
  perform set_config('hnsw.ef_search', '400', true);
  return query
  with vicini as (
    (select p.id, p.codice as cod, 0 as libro, p.embedding operator(extensions.<=>) domanda as d
     from public.pezzi_libri p where p.codice not like 'L%'
     order by p.embedding operator(extensions.<=>) domanda limit 40)
    union all
    (select p.id, p.codice, 1, p.embedding operator(extensions.<=>) domanda
     from public.pezzi_libri p where p.codice like 'L%'
     order by p.embedding operator(extensions.<=>) domanda limit 40)),
  scelti as (select v.*, row_number() over (partition by v.cod order by v.d) as k from vicini v),
  ordinati as (select s.*, row_number() over (partition by s.libro order by s.d) as posto from scelti s where s.k <= 2)
  select p.codice, p.pagina, p.testo
  from ordinati o join public.pezzi_libri p on p.id = o.id
  where o.posto <= case when o.libro = 0 then ceil(tot * 0.625) else floor(tot * 0.375) end
  order by o.libro, o.d;
end $$;
revoke execute on function public.cerca_pezzi(extensions.halfvec, integer) from public, anon, authenticated;
grant execute on function public.cerca_pezzi(extensions.halfvec, integer) to service_role;
