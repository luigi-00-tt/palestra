-- v32 (30/12/2026): falla in dati_cliente, da applicare subito e da sola: l'app già pubblicata continua a funzionare.
-- La funzione mandava al trainer tutto il questionario (con le condizioni di salute) e il registro intero (con note, voto e
-- «come stai»), anche a interruttori spenti: li nascondeva solo la schermata. Anche il diario portava sintomi, bagno e farmaci
-- con il solo interruttore dell'alimentazione. Ora ogni voce ha le sue chiavi, scritte una per una: un campo nuovo dell'app
-- resta fuori finché non si aggiunge qui.

-- solo le chiavi elencate di un oggetto
create function public.solo_chiavi(j jsonb, k text[]) returns jsonb
language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(j) = 'object' then j else '{}'::jsonb end) e where e.key = any (k)
$$;
-- { data: { … } } dal giorno p_dal in poi, e per ogni giorno solo le chiavi elencate
create function public.giorni_con(j jsonb, p_dal text, k text[]) returns jsonb
language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(e.key, public.solo_chiavi(e.value, k)), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(j) = 'object' then j else '{}'::jsonb end) e where e.key >= p_dal
$$;
-- la scheda senza testi: le spiegazioni del motore possono nominare condizioni di salute
create function public.scheda_essenziale(s jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(s -> 'blocchi') = 'array' then
    public.solo_chiavi(s, array['nome', 'ciclo', 'settimanePerBlocco', 'settimanaScarico', 'target']) || jsonb_build_object('blocchi', (
      select coalesce(jsonb_agg(public.solo_chiavi(b, array['nome']) || jsonb_build_object('giorni', (
        select coalesce(jsonb_agg(public.solo_chiavi(g, array['id', 'nome', 'scheda', 'ciclo']) || jsonb_build_object('esercizi', (
          select coalesce(jsonb_agg(public.solo_chiavi(e, array['ex', 'serie', 'rip', 'rec', 'rir', 'blocco', 'indiretti']) order by ne), '[]'::jsonb)
          from jsonb_array_elements(case when jsonb_typeof(g -> 'esercizi') = 'array' then g -> 'esercizi' else '[]'::jsonb end) with ordinality x(e, ne))) order by ng), '[]'::jsonb)
        from jsonb_array_elements(case when jsonb_typeof(b -> 'giorni') = 'array' then b -> 'giorni' else '[]'::jsonb end) with ordinality y(g, ng))) order by nb), '[]'::jsonb)
      from jsonb_array_elements(s -> 'blocchi') with ordinality z(b, nb))) end
$$;
revoke execute on function public.solo_chiavi(jsonb, text[]) from public, anon, authenticated;
revoke execute on function public.giorni_con(jsonb, text, text[]) from public, anon, authenticated;
revoke execute on function public.scheda_essenziale(jsonb) from public, anon, authenticated;

create or replace function public.dati_cliente(p_cliente uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  c public.trainer_clienti;
  d jsonb;
  s jsonb;
  dal text := to_char(now() - interval '120 days', 'YYYY-MM-DD');
  out jsonb;
begin
  select * into c from public.trainer_clienti where cliente_id = p_cliente and trainer_id = (select auth.uid());
  if c.cliente_id is null then raise exception 'questo cliente non è collegato a te'; end if;
  select dati, scheda into d, s from public.dati_utente where id = p_cliente;
  d := coalesce(d, '{}'::jsonb);
  -- la scheda in uso sempre, come prima (la segue il trainer), ma senza testi; del questionario solo la scheda propria, che serve all'editor
  out := jsonb_build_object('scheda', public.scheda_essenziale(s), 'questionario', case when jsonb_typeof(d -> 'questionario' -> 'mia' -> 'giorni') = 'array' then
    jsonb_build_object('mia', public.solo_chiavi(d -> 'questionario' -> 'mia', array['nome', 'settimane', 'inizio'])
      || jsonb_build_object('giorni', public.scheda_essenziale(jsonb_build_object('blocchi', jsonb_build_array(d -> 'questionario' -> 'mia'))) -> 'blocchi' -> 0 -> 'giorni')) else '{}'::jsonb end);
  if c.vede_carichi or c.vede_dolori then
    out := out || jsonb_build_object('log', public.giorni_con(d -> 'log', dal,
      case when c.vede_carichi then array['giorno', 'serie', 'inizio', 'fine'] else '{}'::text[] end
      || case when c.vede_dolori then array['note', 'voto', 'checkin', 'dopo'] else '{}'::text[] end));
  end if;
  if c.vede_peso then out := out || jsonb_build_object('pesate', d -> 'profilo' -> 'pesate'); end if;
  if c.vede_diario then out := out || jsonb_build_object('diario', public.giorni_con(d -> 'diario', dal, array['cibo', 'acqua'])); end if;
  if c.vede_dolori then out := out || jsonb_build_object('dolori', d -> 'dolori'); end if;
  return out;
end $$;
