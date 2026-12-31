// 19/11/2026: le due cose dell'account che il telefono non può fare da solo senza vedere
// dati altrui. Si chiama prima di avere una sessione, quindi senza controllo del token
// (npx supabase functions deploy account --no-verify-jwt).
//   { azione: 'libero', username }        -> { libero: true|false }
//   { azione: 'accedi', username, password } -> la sessione, come /auth/v1/token, senza l'email
// L'email dello username la legge public.email_per_accesso, eseguibile solo con service_role.
// Gli accessi con username escono tutti dall'IP della funzione, quindi il limite di Supabase (per IP) vale per tutti insieme: uno solo
// poteva consumarlo. 31/12/2026: qui si conta prima di chiedere a Supabase (public.conta_tentativo, migrazione «accessi»):
//   10 password sbagliate in 15 minuti per nome utente da un indirizzo; 60 accessi in 15 minuti da un indirizzo, anche giusti;
//   50 password sbagliate in un'ora per nome utente da tutti gli indirizzi: per chi ne cambia molti. Chi ha quel nome entra con l'email.
// Nel database vanno solo impronte (HMAC), mai l'indirizzo né il nome. Un indirizzo solo non arriva a 50: si ferma a 40 in un'ora.

const CORS = {
  'Access-Control-Allow-Origin': 'https://luigi-00-tt.github.io',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const risposta = (corpo: unknown, stato = 200) =>
  new Response(JSON.stringify(corpo), { status: stato, headers: { ...CORS, 'Content-Type': 'application/json' } });
const USERNAME = /^[a-z0-9_.]{3,30}$/;

async function rpc(nome: string, argomenti: unknown) {
  const chiave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const r = await fetch(Deno.env.get('SUPABASE_URL') + '/rest/v1/rpc/' + nome, {
    method: 'POST',
    headers: { apikey: chiave, Authorization: 'Bearer ' + chiave, 'Content-Type': 'application/json' },
    body: JSON.stringify(argomenti),
  });
  if (!r.ok) throw new Error('rpc ' + nome + ' ' + r.status);
  return r.status === 204 ? null : r.json();
}

async function impronta(testo: string) {
  const c = new TextEncoder(), k = await crypto.subtle.importKey('raw', c.encode(Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return Array.from(new Uint8Array(await crypto.subtle.sign('HMAC', k, c.encode(testo)))).map((b) => b.toString(16).padStart(2, '0')).join('');
}
// cf-connecting-ip lo scrive Cloudflare, davanti a Supabase; il primo di x-forwarded-for lo può inventare chi chiama, e allora resta il
// limite per nome. In IPv6 una casa ha un'intera rete /64: conta quella, se no basta cambiare le ultime cifre.
function indirizzo(req: Request) {
  const ip = (req.headers.get('cf-connecting-ip') || (req.headers.get('x-forwarded-for') || '').split(',')[0] || 'ignoto').trim().slice(0, 60).toLowerCase();
  if (!ip.includes(':') || ip.includes('.')) return ip;
  const [a, b] = ip.split('::'), x = a ? a.split(':') : [], y = b ? b.split(':') : [];
  return (b === undefined ? x : [...x, ...Array(Math.max(0, 8 - x.length - y.length)).fill('0'), ...y]).slice(0, 4).map((g) => g.replace(/^0+(?=.)/, '')).join(':');
}
const conta = async (chiave: string, massimo: number, minuti: number) => (await rpc('conta_tentativo', { p_chiave: chiave, p_massimo: massimo, p_minuti: minuti })) === true;
const troppi = () => risposta({ error_code: 'over_request_rate_limit', msg: 'rate limit' }, 429);

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return risposta({ msg: 'solo POST' }, 405);
  if (Number(req.headers.get('content-length') || 0) > 2000) return risposta({ msg: 'richiesta troppo grande' }, 413);
  let d: any;
  try { d = await req.json(); } catch { return risposta({ msg: 'richiesta non valida' }, 400); }
  const username = String(d?.username ?? '').trim().toLowerCase();
  try {
    const ip = indirizzo(req);
    if (d?.azione === 'libero') {
      if (!(await conta(await impronta('libero ' + ip), 60, 15))) return troppi();
      return risposta({ libero: USERNAME.test(username) && (await rpc('username_libero', { nome: username })) === true });
    }
    if (d?.azione === 'accedi') {
      const password = String(d?.password ?? '');
      // username sconosciuto e password sbagliata danno la stessa risposta
      const sbagliate = () => risposta({ error_code: 'invalid_credentials', msg: 'Invalid login credentials' }, 400);
      if (!USERNAME.test(username) || !password || password.length > 200) return sbagliate();
      // l'ordine conta: chi è già fermo per indirizzo non fa salire il conto del nome, se no bloccherebbe il vero proprietario
      const kNomeIp = await impronta('accedi ' + username + ' ' + ip), kNome = await impronta('accedi ' + username);
      if (!(await conta(kNomeIp, 10, 15)) || !(await conta(await impronta('accedi da ' + ip), 60, 15)) || !(await conta(kNome, 50, 60))) return troppi();
      const email = await rpc('email_per_accesso', { nome: username });
      if (typeof email !== 'string' || !email) return sbagliate();
      const r = await fetch(Deno.env.get('SUPABASE_URL') + '/auth/v1/token?grant_type=password', {
        method: 'POST',
        headers: { apikey: Deno.env.get('SUPABASE_ANON_KEY')!, 'Content-Type': 'application/json' },
        body: JSON.stringify({ email, password }),
      });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.access_token) return risposta({ error_code: j.error_code, msg: j.msg || j.error_description || '' }, r.status === 200 ? 400 : r.status);
      await rpc('accesso_riuscito', { p_nome_ip: kNomeIp, p_nome: kNome }).catch(() => null);   // il conto si pulisce; se non riesce si entra lo stesso
      return risposta({ access_token: j.access_token, refresh_token: j.refresh_token, expires_in: j.expires_in, user: { id: j.user?.id } });
    }
    return risposta({ msg: 'azione sconosciuta' }, 400);
  } catch (_e) {
    return risposta({ msg: 'errore del server' }, 500);
  }
});
