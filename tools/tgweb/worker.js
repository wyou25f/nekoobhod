/**
 * NekoBС…РѕРґ В· Telegram Web relay
 * ------------------------------------------------------------------
 * Telegram Web (webk.telegram.org) РѕС‚РєСЂС‹РІР°РµС‚СЃСЏ С‚РѕР»СЊРєРѕ СЃ IP-Р°РґСЂРµСЃРѕРІ
 * Telegram, Р° РѕРЅРё РІ Р Р¤ Р·Р°Р±Р»РѕРєРёСЂРѕРІР°РЅС‹. Р­С‚РѕС‚ Worker РѕС‚РґР°С‘С‚ С‚РѕС‚ Р¶Рµ СЃР°РјС‹Р№
 * РєР»РёРµРЅС‚ СЃРѕ СЃРІРѕРµРіРѕ РґРѕРјРµРЅР° (*.workers.dev) Рё С‚СѓРЅРЅРµР»РёСЂСѓРµС‚ РµРіРѕ MTProto
 * WebSocket С‡РµСЂРµР· Cloudflare, РїРѕСЌС‚РѕРјСѓ Р±СЂР°СѓР·РµСЂ РІРѕРѕР±С‰Рµ РЅРµ С…РѕРґРёС‚ РЅР°
 * Р°РґСЂРµСЃР° Telegram.
 *
 *   Р±СЂР°СѓР·РµСЂ в†’ https://<worker>/            (СЃС‚Р°С‚РёРєР° Telegram Web)
 *   Р±СЂР°СѓР·РµСЂ в†’ wss://<worker>/__nb/<host>/  (MTProto С‡РµСЂРµР· Cloudflare)
 *
 * РќРёС‡РµРіРѕ РЅРµ Р»РѕРіРёСЂСѓРµС‚СЃСЏ, С‚РµР»Рѕ Р·Р°РїСЂРѕСЃРѕРІ РЅРµ СЃРѕС…СЂР°РЅСЏРµС‚СЃСЏ.
 */

const ORIGIN = 'webk.telegram.org';
const ORIGIN_URL = 'https://webk.telegram.org';
const HOST_RE = /^[a-z0-9-]+\.web\.telegram\.org$/i;
const PREFIX = '/__nb/';

// Р­С‚РѕС‚ РєРѕРґ РґРѕР±Р°РІР»СЏРµС‚СЃСЏ РІ РЅР°С‡Р°Р»Рѕ РєР°Р¶РґРѕР№ JS-СЃС‚СЂР°РЅРёС†С‹ Telegram Web Рё РІ HTML.
// РћРЅ РїРµСЂРµРЅР°РїСЂР°РІР»СЏРµС‚ РІСЃРµ РѕР±СЂР°С‰РµРЅРёСЏ Рє *.web.telegram.org РЅР° РЅР°С€ РґРѕРјРµРЅ,
// РїРѕСЌС‚РѕРјСѓ РєР»РёРµРЅС‚Сѓ РЅРµ РІР°Р¶РЅРѕ, РєР°Рє РёРјРµРЅРЅРѕ РѕРЅ СЃРѕР±РёСЂР°РµС‚ Р°РґСЂРµСЃР° СЃРµСЂРІРµСЂРѕРІ.
const SHIM = `(function(){try{
if(self.__nbShim)return;self.__nbShim=1;
var loc=self.location;
var RE=/(^|\\.)web\\.telegram\\.org$/i;
function fix(u){try{
var s=typeof u==='string'?u:String(u);
if(!/^(wss?|https?):/i.test(s))return u;
var x=new URL(s,loc.href);
if(!RE.test(x.hostname))return u;
if(x.host===loc.host)return u;
return x.protocol+'//'+loc.host+'${PREFIX}'+x.hostname+x.pathname+x.search;
}catch(e){return u;}}
var N= self.WebSocket;
if(N&&!N.__nb){
function NB(u,p){return p===undefined?new N(fix(u)):new N(fix(u),p);}
NB.prototype=N.prototype;
NB.CONNECTING=0;NB.OPEN=1;NB.CLOSING=2;NB.CLOSED=3;
NB.__nb=1;
self.WebSocket=NB;
}
var F=self.fetch;
if(F&&!F.__nb){
var NF=function(i,o){try{
if(typeof i==='string')i=fix(i);
else if(i instanceof URL)i=fix(i.href);
else if(i&&i.url){var n=fix(i.url);if(n!==i.url)i=new Request(n,i);}
}catch(e){}
return F.call(self,i,o);};
NF.__nb=1;
self.fetch=NF;
}
}catch(e){}})();`;

const HTML_INJECT = `<script>${SHIM}</script>`;

/** РЈР±РёСЂР°РµРј Р·Р°РіРѕР»РѕРІРєРё, РєРѕС‚РѕСЂС‹Рµ Р»РѕРјР°СЋС‚СЃСЏ РїРѕСЃР»Рµ РїРµСЂРµСЃР±РѕСЂРєРё С‚РµР»Р° РѕС‚РІРµС‚Р°. */
function cleanHeaders(headers) {
  const h = new Headers(headers);
  h.delete('content-length');
  h.delete('content-encoding');
  h.delete('etag');
  h.delete('content-security-policy');
  h.delete('content-security-policy-report-only');
  return h;
}

