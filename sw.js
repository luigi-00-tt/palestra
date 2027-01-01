/* Service worker: cache-first sull'app, che e' un file solo.
   Il nome della cache cambia a ogni build, quindi una versione nuova
   sostituisce sempre la precedente invece di restare in coda. */
var CACHE = 'palestra-vmydm2i4u';
/* Le animazioni degli esercizi fuori scheda arrivano dal CDN e stanno in una
   cache SENZA versione: scaricate una volta, restano anche dopo le build
   successive. Sarebbe un peccato rifarle scaricare a ogni pubblicazione. */
var CACHE_LIB = 'palestra-libreria';
/* v24: le foto dei piatti sono file a parte (foto/), in una cache senza versione:
   non cambiano fra una build e l'altra, e si scaricano una volta sola. */
var CACHE_FOTO = 'palestra-foto';
var CACHE_TRE = 'palestra-tre';   /* 23/12/2026: il corpo 3D, scaricato in anticipo (pochi MB per tutti gli esercizi) */
var CDN = 'https://cdn.jsdelivr.net/gh/hasaneyldrm/exercises-dataset';
var FILE = ['./', './index.html', './manifest.webmanifest', './icona-192.png', './icona-512.png'];

self.addEventListener('install', function (e) {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE).then(function (c) { return c.addAll(FILE); }).catch(function () {}));
});

self.addEventListener('activate', function (e) {
  e.waitUntil(caches.keys().then(function (nomi) {
    return Promise.all(nomi.map(function (n) {
      /* si cancellano le build vecchie, non la cache delle animazioni */
      return (n === CACHE || n === CACHE_LIB || n === CACHE_FOTO || n === CACHE_TRE) ? null : caches.delete(n);
    }));
  }).then(function () { return self.clients.claim(); }));
});

/* cache-first in una cache permanente: una volta preso, il file resta */
function daCachePermanente(e, nome) {
  /* memoria del telefono piena o cache rovinata: si passa dalla rete, non si resta senza */
  e.respondWith(caches.open(nome).then(function (c) {
    return c.match(e.request).then(function (hit) {
      return hit || fetch(e.request).then(function (r) {
        if (r && r.ok) {
          var copia = r.clone();
          c.delete(e.request, { ignoreSearch: true }).then(function () { return c.put(e.request, copia); }).catch(function () {});
        }
        return r;
      });
    });
  }).catch(function () { return fetch(e.request); }));
}

self.addEventListener('fetch', function (e) {
  var u = new URL(e.request.url);
  if (e.request.method !== 'GET') return;
  /* animazioni della libreria (CDN) e foto dei piatti */
  if (e.request.url.indexOf(CDN) === 0) return daCachePermanente(e, CACHE_LIB);
  /* v29: la libreria della voce offline e il suo motore restano anche senza rete (il modello lo tiene transformers.js) */
  if (e.request.url.indexOf('https://cdn.jsdelivr.net/npm/@huggingface/transformers') === 0 ||
      e.request.url.indexOf('https://cdn.jsdelivr.net/npm/onnxruntime-web') === 0) return daCachePermanente(e, CACHE_LIB);
  if (u.origin === location.origin && u.pathname.indexOf('/foto/') >= 0) return daCachePermanente(e, CACHE_FOTO);
  if (u.origin === location.origin && /\/(film|lezioni)\//.test(u.pathname)) return daCachePermanente(e, CACHE_LIB);   /* nome con l'impronta: non cambia mai */
  if (u.origin === location.origin && u.pathname.indexOf('/tre/') >= 0) return daCachePermanente(e, CACHE_TRE);
  /* Le richieste a Open Food Facts non vanno mai in cache: devono passare
     direttamente in rete, e se non c'e' rete deve fallire subito perche'
     l'app possa proporre l'inserimento a mano. */
  if (u.origin !== location.origin) return;
  /* Si cerca dentro LA cache di questa versione, non fra tutte quelle
     dell'origine: caches.match() senza nome guarda ovunque, e finche' le
     vecchie non sono state cancellate risponderebbe con la pagina di ieri. */
  e.respondWith(
    caches.open(CACHE).then(function (c) {
      /* la pagina è una sola anche con ?code=… (ritorno da Google): senza questo se ne salvava una copia intera a ogni accesso */
      return c.match(e.request, { ignoreSearch: e.request.mode === 'navigate' }).then(function (hit) {
        return hit || fetch(e.request).then(function (r) {
          var copia = r.clone();
          c.put(e.request, copia).catch(function () {});
          return r;
        });
      });
    })
  );
});

self.addEventListener('push', function (e) {
  var d = {}; try { d = e.data ? e.data.json() : {}; } catch (x) { d = { testo: e.data && e.data.text() }; }
  e.waitUntil(self.registration.showNotification(d.titolo || 'Palestra', { body: d.testo || '', icon: 'icon-192.png', badge: 'icon-192.png', tag: d.titolo || 'palestra' }));
});
self.addEventListener('notificationclick', function (e) {
  e.notification.close();
  e.waitUntil(clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (l) {
    for (var i = 0; i < l.length; i++) if ('focus' in l[i]) return l[i].focus();
    return clients.openWindow('./');
  }));
});

self.addEventListener('message', function (e) {
  if (!e.data || e.data !== 'scarica-foto') return;
  e.waitUntil(caches.open(CACHE_FOTO).then(function (c) {
    return fetch('foto/elenco.json', { cache: 'no-store' }).then(function (r) { return r.json(); }).then(function (el) {
      var i = 0;
      function prossima() {
        if (i >= el.length) return null;
        var n = el[i++], url = 'foto/' + (n.indexOf('.') >= 0 ? n : n + '.jpg');   /* v29: anche le clip, con l'estensione */
        return c.match(url).then(function (hit) {
          return hit ? null : fetch(url).then(function (r) { if (r.ok) return c.put(url, r); }).catch(function () {});
        }).then(prossima);
      }
      return Promise.all([prossima(), prossima(), prossima()]);
    });
  }).catch(function () {}).then(function () {
    /* poi il 3D: si tengono solo i file della versione in uso */
    return Promise.all([caches.open(CACHE_TRE), fetch('tre/elenco.json', { cache: 'no-store' }).then(function (r) { return r.json(); })]).then(function (x) {
      var c = x[0], el = x[1], buoni = el.map(function (u) { return new URL(u, self.registration.scope).href; }), i = 0;
      function avanti() { if (i >= el.length) return null; var u = el[i++]; return c.match(u).then(function (h) { return h ? null : fetch(u).then(function (r) { if (r.ok) return c.put(u, r); }).catch(function () {}); }).then(avanti); }
      return c.keys().then(function (k) { return Promise.all(k.map(function (r) { return buoni.indexOf(r.url) < 0 ? c.delete(r) : null; })); }).then(function () { return Promise.all([avanti(), avanti(), avanti()]); });
    });
  }).catch(function () {}));
});
