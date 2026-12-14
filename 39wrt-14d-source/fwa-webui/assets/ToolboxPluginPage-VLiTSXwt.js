import{d as W,ai as B,w as g,o as F,a as I,f as w,c as b,h as P,u as S,O as C,l as M,y as N,B as V,t as p,r as x,i as z,aH as G,G as O,aI as H,aJ as R,_ as J}from"./index-BEZMIwar.js";import{_ as U}from"./StatusCard.vue_vue_type_script_setup_true_lang-0UyiWSEG.js";const $=`/* FWA Toolbox API v1: runs only in the plugin's opaque-origin iframe. */
(() => {
  let channel, origin, serial = 0, context = {}, resolveReady;
  const requests = new Map(), listeners = new Set();
  const ready = new Promise(resolve => { resolveReady = resolve; });
  const api = {
    ready,
    get language() { return context.language || 'en'; },
    get theme() { return context.theme || 'light'; },
    onContext(callback) { listeners.add(callback); return () => listeners.delete(callback); },
    async call(method, params = {}) {
      await ready;
      return new Promise((resolve, reject) => {
        const id = ++serial, timer = setTimeout(() => { requests.delete(id); reject(new Error('Request timed out')); }, 22000);
        requests.set(id, { resolve, reject, timer });
        parent.postMessage({ type: 'fwa-toolbox:request', channel, id, method, params }, origin);
      });
    },
  };
  Object.defineProperty(window, 'FWA', { value: Object.freeze(api), writable: false });
  addEventListener('message', event => {
    const data = event.data;
    if (event.source !== parent || !data || typeof data !== 'object') return;
    if (data.type === 'fwa-toolbox:context') {
      if (channel && (data.channel !== channel || event.origin !== origin)) return;
      if (typeof data.channel !== 'string' || !/^[0-9a-f]{64}$/.test(data.channel)) return;
      channel = data.channel; origin = event.origin; context = { language: data.language, theme: data.theme };
      document.documentElement.lang = api.language;
      document.documentElement.dataset.theme = api.theme;
      for (const name of ['text', 'muted', 'surface', 'border', 'accent', 'error']) {
        const value = data.colors && data.colors[name];
        if (typeof value === 'string' && value.length < 200) document.documentElement.style.setProperty('--fwa-' + name, value);
      }
      resolveReady(context); for (const listener of listeners) listener(context);
    } else if (data.type === 'fwa-toolbox:response' && data.channel === channel && event.origin === origin) {
      const request = requests.get(data.id); if (!request) return;
      clearTimeout(request.timer); requests.delete(data.id);
      if (data.error) request.reject(new Error(data.error)); else request.resolve(data.result);
    }
  });
})();
`,D=`:root{color-scheme:light;--fwa-text:CanvasText;--fwa-muted:GrayText;--fwa-surface:Canvas;--fwa-border:GrayText;--fwa-accent:Highlight;--fwa-error:CanvasText;font:16px/1.55 system-ui,sans-serif;color:var(--fwa-text);background:transparent}
:root[data-theme=dark]{color-scheme:dark}
*{box-sizing:border-box}body{margin:0;padding:clamp(16px,3vw,32px);overflow-wrap:anywhere}h1,h2,h3{line-height:1.3;margin-block:0 1rem}p{margin-block:0 1rem}button,input,select,textarea{font:inherit}button,.fwa-button{border:0;border-radius:12px;background:var(--fwa-accent);color:var(--fwa-surface);padding:.7rem 1.2rem;cursor:pointer;min-height:44px}button:disabled{opacity:.5;cursor:default}input,select,textarea{color:inherit;background:transparent;border:1px solid var(--fwa-border);border-radius:12px;padding:.7rem;max-width:100%;min-height:44px}button:focus-visible,input:focus-visible,select:focus-visible,textarea:focus-visible{outline:2px solid var(--fwa-accent);outline-offset:3px}.fwa-row{display:flex;align-items:center;justify-content:space-between;gap:1rem;padding-block:1rem;border-bottom:1px solid var(--fwa-border)}.fwa-row:last-child{border:0}.fwa-muted{color:var(--fwa-muted)}.fwa-error{color:var(--fwa-error)}.fwa-actions{display:flex;justify-content:flex-end;gap:.7rem;flex-wrap:wrap}pre{white-space:pre-wrap;overflow-wrap:anywhere}@media(max-width:420px){.fwa-row{align-items:stretch;flex-direction:column}}
`,K={class:"toolbox-page"},Q={key:0,class:"control-error",role:"alert"},X=["title","srcdoc"],Y={key:1,role:"status"},Z=W({__name:"ToolboxPluginPage",setup(ee){const k=B(),c=x(),r=x(),l=x(""),i=x(""),y=z(()=>r.value?G(r.value):p("工具箱"));let d=0,a="",_=!1,h=0;const v=new Set;function u(){if(!a||!c.value)return;const t=document.documentElement.dataset.theme||(matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light"),e=getComputedStyle(document.documentElement),n=Object.fromEntries(Object.entries({text:"--text",muted:"--text-secondary",surface:"--surface",border:"--border",accent:"--accent",error:"--danger-text"}).map(([o,s])=>[o,e.getPropertyValue(s).trim()]));c.value.contentWindow?.postMessage({type:"fwa-toolbox:context",channel:a,language:O.value,theme:t,colors:n},"*")}async function A(){const t=++d;l.value="",i.value="",r.value=void 0,a="",v.clear(),h=0;try{const e=await R("toolbox.view",{id:String(k.params.id||"")});if(_||t!==d)return;a=Array.from(crypto.getRandomValues(new Uint8Array(32)),o=>o.toString(16).padStart(2,"0")).join(""),r.value=e.plugin;const n="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'";l.value='<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="'+n+'"><style>'+D+"</style><script>"+$+"<\/script></head><body>"+e.html+"</body></html>"}catch(e){t===d&&(i.value=e.message)}}async function q(t){const e=t.data,n=c.value?.contentWindow,o=r.value,s=a;if(!n||t.source!==n||t.origin!=="null"||!o||!s||!e||typeof e!="object"||e.type!=="fwa-toolbox:request"||e.channel!==s||!Number.isSafeInteger(e.id)||e.id<1||v.has(e.id))return;const m=(f,L)=>{!_&&a===s&&c.value?.contentWindow===n&&n.postMessage({type:"fwa-toolbox:response",channel:s,id:e.id,result:f,error:L},"*")};if(!o.methods.includes(e.method)||!e.params||typeof e.params!="object"||Array.isArray(e.params)){m(void 0,p("插件操作不可用"));return}let T=0;try{T=new TextEncoder().encode(JSON.stringify(e.params)).length}catch{m(void 0,p("插件操作不可用"));return}if(T>3e3||h>=4){m(void 0,p("插件正在处理，请稍后重试"));return}++h,v.add(e.id);try{const f=await R("toolbox.call",{id:o.id,method:e.method,params:e.params});m(f.data)}catch(f){m(void 0,C(f.message))}finally{a===s&&(--h,v.delete(e.id))}}g(()=>k.params.id,A,{immediate:!0}),g(O,u),g(y,t=>{document.title="39Wrt · "+t}),g(()=>H.value?.plugins,t=>{t&&r.value&&!t.some(e=>e.id===r.value?.id)&&(++d,l.value="",a="",i.value="插件不可用")});const E=new MutationObserver(u),j=matchMedia("(prefers-color-scheme: dark)");return F(()=>{window.addEventListener("message",q),E.observe(document.documentElement,{attributes:!0,attributeFilter:["data-theme"]}),j.addEventListener("change",u)}),I(()=>{_=!0,++d,a="",window.removeEventListener("message",q),E.disconnect(),j.removeEventListener("change",u)}),(t,e)=>(w(),b("div",K,[i.value?(w(),b("p",Q,P(S(C)(i.value)),1)):M("",!0),N(U,{title:y.value,icon:r.value?.icon||"tools"},{default:V(()=>[l.value?(w(),b("iframe",{key:0,ref_key:"frame",ref:c,title:y.value,srcdoc:l.value,sandbox:"allow-scripts",referrerpolicy:"no-referrer",class:"toolbox-frame",onLoad:u},null,40,X)):i.value?M("",!0):(w(),b("p",Y,P(S(p)("正在读取…")),1))]),_:1},8,["title","icon"])]))}}),re=J(Z,[["__scopeId","data-v-0012ba9e"]]);export{re as default};
