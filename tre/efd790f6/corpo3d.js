/* corpo3d.js — 23/12: il corpo 3D dell'app. Un corpo solo (corpo.bin) piegato dalle ossa nella scheda video; ogni esercizio porta
   soltanto il movimento, i muscoli accesi e gli attrezzi (es/ID.bin, scritti da esporta3d.py).
   Corpo: Z-Anatomy e BodyParts3D, CC BY-SA 4.0. Three.js, licenza MIT. */
import * as THREE from '../three.module.js';

async function apri(url) {
  const r = await fetch(url); if (!r.ok) throw new Error('manca ' + url);
  const b = await new Response(r.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
  const n = new DataView(b).getUint32(0, true), testa = JSON.parse(new TextDecoder().decode(new Uint8Array(b, 4, n)));
  const T = { u1: Uint8Array, i1: Int8Array, u2: Uint16Array, i2: Int16Array };
  const o = 4 + n, dati = o % 4 ? b.slice(o) : b, base = o % 4 ? 0 : o; testa.v = {};
  for (const k in testa.b) { const [p, l, t] = testa.b[k]; testa.v[k] = new T[t](dati, base + p, l); }
  return testa;
}
const RUMORE = `
vec3 hh(vec3 p){ p=vec3(dot(p,vec3(127.1,311.7,74.7)),dot(p,vec3(269.5,183.3,246.1)),dot(p,vec3(113.5,271.9,124.6))); return -1.+2.*fract(sin(p)*43758.5453); }
float gn(vec3 p){ vec3 i=floor(p),f=fract(p),u=f*f*f*(f*(f*6.-15.)+10.);
 return mix(mix(mix(dot(hh(i),f),dot(hh(i+vec3(1,0,0)),f-vec3(1,0,0)),u.x),mix(dot(hh(i+vec3(0,1,0)),f-vec3(0,1,0)),dot(hh(i+vec3(1,1,0)),f-vec3(1,1,0)),u.x),u.y),
  mix(mix(dot(hh(i+vec3(0,0,1)),f-vec3(0,0,1)),dot(hh(i+vec3(1,0,1)),f-vec3(1,0,1)),u.x),mix(dot(hh(i+vec3(0,1,1)),f-vec3(0,1,1)),dot(hh(i+vec3(1,1,1)),f-vec3(1,1,1)),u.x),u.y),u.z); }`;
/* la resa dei video: AgX col contrasto medio-alto di Blender */
THREE.ShaderChunk.tonemapping_pars_fragment = THREE.ShaderChunk.tonemapping_pars_fragment.replace('vec3 CustomToneMapping( vec3 color ) { return color; }', 'vec3 CustomToneMapping( vec3 color ) { vec3 c = pow( AgXToneMapping( color ), vec3( 1.6 ) ); return max( mix( vec3( dot( c, vec3( .2126, .7152, .0722 ) ) ), c, 1.18 ), 0. ) * 1.08; }');
const dolce = x => x * x * (3 - 2 * x);
/* 30/12: le luci dei video-lezione (campione/scena_lezione.py): gradi rispetto a chi guarda, altezza, distanza, forza, grandezza, colore. Riempimento e luce dall'alto stanno nei riflessi (ambiente) */
const LUM = [[-52, 55, 3.4, 74, .8, [1, .98, .95]], [138, 26, 3, 150, .9, [.16, .40, 1]], [-142, 20, 3, 95, .9, [.20, .48, 1]]];
const PESANTI = /squat|panca-(piana|incl|decl)|stacco|rack|rematore-bil|hip-thrust|good-morning|girata|strappo$|push-press|push-jerk|pendlay|affondi-bil|landmine/;   /* dischi grandi, come nei video */
const mappa = async byte => { const t = new THREE.Texture(await createImageBitmap(new Blob([byte], { type: 'image/jpeg' }), { colorSpaceConversion: 'none' })); t.flipY = false; t.generateMipmaps = true; t.minFilter = THREE.LinearMipmapLinearFilter; t.anisotropy = 4; t.needsUpdate = true; return t; };
let CORPO = null;

/* tela: il <canvas>; dir: cartella dei file; id: esercizio; opz.viste: 3 per i video, 1 nell'app */
export async function monta(tela, dir, id, opz = {}) {
  let R = null;
  try { return await costruisci(tela, dir, id, opz, r => { R = r; }); }
  catch (e) { if (R) { R.dispose(); R.forceContextLoss(); } throw e; }   /* un errore a metà non deve lasciare occupata la scheda video: sul telefono i posti sono pochi */
}
async function costruisci(tela, dir, id, opz, creato) {
  const v = opz.v ? '?v=' + opz.v : '';
  CORPO = CORPO || apri(dir + 'corpo.bin' + v).catch(e => { CORPO = null; throw e; });
  const [C, E] = await Promise.all([CORPO, apri(dir + (opz.zone ? 'fermo' : 'es/' + id) + '.bin' + v)]);
  /* i muscoli accesi. Dashboard (27/12): ogni zona ha la sua intensità (0-1), nell'ordine di E.zone, punto per punto. Esercizio (30/12): si accende il gruppo
     muscolare intero, come nei video, quando lo sono almeno tre punti su dieci; il disegno sta sul foglio della pelle, così il bordo cade nel solco */
  const unisci = k => { const a = E.v[k + 0], b = E.v[k + 1], u = new a.constructor(a.length + b.length); u.set(a); u.set(b, a.length); return u; };   /* i file es/ dividono corpo e pantaloncini */
  const da = C.v.da, vivi = new Uint8Array(da.length * 4), accesi = new Uint8Array(opz.zone ? 4 : C.lato * C.lato * 4);
  if (opz.zone) for (let i = 0, zo = unisci('z'); i < da.length; i++) { const z = zo[da[i]]; if (z) vivi[i * 4] = 255 * (opz.zone[E.zone[z - 1]] || 0); }
  else {
    const ng = C.nomi.length, som = [0, 1].map(() => new Float32Array(ng)), n = new Float32Array(ng), g = C.v.g, m = unisci('m'), z = C.v.zona, L = C.lato;
    for (let i = 0; i < g.length; i++) { n[g[i]]++; som[0][g[i]] += m[i * 4]; som[1][g[i]] += m[i * 4 + 1]; }
    const [uno, due] = som.map(s => s.map((x, i) => x > n[i] * 255 * .30 ? 1 : 0)), petto = C.nomi.indexOf('petto'), alto = C.nomi.indexOf('petto-alto');
    if (!uno.includes(1)) som[0].forEach((x, i) => { if (x > n[i] * 255 * .12) uno[i] = 1; });   /* muscoli piccoli o coperti (collo, soleo): basta meno, altrimenti non si accenderebbe niente */
    for (const l of [uno, due]) l[ng - 1] = l[petto] || l[alto]; due.forEach((_, i) => { if (uno[i]) due[i] = 0; });
    for (let y = 1; y < L - 1; y++) for (let x = 1; x < L - 1; x++) { const o = y * L + x; if (z[o] === 255) continue; let a = 0, b = 0, q = 0; for (let v = -L; v <= L; v += L) for (let h = -1; h < 2; h++) { const k = z[o + v + h]; if (k < 255) { q++; a += uno[k]; b += due[k]; } } accesi[o * 4] = 255 * a / q; accesi[o * 4 + 1] = 255 * b / q; accesi[o * 4 + 2] = 255 * /^gluteo/.test(C.nomi[z[o]]); }
  }
  const foglio = new THREE.DataTexture(accesi, opz.zone ? 1 : C.lato, opz.zone ? 1 : C.lato); foglio.magFilter = THREE.LinearFilter; foglio.minFilter = THREE.LinearMipmapLinearFilter; foglio.generateMipmaps = true; foglio.needsUpdate = true;
  const viste = opz.viste || 1, R = new THREE.WebGLRenderer({ canvas: tela, antialias: !opz.leggero, preserveDrawingBuffer: !!opz.registra, powerPreference: opz.leggero ? 'default' : 'high-performance' }); creato(R);
  R.shadowMap.enabled = true; R.shadowMap.type = THREE.PCFShadowMap; R.shadowMap.autoUpdate = false; R.setScissorTest(true);
  const S = new THREE.Scene(), gira = new THREE.Group(); S.add(gira); S.background = new THREE.Color(.004, .018, .06); R.toneMapping = THREE.CustomToneMapping; R.toneMappingExposure = .92;

  /* ---------- corpo ---------- */
  const nb = E.nb, NB = Math.max(nb, C.nb || 0), [rilievo, solchi] = await Promise.all([mappa(C.v.nor), mappa(C.v.sol)]), comuni = { rilievo: { value: rilievo }, solchi: { value: solchi }, foglio: { value: foglio }, stretto: { value: 1 }, lato: { value: opz.zone ? 0 : C.lati[id] || 0 }, oq: { value: new Float32Array(NB * 4) }, od: { value: new Float32Array(NB * 4) }, tcp: { value: null }, tcn: { value: null }, pelle: { value: 0 } };
  /* 28/12: la pelle simulata di spalla e gomito, su punti di controllo (campione/app3d.py). Arriva dopo, quando l'esercizio è già sullo schermo; se manca la rete si vede il corpo senza */
  let PEL = null;
  if (E.pel) { const arriva = apri(dir + 'pel/' + id + '.bin' + v).then(p => { const h = Math.ceil(p.n / 64), fa = () => { const t = new THREE.DataTexture(new Float32Array(64 * h * 4), 64, h, THREE.RGBAFormat, THREE.FloatType); return t; }; comuni.tcp.value = fa(); comuni.tcn.value = fa(); PEL = p; comuni.pelle.value = 1; }).catch(() => {}); if (opz.registra) await arriva; }
  const TESTA = `attribute vec4 ossoI,ossoW,fibra,acceso;attribute vec2 foglioUv;attribute vec3 corrP,corrN;attribute vec4 ctrI,ctrW;uniform highp sampler2D tcp,tcn;uniform float pelle;vec3 kP,kN;uniform vec4 oq[${NB}],od[${NB}];varying vec3 vFib,vRip,vA,vB;varying vec2 vF;varying float vViva;vec4 Bq,Bd;
    void lega(){ ivec4 i=ivec4(ossoI+.5); vec4 a=oq[i.x]; Bq=a*ossoW.x; Bd=od[i.x]*ossoW.x; float s;
      s=dot(oq[i.y],a)<0.?-ossoW.y:ossoW.y; Bq+=oq[i.y]*s; Bd+=od[i.y]*s; s=dot(oq[i.z],a)<0.?-ossoW.z:ossoW.z; Bq+=oq[i.z]*s; Bd+=od[i.z]*s; s=dot(oq[i.w],a)<0.?-ossoW.w:ossoW.w; Bq+=oq[i.w]*s; Bd+=od[i.w]*s;
      float l=length(Bq); Bq/=l; Bd/=l;
      kP=vec3(0.); kN=vec3(0.); if(pelle>.5) for(int c=0;c<4;c++){ int n=int(ctrI[c]+.5); ivec2 u=ivec2(n%64,n/64); kP+=ctrW[c]*texelFetch(tcp,u,0).xyz; kN+=ctrW[c]*texelFetch(tcn,u,0).xyz; } }
    vec3 ruota(vec3 v){ return v+2.*cross(Bq.xyz,cross(Bq.xyz,v)+Bq.w*v); }\n`;
  const POS = 'vec3 q0=position*2.+corrP+kP; vec3 transformed=ruota(q0)+2.*(Bq.w*Bd.xyz-Bd.w*Bq.xyz+cross(Bq.xyz,Bd.xyz)); transformed.z=max(transformed.z,.001); vFib=fibra.xyz*256.; vF=foglioUv; vRip=position*2.; vViva=acceso.x; vA=normalMatrix*ruota(vec3(1.,0.,0.)); vB=normalMatrix*ruota(vec3(0.,1.,0.));';
  /* 28/12: la pelle simulata (campione/lat_3d.py). Pochi modi sommati punto per punto, solo dove servono; gli esercizi che non li hanno restano come prima */
  let CORR = null;
  const correggi = (j, w) => {
    if (PEL) { const P = comuni.tcp.value.image.data, N = comuni.tcn.value.image.data, n = PEL.n, cp = PEL.v.cp, cn = PEL.v.cn; P.fill(0); N.fill(0);
      for (let i = 0; i < PEL.C[0].length; i++) { let a = 0, b = 0; for (let k = 0; k < 4; k++) { a += PEL.C[j[k]][i] * w[k]; b += PEL.D[j[k]][i] * w[k]; } a /= 32767; b /= 127;
        for (let q = 0, o = i * n * 3, d = 0; q < n; q++, o += 3, d += 4) { P[d] += cp[o] * a; P[d + 1] += cp[o + 1] * a; P[d + 2] += cp[o + 2] * a; N[d] += cn[o] * b; N[d + 1] += cn[o + 1] * b; N[d + 2] += cn[o + 2] * b; } }
      comuni.tcp.value.needsUpdate = comuni.tcn.value.needsUpdate = true; } if (CORR) { const { P, N } = CORR; P.fill(0); N.fill(0); for (const c of CORR.parti) { const m = c.C[0].length;
    for (let i = 0; i < m; i++) { let a = 0, b = 0; for (let k = 0; k < 4; k++) { a += c.C[j[k]][i] * w[k]; b += c.D[j[k]][i] * w[k]; } a /= 32767; b /= 127;
      for (let v = 0; v < c.ci.length; v++) { const d = c.ci[v] * 3, o = (i * c.h + c.qui[v]) * 3; P[d] += c.cp[o] * a; P[d + 1] += c.cp[o + 1] * a; P[d + 2] += c.cp[o + 2] * a; N[d] += c.cn[o] * b; N[d + 1] += c.cn[o + 1] * b; N[d + 2] += c.cn[o + 2] * b; } } }
    CORR.aP.needsUpdate = CORR.aN.needsUpdate = true; } };
  {
    const g = new THREE.BufferGeometry(), V = C.v, at = (n, x, norm, d = 4) => g.setAttribute(n, new THREE.BufferAttribute(x, d, norm));
    at('position', V.p, true); at('normal', V.n, true); at('fibra', V.f, true); at('foglioUv', V.uv, true, 2); at('ossoI', V.i, false); at('ossoW', V.w, true); at('acceso', vivi, true); at('ctrI', V.ki, false); at('ctrW', V.kw, true);
    if (E.corr) {   /* lat-machine: la correzione è scritta sui punti vecchi e va a tutti i nuovi che ne discendono */
      const P = new Float32Array(da.length * 3), N = new Float32Array(da.length * 3), aP = new THREE.BufferAttribute(P, 3).setUsage(THREE.DynamicDrawUsage), aN = new THREE.BufferAttribute(N, 3).setUsage(THREE.DynamicDrawUsage), n0 = E.v.m0.length / 4; g.setAttribute('corrP', aP); g.setAttribute('corrN', aN);
      CORR = { P, N, aP, aN, parti: [0, 1].map(k => { const dove = new Map(), ci = [], qui = []; E.v['ci' + k].forEach((x, i) => dove.set(x + k * n0, i)); da.forEach((x, i) => { if (dove.has(x)) { ci.push(i); qui.push(dove.get(x)); } });
        return { ci, qui, h: E.v['ci' + k].length, cp: E.v['cp' + k], cn: E.v['cn' + k], C: E.corr[k][0], D: E.corr[k][1] }; }) };
    }
    g.setIndex(new THREE.BufferAttribute(V.t, 1));
    /* la pelle bianca lucida e i pantaloncini dei video (pelle_bianca in campione/scena_lezione.py): stesse misure e stessi colori, tranne il rosso, più cupo perché qui la resa lo schiarisce */
    const m = new THREE.MeshStandardMaterial({ roughness: .30, envMapIntensity: .75 });
    m.onBeforeCompile = s => {
      Object.assign(s.uniforms, comuni);
      s.vertexShader = TESTA + s.vertexShader.replace('#include <beginnormal_vertex>', 'lega(); vec3 objectNormal=ruota(normalize(normalize(normal)+corrN+kN));').replace('#include <begin_vertex>', POS);
      s.fragmentShader = 'varying vec3 vFib,vRip,vA,vB;varying vec2 vF;varying float vViva;uniform sampler2D rilievo,solchi,foglio;uniform float stretto,lato;\n' + RUMORE + '\n' + s.fragmentShader
        .replace('#include <color_fragment>', `vec3 mz=smoothstep(.42,.64,texture2D(foglio,vF).rgb); if(lato!=0.) mz.xy*=smoothstep(-.003,.001,vRip.x*lato);   /* esercizi a un braccio o a una gamba: solo il lato che lavora (campione/lati.json) */ float fo=max(mz.x,vViva),li=mz.y*(1.-fo),pie=texture2D(solchi,vF).r,dentro=1.-pie,fr=.5;
          if(max(fo,li)>.002) fr=.5+(gn(vFib*1.5)+.25*gn(vFib*3.+7.))*.75*(1.-smoothstep(.5,1.6,length(fwidth(vFib))));
          float fi=clamp((fr-.36)/.30,0.,1.); vec3 rosso=mix(vec3(.25,.004,.007),vec3(.74,.030,.038),fi); rosso=mix(rosso,vec3(.95,.42,.36),pow(fi,5.)*.45*dentro); rosso=mix(rosso,vec3(.16,.004,.006),pie*.85);
          vec3 pe=mix(vec3(.80,.82,.86),vec3(.30,.34,.44),pie*.30); pe=mix(pe,rosso,li*.42); pe=mix(pe,mix(vec3(.80,.36,.33),rosso,stretto),fo);
          float orlo=vRip.x>.27||vRip.x<-.27||(abs(vRip.x)>.215&&vRip.y<-.10)?-1.:min(.968-vRip.z,vRip.z-.712),px=fwidth(vRip.z)*.7+1e-5,calz=smoothstep(-px,px,orlo),banda=calz*smoothstep(-px,px,vRip.z-.934),cuc=(1.-smoothstep(.0009,.0009+px,abs(orlo-.012)))*(1.-banda);
          vec3 tela=mix(vec3(.011,.011,.013),vec3(.040,.043,.050),banda); tela=mix(tela,vec3(.05,.052,.06),cuc*.8); tela=mix(tela,vec3(.30,.012,.014),max(max(mz.x,mz.y*.5)*mz.z,vViva)*.55);
          diffuseColor.rgb=mix(pe,tela,calz);`)
        .replace('#include <roughnessmap_fragment>', 'float roughnessFactor=mix(roughness,.78,calz);')
        .replace('#include <normal_fragment_maps>', `{ vec3 d=texture2D(rilievo,vF).rgb*2.-1.; normal=normalize(normal+d.x*vA+d.y*vB+d.z*cross(vA,vB));
          float h=fr*.0014*dentro*fo*(1.-calz)*(1.-smoothstep(.25,.9,length(fwidth(vFib)))); vec3 sx=dFdx(-vViewPosition),sy=dFdy(-vViewPosition),r1=cross(sy,normal),r2=cross(normal,sx); float de=dot(sx,r1);
          normal=normalize(abs(de)*normal-sign(de)*(dFdx(h)*r1+dFdy(h)*r2)); }`);
    };
    const me = new THREE.Mesh(g, m); me.castShadow = me.receiveShadow = true; me.frustumCulled = false;
    me.customDepthMaterial = new THREE.MeshDepthMaterial({ depthPacking: THREE.RGBADepthPacking });
    me.customDepthMaterial.onBeforeCompile = s => { Object.assign(s.uniforms, comuni); s.vertexShader = TESTA + s.vertexShader.replace('#include <begin_vertex>', 'lega(); ' + POS.slice(0, POS.indexOf('vFib'))); };
    gira.add(me);
  }

  /* ---------- tempo: posa fra due pose vicine, curva morbida ---------- */
  const NP = E.np, ciclo = E.ciclo, qo = E.v.q, to = E.v.t;
  const vicini = x => { let f = ciclo ? ((x % 1) + 1) % 1 * NP : x * (NP - 1), i = Math.min(Math.floor(f), ciclo ? NP - 1 : NP - 2); f -= i;
    const w = [.5 * (-f + 2 * f * f - f ** 3), .5 * (2 - 5 * f * f + 3 * f ** 3), .5 * (f + 4 * f * f - 3 * f ** 3), .5 * (-f * f + f ** 3)], j = [i - 1, i, i + 1, i + 2].map(k => ciclo ? (k + NP) % NP : Math.max(0, Math.min(NP - 1, k))); return [j, w]; };
  function ossa(x) {
    const [j, w] = vicini(x), Q = comuni.oq.value, D = comuni.od.value; correggi(j, w);
    for (let b = 0; b < nb; b++) {
      const q = [0, 0, 0, 0], t = [0, 0, 0], r = (j[1] * nb + b) * 4;
      for (let k = 0; k < 4; k++) { const o = (j[k] * nb + b) * 4, p = (j[k] * nb + b) * 3; let s = 0; for (let c = 0; c < 4; c++) s += qo[o + c] * qo[r + c]; s = s < 0 ? -w[k] : w[k];
        for (let c = 0; c < 4; c++) q[c] += qo[o + c] / 32767 * s; for (let c = 0; c < 3; c++) t[c] += to[p + c] / 32767 * 4 * w[k]; }
      const l = Math.hypot(...q); for (let c = 0; c < 4; c++) Q[b * 4 + c] = q[c] /= l;
      D[b * 4] = .5 * (t[0] * q[3] + t[1] * q[2] - t[2] * q[1]); D[b * 4 + 1] = .5 * (-t[0] * q[2] + t[1] * q[3] + t[2] * q[0]); D[b * 4 + 2] = .5 * (t[0] * q[1] - t[1] * q[0] + t[2] * q[3]); D[b * 4 + 3] = -.5 * (t[0] * q[0] + t[1] * q[1] + t[2] * q[2]);
    }
    for (let b = nb; b < NB; b++) for (const A of [Q, D]) A.copyWithin(b * 4, C.dita[b - nb] * 4, C.dita[b - nb] * 4 + 4);   /* 31/12: file es/ scritti prima dell'osso delle dita: le dita seguono il piede */
  }

  /* ---------- attrezzi ---------- */
  const M = (c, r, m = 0) => new THREE.MeshStandardMaterial({ color: new THREE.Color(...c), roughness: r, metalness: m });
  const MAT = { ferro: M([.075, .080, .090], .30), cromo: M([.78, .78, .79], .16, 1), acciaio: M([.56, .57, .58], .22, 1), pesi: M([.012, .012, .014], .5), gomma: M([.010, .010, .011], .62), pelle: M([.012, .012, .014], .42), corda: M([.05, .05, .055], .85), cavo: M([.02, .02, .022], .42), elastico: M([.03, .10, .55], .42), legno: M([.03, .03, .035], .42), palla: M([.03, .07, .22], .42), sacco: M([.03, .03, .035], .85) }; for (const k of ['gomma', 'pesi', 'pelle', 'ferro']) MAT[k].envMapIntensity = .5;
  const tornio = (r, l, m, b = .004) => {   /* cilindro lungo x, centrato, con gli spigoli smussati */
    b = Math.min(b, r * .4, l * .4); const p = [[0, 0], [r - b, 0], [r - b * .29, b * .29], [r, b], [r, l - b], [r - b * .29, l - b * .29], [r - b, l], [0, l]].map(v => new THREE.Vector2(...v)), g = new THREE.LatheGeometry(p, 48).toNonIndexed();
    g.computeVertexNormals(); const n = g.attributes.normal, q = g.attributes.position;
    for (let i = 0; i < q.count; i++) { const a = Math.hypot(q.getX(i), q.getZ(i)); if (a > r - 1e-5 && Math.abs(n.getY(i)) < .1) n.setXYZ(i, q.getX(i) / a, 0, q.getZ(i) / a); }
    g.translate(0, -l / 2, 0); g.rotateZ(-Math.PI / 2); return new THREE.Mesh(g, MAT[m]);
  };
  const cassa = ([x, y, z], m) => {   /* scatola con gli spigoli arrotondati */
    const b = Math.min(.02, x * .3, y * .3, z * .3), g = new THREE.BoxGeometry(x, y, z, 8, 8, 8), p = g.attributes.position, n = g.attributes.normal, v = new THREE.Vector3(), c = new THREE.Vector3(), h = [x / 2 - b, y / 2 - b, z / 2 - b];
    const agg = (u, d) => { const s = Math.round((u / d + .5) * 8), t = [0, .12, .35, .7, 1, 1.3, 1.65, 1.88, 2][s] - 1, e = d / 2 - b; return Math.abs(t) >= 1 ? Math.sign(t) * d / 2 : Math.abs(t) > .8 ? Math.sign(t) * (e + b * .71) : Math.abs(t) > .6 ? Math.sign(t) * e : t * e; };
    for (let i = 0; i < p.count; i++) { v.set(agg(p.getX(i), x), agg(p.getY(i), y), agg(p.getZ(i), z)); c.set(...['x', 'y', 'z'].map((k, j) => Math.max(-h[j], Math.min(h[j], v[k])))); v.sub(c); if (v.lengthSq() > 1e-12) { v.normalize(); n.setXYZ(i, v.x, v.y, v.z); v.multiplyScalar(b).add(c); p.setXYZ(i, v.x, v.y, v.z); } }
    return new THREE.Mesh(g, MAT[m]);
  };
  const gruppo = l => { const g = new THREE.Group(); l.forEach(([m, x]) => { m.position.x = x; g.add(m); }); return g; };
  const disco = (r, g) => [tornio(r, g, 'gomma', .008), tornio(r * .8, g + .003, 'gomma'), tornio(.045, g + .004, 'cromo', .002)];
  const PEZZI = {
    scat: (d, m) => cassa(d, m === 'gomma' && Math.min(...d) > .03 && [...d].sort((a, b) => a - b)[1] > .15 ? 'pelle' : m), cil: ([r, l], m) => r < .15 || l > .08 || m !== 'gomma' ? tornio(r, l, m === 'gomma' && r > .04 && r < .12 && l > .15 ? 'pelle' : m) : gruppo(disco(r, l).map(q => [q, 0])), sfera: ([r], m) => new THREE.Mesh(new THREE.SphereGeometry(r, 48, 32), MAT[m]),
    tubo: ([r], m) => { const g = new THREE.CylinderGeometry(r, r, 1, 20); g.rotateZ(-Math.PI / 2); return new THREE.Mesh(g, MAT[m]); },
    bil: ([carico]) => { const l = [[tornio(.0145, 1.32, 'acciaio', .001), 0]]; for (const s of [1, -1]) { l.push([tornio(.034, .02, 'cromo'), s * .665], [tornio(.025, .345, 'cromo'), s * .8475]);
      (carico > 1 ? [[.700, .225, .045], [.745, .200, .035]] : carico ? [[.697, .150, .040], [.740, .150, .040], [.777, .110, .028]] : []).forEach(([x, r, g]) => disco(r, g).forEach(q => l.push([q, s * x]))); } return gruppo(l); },
    man: () => { const l = [[tornio(.0145, .15, 'cromo', .001), 0]]; for (const s of [1, -1]) { let x = .071; for (const [r, g] of [[.062, .024], [.062, .022], [.050, .020]]) { l.push([tornio(r, g, 'gomma', .005), s * (x + g / 2)]); x += g + .0025; } l.push([tornio(.022, .010, 'cromo', .002), s * (x + .005)]); } return gruppo(l); },
    pila: ([w, d, n, h], m) => { const g = new THREE.Group(), q = new THREE.BoxGeometry(w, d, h - .007), o = new THREE.InstancedMesh(q, MAT[m], n), t = new THREE.Matrix4(); for (let i = 0; i < n; i++) o.setMatrixAt(i, t.makeTranslation(0, 0, (i + .5) * h)); o.frustumCulled = false; g.add(o); return g; },
    kb: () => { const g = new THREE.Group(), a = new THREE.Mesh(new THREE.TorusGeometry(.055, .0145, 16, 40), MAT.acciaio), p = new THREE.Mesh(new THREE.SphereGeometry(.085, 40, 28), MAT.pesi); a.rotation.x = Math.PI / 2; a.position.z = -.055; p.position.z = -.165; g.add(a, p); return g; }
  };
  const grande = tr => PESANTI.test(id) && Math.min(...tr.map(x => x[2])) >= .223, ATT = E.att.map(([tipo, dim, mat, tr]) => { const o = PEZZI[tipo](tipo !== 'bil' ? dim : opz.vuoto ? [0] : dim[0] === 1 && grande(tr) ? [2] : dim, mat); o.traverse(x => { x.castShadow = x.receiveShadow = true; }); gira.add(o); return { o, tr, tubo: tipo === 'tubo' }; });
  const X = new THREE.Vector3(1, 0, 0), va = new THREE.Vector3(), vb = new THREE.Vector3();
  function attrezzi(x, primo) {
    const [j, w] = vicini(x);
    for (const { o, tr, tubo } of ATT) {
      if (tr.length === 1 && !primo) continue;
      const v = tr.length === 1 ? tr[0].slice() : tr[0].map((_, c) => j.reduce((s, k, i) => s + tr[k][c] * w[i] * (c > 2 && !tubo && tr[k].slice(3).reduce((d, y, e) => d + y * tr[j[1]][e + 3], 0) < 0 ? -1 : 1), 0));
      if (tubo) { va.set(v[0], v[1], v[2]); vb.set(v[3], v[4], v[5]); o.position.copy(va).add(vb).multiplyScalar(.5); vb.sub(va); const l = vb.length() || .001; o.scale.x = l; o.quaternion.setFromUnitVectors(X, vb.divideScalar(l)); }
      else { o.position.set(v[0], v[1], v[2]); o.quaternion.set(v[3], v[4], v[5], v[6]).normalize(); }
    }
  }

  /* ---------- fondale e luci (come nei video: blu notte, chiaro all'orizzonte, tappeto nero che prende le ombre) ---------- */
  const prof = [0, 1.5, 3, 4, 5, 5.6, 6].map(r => [r, 0]); for (let k = 0; k < 14; k++) { const x = .1 + (Math.PI / 2 - .1) * k / 13; prof.push([6 + 3 * Math.sin(x), 3 - 3 * Math.cos(x)]); } prof.push([9, 5], [9, 14]);
  const mira = E.mira, bx = viste === 1 && E.att.some(x => x[0] === 'bil') ? [Math.max(E.box[0], 1), E.box[1], E.box[2]] : E.box, fondo = new THREE.Mesh(new THREE.LatheGeometry(prof.map(p => new THREE.Vector2(...p)), 96), new THREE.MeshBasicMaterial({ side: THREE.DoubleSide, vertexColors: true, toneMapped: false }));
  { const q = fondo.geometry.attributes.position, c = new Float32Array(q.count * 3), SU = [[0, [38, 78, 146]], [4, [42, 86, 160]], [5.8, [62, 112, 190]], [6.4, [42, 96, 176]], [7.1, [18, 62, 120]], [8.2, [11, 42, 80]], [23, [8, 35, 68]]].map(([d, k]) => [d, new THREE.Color().setRGB(...k.map(x => x / 255), THREE.SRGBColorSpace).toArray()]);
    for (let i = 0; i < q.count; i++) { const d = Math.hypot(q.getX(i), q.getZ(i)) + q.getY(i), k = Math.max(0, SU.findIndex(x => x[0] > d) - 1), [a, u] = SU[k], [b, v] = SU[k + 1], f = Math.min(1, (d - a) / (b - a)); for (let n = 0; n < 3; n++) c[i * 3 + n] = u[n] + (v[n] - u[n]) * f; } fondo.geometry.setAttribute('color', new THREE.BufferAttribute(c, 3)); }
  fondo.rotation.x = Math.PI / 2; fondo.position.z = -.012; S.add(fondo); gira.position.set(-mira[0], -mira[1], 0);
  const tappeto = cassa([Math.max(2.3, 2 * E.box[0] + .5), Math.max(2.5, 2 * E.box[1] + .5), .012], 'gomma'); tappeto.material = new THREE.MeshLambertMaterial({ color: new THREE.Color(.016, .018, .021) }); tappeto.position.set(mira[0], mira[1], -.0062); tappeto.receiveShadow = true; gira.add(tappeto);
  const perno = new THREE.Group(); S.remove(gira); perno.add(gira); S.add(perno);   /* si gira attorno al corpo, non all'origine */
  /* le luci girano insieme al punto di vista dell'esercizio */
  const verso = (da, su, dist) => { const a = ((viste === 3 ? E.vb + 45 : E.g) + da) * Math.PI / 180, e = su * Math.PI / 180; return [Math.sin(a) * Math.cos(e) * dist, -Math.cos(a) * Math.cos(e) * dist, Math.sin(e) * dist]; }, cz = Math.min(.95, mira[2] + .1);
  const LUCI = LUM.map(([da, su, dist, e, dim, c]) => { const p = verso(da, su, dist), l = new THREE.SpotLight(new THREE.Color(...c), e, 0, 1.25, .6, 2); l.position.set(p[0], p[1], p[2] + cz); l.target.position.set(0, 0, cz); S.add(l, l.target); l.base = l.position.clone(); l.dim = dim;
    l.shadow.camera.near = 1; l.shadow.camera.far = 9; l.shadow.focus = .42; l.shadow.bias = -.0006; l.shadow.normalBias = .007; l.shadow.radius = 4; return l; });
  LUCI.forEach((l, i) => { l.castShadow = !!opz.registra || i < 2; const m = opz.registra ? 2048 : opz.leggero ? 512 : 1024; l.shadow.mapSize.set(m, m); });
  {   /* i riflessi: pannelli luminosi in una stanza blu, calcolati una volta sola all'apertura */
    const st = new THREE.Scene(), pm = new THREE.PMREMGenerator(R); st.background = new THREE.Color(.012, .030, .085);
    for (const [da, su, w, h, f, c] of [[-52, 50, 1.6, 1.6, 9, [1, .98, .95]], [60, 14, 2.6, 2.6, 1.5, [.62, .78, 1]], [138, 26, 1, 2.6, 10, [.16, .40, 1]], [-142, 20, 1, 2.6, 8, [.20, .48, 1]], [0, 86, 2.6, 2.6, 1.6, [.75, .85, 1]]]) { const p = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ color: new THREE.Color(...c).multiplyScalar(f), side: THREE.DoubleSide })); p.position.set(...verso(da, su, 3.4)); p.lookAt(0, 0, 0); st.add(p); }
    S.environment = pm.fromScene(st, .02).texture; pm.dispose();
  }

  /* ---------- inquadratura: il riquadro del movimento sta sempre tutto dentro ---------- */
  const mezzo = Math.atan(12 / 70), CAM = Array.from({ length: viste }, () => { const c = new THREE.PerspectiveCamera(2 * mezzo * 180 / Math.PI, 1, .3, 40); c.up.set(0, 0, 1); return c; });
  let yaw = 0, alza = opz.registra ? 6 : 8, zoom = opz.zone ? 1.14 : 1, W = 0, H = 0, primo = true;
  const lontano = (g, asp) => { const lar = opz.gira || viste === 1 ? Math.hypot(bx[0], bx[1]) * .92 : Math.abs(Math.cos(g)) * bx[0] + Math.abs(Math.sin(g)) * bx[1], pro = Math.hypot(bx[0], bx[1]) * .5; return Math.max(2.6, Math.max(lar / (Math.tan(mezzo) * asp), (bx[2] + .10) / Math.tan(mezzo)) * 1.08 + pro); };
  function misura(w, h, dpr) { W = w; H = h; R.setPixelRatio(dpr || Math.min(devicePixelRatio || 1, opz.leggero ? 1 : 1.75)); R.setSize(w, h, false); }
  function disegna(t) {
    ossa(t); attrezzi(t, primo); primo = false; const f = E.ciclo ? .5 : E.conc ? t : t; comuni.stretto.value = E.conc ? dolce(Math.min(1, .12 + 1.1 * f)) : 1; if (C.lati[id] === 2 && !opz.zone) { const m = Math.sin(2 * Math.PI * t); comuni.lato.value = m < 0 ? -1 : 1; comuni.stretto.value = dolce(Math.min(1, .12 + 1.1 * Math.abs(m))); }   /* 2 = a braccia alternate: si accende quella che sale */   /* rosa quando il muscolo è allungato, rosso quando è contratto */ perno.rotation.z = yaw; R.shadowMap.needsUpdate = true;
    CAM.forEach((c, i) => { const g = (viste === 3 ? E.vb + i * 45 : E.g) * Math.PI / 180, e = alza * Math.PI / 180, x0 = Math.round(W * i / viste), x1 = Math.round(W * (i + 1) / viste), asp = (x1 - x0) / H, dl = lontano(g, asp) / zoom, d = Math.min(7.8, dl), z = Math.max(mira[2], .12);
      c.position.set(Math.sin(g) * Math.cos(e) * d, -Math.cos(g) * Math.cos(e) * d, Math.max(.06, z + Math.sin(e) * d)); c.lookAt(0, 0, z); c.aspect = asp; c.fov = 2 * Math.atan(Math.tan(mezzo) * dl / d) * 180 / Math.PI;   /* oltre 7,8 m si allarga l'obiettivo: il fondale finisce a 9 */ c.updateProjectionMatrix(); R.setViewport(x0, 0, x1 - x0, H); R.setScissor(x0, 0, x1 - x0, H); R.render(S, c); });
  }
  const [G1, F1, G2, F2] = E.dur, GIRO = E.ciclo ? G1 : G1 + F1 + G2 + F2;
  const quando = f => { f = ((f % GIRO) + GIRO) % GIRO; return E.ciclo ? f / GIRO : f < G1 ? dolce(f / G1) : f < G1 + F1 ? 1 : f < G1 + F1 + G2 ? 1 - dolce((f - G1 - F1) / G2) : 0; };

  /* ---------- registrazione: ogni fotogramma e' la media di piu' passate con le lampade spostate (ombre morbide) ---------- */
  if (opz.registra) return { giro: GIRO, quando, foto(t, w, h, passate, y = 0, su = 6) {
    misura(w, h, 1); yaw = y; alza = su; const gl = R.getContext(), px = new Uint8Array(w * h * 4), som = new Float32Array(w * h * 4), lar = Math.round(w / viste);
    for (let k = 0; k < passate; k++) {
      LUCI.forEach((l, j) => { const a = k * 2.399963 + j, r = l.dim * .5 * Math.sqrt((k + .5) / passate), n = l.base.clone().sub(l.target.position).normalize(), x = new THREE.Vector3(0, 0, 1).cross(n).normalize(), v = n.clone().cross(x); l.position.copy(l.base).addScaledVector(x, r * Math.cos(a)).addScaledVector(v, r * Math.sin(a)); });
      CAM.forEach(c => c.setViewOffset(lar, h, ((k * .7549) % 1) - .5, ((k * .5698) % 1) - .5, lar, h)); disegna(t); gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px); for (let i = 0; i < som.length; i++) som[i] += px[i];
    }
    const c = document.createElement('canvas'); c.width = w; c.height = h; const x = c.getContext('2d'), im = x.createImageData(w, h); for (let r = 0; r < h; r++) for (let i = 0; i < w * 4; i++) im.data[(h - 1 - r) * w * 4 + i] = Math.round(som[r * w * 4 + i] / passate);
    x.putImageData(im, 0, 0); return c.toDataURL('image/jpeg', .95).slice(23);
  }, chiudi() { R.dispose(); R.forceContextLoss(); } };

  /* ---------- dal vivo ---------- */
  let f = 0, ferma = matchMedia('(prefers-reduced-motion: reduce)').matches, vel = 1, prima = 0, sporca = true, vivo = true, visto = true;
  const dita = new Map(); let presa = 0;
  const muovi = (x, y) => { yaw += x * .0085; alza = Math.max(-4, Math.min(85, alza + y * .22)); sporca = true; };
  tela.style.touchAction = 'none';
  tela.onpointerdown = e => { dita.set(e.pointerId, [e.clientX, e.clientY]); tela.setPointerCapture(e.pointerId); presa = 0; };
  tela.onpointermove = e => { const p = dita.get(e.pointerId); if (!p) return; const x = e.clientX - p[0], y = e.clientY - p[1]; dita.set(e.pointerId, [e.clientX, e.clientY]);
    if (dita.size === 1) muovi(x, y); else { const [a, b] = [...dita.values()], d = Math.hypot(a[0] - b[0], a[1] - b[1]); if (presa) { zoom = Math.max(.7, Math.min(3, zoom * d / presa)); sporca = true; } presa = d; } };
  tela.onpointerup = tela.onpointercancel = e => { dita.delete(e.pointerId); presa = 0; };
  tela.onwheel = e => { e.preventDefault(); zoom = Math.max(.7, Math.min(3, zoom * Math.exp(-e.deltaY * .0012))); sporca = true; };
  tela.onkeydown = e => { const k = { ArrowLeft: [-14, 0], ArrowRight: [14, 0], ArrowUp: [0, -20], ArrowDown: [0, 20] }[e.key]; if (k) { e.preventDefault(); muovi(...k); } };
  const mis = () => { const r = tela.getBoundingClientRect(); if (r.width && r.height) { misura(Math.round(r.width), Math.round(r.height)); sporca = true; } };
  const ro = new ResizeObserver(mis); ro.observe(tela); mis();
  const io = new IntersectionObserver(v => { visto = v[0].isIntersecting; }); io.observe(tela);
  const chiudi = () => { if (!vivo) return; vivo = false; ro.disconnect(); io.disconnect(); S.traverse(o => { if (o.geometry) o.geometry.dispose(); }); R.dispose(); R.forceContextLoss(); };
  const passo = ora => {
    if (!vivo) return; if (!tela.isConnected) return chiudi();   /* cambiata pagina: si libera la scheda video */
    const dt = Math.min(.1, (ora - prima) / 1000 || 0); prima = ora;
    if (visto && !document.hidden) { if (!ferma) { f += dt * 30 * vel; sporca = true; } if (sporca && W) { disegna(quando(f)); sporca = false; } }
    requestAnimationFrame(passo);
  };
  tela.addEventListener('webglcontextlost', () => { if (vivo) { chiudi(); if (opz.perso) opz.perso(); } });   /* Android può spegnere il 3D quando l'app va in secondo piano */
  requestAnimationFrame(passo);
  return { viva: () => vivo, pausa(v) { ferma = v === undefined ? !ferma : v; return ferma; }, ferma: () => ferma, lento(v) { vel = v ? .4 : 1; }, dritto() { yaw = 0; alza = 8; zoom = 1; sporca = true; }, chiudi,
    tempo(n) { const g = R.getContext(), x = new Uint8Array(4), a = performance.now(); for (let i = 0; i < n; i++) { disegna(quando(i * 3)); g.readPixels(0, 0, 1, 1, g.RGBA, g.UNSIGNED_BYTE, x); } return (performance.now() - a) / n; } };
}