/** РњРѕСЃС‚ РјРµР¶РґСѓ Р±СЂР°СѓР·РµСЂРѕРј Рё WebSocket-СЃРµСЂРІРµСЂРѕРј Telegram. */
function bridgeSocket(request, target) {
  try {
  const pair = new WebSocketPair();
  const client = pair[0];
  const server = pair[1];
  server.accept();

  const proto = (request.headers.get('sec-websocket-protocol') || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

  let upstream;
  try {
    upstream = proto.length ? new WebSocket(target, proto) : new WebSocket(target);
  } catch (e) {
    try { server.close(1011, 'relay failed'); } catch (_) {}
    return new Response(`relay failed: ${String(e)}\n`, { status: 502 });
  }

  const shut = (code, reason) => {
    try { upstream.close(code, reason); } catch (_) {}
    try { server.close(code, reason); } catch (_) {}
  };

  server.addEventListener('message', (e) => {
    try { upstream.send(e.data); } catch (_) {}
  });
  upstream.addEventListener('message', (e) => {
    try { server.send(e.data); } catch (_) {}
  });
  server.addEventListener('close', (e) => shut(e.code, e.reason));
  upstream.addEventListener('close', (e) => shut(e.code, e.reason));
  server.addEventListener('error', () => shut(1011, 'client error'));
  upstream.addEventListener('error', () => shut(1011, 'upstream error'));

  return new Response(null, { status: 101, webSocket: client });
  } catch (e) {
    return new Response(`bridge error: ${String(e)}\n${e && e.stack ? e.stack : ''}\n`, { status: 502 });
  }
}

/** РџРµСЂРµРїРёСЃС‹РІР°РµРј СЂРµРґРёСЂРµРєС‚, С‡С‚РѕР±С‹ РѕРЅ РЅРµ СѓРІРѕРґРёР» Р±СЂР°СѓР·РµСЂ РЅР° Р·Р°Р±Р»РѕРєРёСЂРѕРІР°РЅРЅС‹Р№ IP. */function fixLocation(res, selfHost) {
  const loc = res.headers.get('location');
  if (!loc) return res;
  let next = loc;
  try {
    const u = new URL(loc, ORIGIN_URL);
    if (u.hostname === ORIGIN || HOST_RE.test(u.hostname)) {
      next = `https://${selfHost}${u.pathname}${u.search}`;
    }
  } catch (e) { /* РѕСЃС‚Р°РІР»СЏРµРј РєР°Рє РµСЃС‚СЊ */ }
  const headers = new Headers(res.headers);
  headers.set('location', next);
  return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
}

export default {
  async fetch(request) {
    const url = new URL(request.url);

    if (url.pathname === `${PREFIX}health`) {
      return new Response('nekobhod telegram web relay: ok\n', {
        headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' }
      });
    }

    // ---- MTProto-С‚СѓРЅРЅРµР»СЊ: /__nb/<host>.web.telegram.org/<path> ----
    if (url.pathname.startsWith(PREFIX)) {
      const rest = url.pathname.slice(PREFIX.length);
      const slash = rest.indexOf('/');
      const host = slash === -1 ? rest : rest.slice(0, slash);
      if (!HOST_RE.test(host)) {
        return new Response('bad relay target\n', { status: 400 });
      }
      const target = new URL(request.url);
      target.hostname = host;
      target.pathname = slash === -1 ? '/' : rest.slice(slash);

      const upgrade = (request.headers.get('upgrade') || '').toLowerCase();
      if (upgrade === 'websocket') {
        const wsTarget = new URL(target.toString());
        wsTarget.protocol = 'wss:';
        return bridgeSocket(request, wsTarget.toString());
      }

      const headers = new Headers(request.headers);
      headers.delete('host');
      headers.delete('referer');
      return fetch(target.toString(), {
        method: request.method,
        headers,
        body: request.method === 'GET' || request.method === 'HEAD' ? null : request.body,
        redirect: 'manual'
      });
    }

    // ---- СЃР°РјР° СЃС‚СЂР°РЅРёС†Р° Telegram Web ----
    const target = new URL(request.url);
    target.hostname = ORIGIN;
    target.protocol = 'https:';

    const headers = new Headers(request.headers);
    headers.delete('host');
    headers.set('referer', `${ORIGIN_URL}/`);
    const plain = url.pathname === '/' || /\.(js|html|css|json)$/i.test(url.pathname);
    if (plain) headers.set('accept-encoding', 'identity');

    const res = await fetch(target.toString(), {
      method: request.method,
      headers,
      body: request.method === 'GET' || request.method === 'HEAD' ? null : request.body,
      redirect: 'manual'
    });

    if (res.status >= 300 && res.status < 400) {
      return fixLocation(res, url.host);
    }

    const type = (res.headers.get('content-type') || '').toLowerCase();

    if (type.includes('javascript')) {
      const code = await res.text();
      const out = new Response(`${SHIM}\n${code}`, {
        status: res.status,
        headers: cleanHeaders(res.headers)
      });
      out.headers.set('content-type', 'application/javascript; charset=utf-8');
      return out;
    }

    if (type.includes('text/html')) {
      let html = await res.text();
      if (html.includes('<head>')) {
        html = html.replace('<head>', `<head>${HTML_INJECT}`);
      } else {
        html = `${HTML_INJECT}${html}`;
      }
      const out = new Response(html, {
        status: res.status,
        headers: cleanHeaders(res.headers)
      });
      out.headers.set('content-type', 'text/html; charset=utf-8');
      return out;
    }

    return new Response(res.body, {
      status: res.status,
      statusText: res.statusText,
      headers: res.headers
    });
  }
};
