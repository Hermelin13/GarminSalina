"use strict";
(() => {
  const $ = id => document.getElementById(id);
  const el = (tag, cls, value) => {
    const n = document.createElement(tag); if (cls) n.className = cls;
    if (value !== undefined) n.textContent = String(value); return n;
  };
  const timeFormatter = new Intl.DateTimeFormat("cs-CZ",{hour:"2-digit",minute:"2-digit",hourCycle:"h23",timeZone:"Europe/Prague"});
  const dayFormatter = new Intl.DateTimeFormat("cs-CZ",{weekday:"long",day:"numeric",month:"long",timeZone:"Europe/Prague"});
  const save = (key,value) => {try{localStorage.setItem("salinalive.web."+key,JSON.stringify(value));}catch(e){}};
  const load = (key,otherwise) => {try{const v=JSON.parse(localStorage.getItem("salinalive.web."+key));return v===null?otherwise:v;}catch(e){return otherwise;}};
  const validStop = s => s && typeof s.id==="string" && s.id.length>0 && typeof s.name==="string" && s.name.length>0;
  let stop = load("stop",null); if(!validStop(stop))stop=null;
  let favorites=load("favorites",[]); if(!Array.isArray(favorites))favorites=[]; favorites=favorites.filter(validStop).slice(0,20);
  let mask=Number(load("mask",15));if(!Number.isInteger(mask)||mask<1||mask>15)mask=15;
  let items=[], generated=0, boardError="", boardBusy=false, boardVersion=0, boardController=null, nextRefresh=0;
  let searchVersion=0, searchController=null, debounce=null, results=[], searchMessage="";
  const filters=Array.from(document.querySelectorAll(".type-filter input"));
  const typeInfo = value => {
    const n=Number(value);
    if(value===null||value===undefined||!Number.isFinite(n))return {bit:16,cls:"other",name:"Jiný spoj"};
    if(n===0||(n>=900&&n<=999))return {bit:1,cls:"tram",name:"Tramvaj"};
    if(n===2||(n>=100&&n<=199))return {bit:2,cls:"train",name:"Vlak"};
    if(n===3||(n>=700&&n<=799))return {bit:4,cls:"bus",name:"Autobus"};
    if(n===11||(n>=800&&n<=899))return {bit:8,cls:"trolley",name:"Trolejbus"};
    return {bit:16,cls:"other",name:"Jiný spoj"};
  };
  const ageOf=t=>Math.max(0,Math.floor(Date.now()/1000)-t);
  const timestamp=v=>v!==null&&v!==undefined&&v!==""&&Number.isFinite(Number(v))&&Number(v)>0?Number(v):null;
  const textError=e=>e&&e.name==="AbortError"?"Časový limit připojení.":(e&&e.message?e.message:"Server je nedostupný.");
  async function api(endpoint,params,controller){
    const query=new URLSearchParams(params);
    const url=endpoint+(query.size||query.toString()?"?"+query:"");
    const timeout=setTimeout(()=>controller.abort(),15000);
    try{
      const response=await fetch(url,{signal:controller.signal,cache:"no-store",headers:{"Accept":"application/json"}});
      if(!response.ok){const error=new Error(response.status===404?"Zastávka už nemusí být platná.":"Server odpověděl chybou "+response.status+".");error.status=response.status;throw error;}
      const data=await response.json();if(!data||typeof data!=="object")throw new Error("Neplatná odpověď serveru.");
      markHealth(true);return data;
    }finally{clearTimeout(timeout);}
  }
  function markHealth(ok){$("health-dot").className="status-dot "+(ok?"good":"bad");$("health-text").textContent=ok?"Server dostupný":"Server nedostupný";}
  function normalizeStop(s){return {id:String(s.id),name:String(s.name)};}
  function isFavorite(){return !!stop&&favorites.some(f=>f.id===stop.id);}
  function syncFavoriteButton(){
    const b=$("favorite-stop"), saved=isFavorite();b.disabled=!stop;b.classList.toggle("saved",saved);
    b.textContent=saved?"★":"☆";b.title=saved?"Odebrat z oblíbených":"Uložit zastávku";b.setAttribute("aria-label",b.title);b.setAttribute("aria-pressed",String(saved));
  }
  function renderFavorites(){
    $("favorite-count").textContent=String(favorites.length);$("favorites").replaceChildren();
    if(!favorites.length){$("favorites").append(el("p","tiny muted","Ulož zastávku pomocí hvězdičky u tabule."));}
    favorites.forEach(f=>{
      const row=el("div","favorite-entry");
      const b=el("button","favorite-choice"+(stop&&stop.id===f.id?" selected":""));b.type="button";b.append(el("strong","",f.name),el("span","arrow","›"));b.addEventListener("click",()=>selectStop(f));
      const remove=el("button","favorite-remove","×");remove.type="button";remove.title="Odebrat "+f.name;remove.setAttribute("aria-label",remove.title);remove.addEventListener("click",()=>{favorites=favorites.filter(x=>x.id!==f.id);save("favorites",favorites);renderFavorites();syncFavoriteButton();});
      row.append(b,remove);$("favorites").append(row);
    });
  }
  function renderResults(){
    const root=$("results");root.replaceChildren();$("search-feedback").textContent=searchMessage;
    // Identical names may have different IDs. Show the identifiers only when ambiguous.
    const counts=new Map();results.forEach(s=>counts.set(s.name,(counts.get(s.name)||0)+1));
    results.forEach(s=>{
      const selected=stop&&s.id===stop.id,b=el("button","stop-choice"+(selected?" selected":""));b.type="button";
      const label=el("span");label.append(el("strong","",s.name));
      const extra=[];if(s.distance!==undefined&&s.distance!==null&&Number.isFinite(Number(s.distance)))extra.push(Math.round(Number(s.distance))+" m");
      if(counts.get(s.name)>1)extra.push("ID "+s.id);
      if(extra.length)label.append(el("small","",extra.join(" · ")));
      b.append(label,el("span","arrow",selected?"✓":"›"));b.addEventListener("click",()=>selectStop(s));root.append(b);
    });
  }
  function cancelSearch(){++searchVersion;if(searchController)searchController.abort();searchController=null;if(debounce!==null){clearTimeout(debounce);debounce=null;}}
  async function findStops(term,initial=false){
    cancelSearch();const version=searchVersion;
    if(!term.trim()){results=[];searchMessage="Napiš název zastávky.";renderResults();return;}
    searchController=new AbortController();const controller=searchController;
    searchMessage="Hledám zastávky…";results=[];renderResults();
    try{
      const data=await api("/search",initial?{q:term,exact:"1"}:{q:term},controller);
      if(version!==searchVersion)return;
      if(!Array.isArray(data.stops))throw new Error("Neplatný seznam zastávek.");
      results=data.stops.filter(validStop);searchMessage=results.length?(results.length+" "+(results.length===1?"zastávka":results.length<5?"zastávky":"zastávek")):"Žádná zastávka nenalezena.";
      renderResults();
      if(initial&&results.length===1&&data.exact===true&&data.truncated===false&&!stop)selectStop(results[0]);
    }catch(e){if(version!==searchVersion)return;markHealth(false);results=[];searchMessage="Vyhledávání se nezdařilo. "+textError(e);renderResults();}
    finally{if(version===searchVersion)searchController=null;}
  }
  function selectStop(s){
    if(!validStop(s))return;const changed=!stop||stop.id!==s.id;stop=normalizeStop(s);save("stop",stop);
    if(changed){items=[];generated=0;boardError="";$("station-title").textContent=stop.name;}
    renderFavorites();renderResults();syncFavoriteButton();$("refresh").disabled=false;
    refresh();
  }
  function syncFilters(){filters.forEach(f=>{f.checked=(mask&Number(f.value))!==0;});}
  function updateMask(next){
    if(next===0){syncFilters();$("filter-note").textContent="Vyber alespoň jeden druh dopravy.";return;}
    $("filter-note").textContent="";const changed=mask!==next;mask=next;save("mask",mask);syncFilters();if(changed&&stop){items=[];generated=0;boardError="";refresh();}else renderBoard();
  }
  function currentRows(){
    const now=Date.now()/1000, line=$("line-filter").value.trim().toLocaleUpperCase("cs-CZ");
    return items.filter(d=>d.departure>=now-3&&(mask===15||(mask&typeInfo(d.type).bit)!==0)&&(!line||String(d.line).toLocaleUpperCase("cs-CZ")===line)).sort((a,b)=>a.departure-b.departure);
  }
  function renderRow(d,now,old){
    const tr=el("tr"), transport=typeInfo(d.type);
    const stale=old||(d.observed!==null&&now-d.observed>120);
    const realtime=d.source==="live"||d.source==="estimate";
    const source=stale?"Stará data":d.source==="live"?"Živě":d.source==="estimate"?"Odhad":"Jízdní řád";
    const tone=stale?"stale":realtime?"live":"planned";
    const number=el("td"),badge=el("span","line-badge "+transport.cls,d.line);badge.title=transport.name;number.append(badge);
    const dest=el("td"),title=el("div","direction",d.direction),meta=el("div","row-meta");
    meta.append(el("span","source-label "+tone,source));
    if(!stale&&Number.isFinite(d.delay)&&d.delay>=60)meta.append(el("span","delay","· +"+Math.round(d.delay/60)+" min"));
    if(d.platform!==null&&d.platform!=="")meta.append(el("span","row-platform","· st. "+d.platform));
    dest.append(title,meta);
    const platform=el("td","platform-cell",d.platform===null||d.platform===""?"–":d.platform);
    const time=el("td","time-cell",timeFormatter.format(new Date(d.departure*1000)));
    const remain=Math.ceil((d.departure-now)/60),eta=el("td","eta-cell "+tone);
    eta.append(el("span","eta-value",remain<=0?"teď":remain));
    if(remain>0)eta.append(el("span","eta-unit","min"));
    tr.append(number,dest,platform,time,eta);return tr;
  }
  function boardState(tone,msg,age=""){
    $("board-note").className="board-note "+tone;if($("board-status").textContent!==msg)$("board-status").textContent=msg;if($("board-age").textContent!==age)$("board-age").textContent=age;
  }
  function renderBoard(){
    const root=$("departures"), rows=currentRows(),now=Date.now()/1000, old=!generated||now-generated>120||now<generated-30||!!boardError||navigator.onLine===false;
    root.replaceChildren(...rows.map(d=>renderRow(d,now,old)));
    $("empty").hidden=rows.length>0;
    const age=generated?"Před "+ageOf(generated)+" s":"";
    if(!stop){boardState("","Vyber zastávku");$("empty-title").textContent="Najdi svou zastávku";$("empty-text").textContent="Tady se zobrazí nejbližší odjezdy.";return;}
    if(navigator.onLine===false){boardState("warn","Bez internetu. "+(rows.length?"Zobrazuji poslední data.":"Odjezdy nejsou dostupné."),age);$("empty-title").textContent="Bez připojení";$("empty-text").textContent="Oblíbené zastávky zůstávají uložené. Pro odjezdy se připoj k internetu.";}
    else if(boardError){boardState("bad",boardError+" "+(rows.length?"Zobrazuji poslední data.":""),age);$("empty-title").textContent="Odjezdy nejsou dostupné";$("empty-text").textContent="Zkus obnovit tabuli nebo vybrat zastávku znovu.";}
    else if(boardBusy){boardState("",generated?"Obnovuji odjezdy…":"Načítám odjezdy…",age);$("empty-title").textContent="Načítám odjezdy";$("empty-text").textContent="Počkej na odpověď serveru.";}
    else if(generated&&old){boardState("warn","Data jsou starší než 2 minuty nebo mají neplatný čas.",age);$("empty-title").textContent="Žádné platné odjezdy";$("empty-text").textContent="Čekám na novější data.";}
    else if(generated){boardState("good","Data načtena • "+rows.length+" odjezdů",age);$("empty-title").textContent="Žádné další odjezdy";$("empty-text").textContent=$("line-filter").value.trim()?"Zkus vymazat filtr linky nebo změnit typ dopravy.":"Pro vybranou zastávku a dopravu nyní nejsou další odjezdy.";}
    else{boardState("","Čekám na data");$("empty-title").textContent="Čekám na data";$("empty-text").textContent="Obnov tabuli.";}
  }
  async function refresh(){
    if(!stop)return;
    const v=++boardVersion;if(boardController)boardController.abort();const controller=new AbortController();boardController=controller;
    boardBusy=true;boardError="";nextRefresh=0;renderBoard();
    try{
      const data=await api("/departures",{stop_id:stop.id,mode_mask:String(mask)},controller);
      if(v!==boardVersion)return;
      const t=timestamp(data.generated);
      if(!Array.isArray(data.departures)||t===null)throw new Error("Neplatná odpověď s odjezdy.");
      items=data.departures.flatMap(d=>{
        if(!d||d.line===null||d.line===undefined||typeof d.direction!=="string"||!d.direction.trim()||timestamp(d.departure)===null||typeof d.source!=="string")return [];
        return [{line:String(d.line),direction:d.direction,departure:timestamp(d.departure),source:d.source,type:d.type,delay:(d.delay===null||d.delay===undefined)?null:Number(d.delay),platform:d.platform===null||d.platform===undefined?null:String(d.platform),observed:timestamp(d.observed)}];
      });generated=t;
    }catch(e){if(v!==boardVersion)return;boardError=textError(e);if(!e.status||e.status>=500)markHealth(false);}
    finally{if(v===boardVersion){boardBusy=false;boardController=null;nextRefresh=Date.now()+30000;renderBoard();}}
  }
  $("search-form").addEventListener("submit",e=>{e.preventDefault();findStops($("search").value);});
  $("search").addEventListener("input",()=>{
    cancelSearch();const q=$("search").value.trim();
    if(q.length<2){results=[];searchMessage=q?"Napiš alespoň dva znaky.":"Vyhledej zastávku podle názvu.";renderResults();return;}
    debounce=setTimeout(()=>findStops(q),400);
  });
  $("nearby").addEventListener("click",()=>{
    cancelSearch();const v=searchVersion;results=[];searchMessage="Zjišťuji polohu…";renderResults();
    if(!navigator.geolocation){searchMessage="Prohlížeč nepodporuje polohu. Použij vyhledávání.";renderResults();return;}
    navigator.geolocation.getCurrentPosition(async position=>{
      if(v!==searchVersion)return;searchController=new AbortController();
      try{
        const data=await api("/nearby",{lat:position.coords.latitude.toFixed(5),lon:position.coords.longitude.toFixed(5)},searchController);
        if(v!==searchVersion)return;if(!Array.isArray(data.stops))throw new Error("Neplatný seznam zastávek.");
        results=data.stops.filter(validStop);searchMessage=results.length?"Nejbližší zastávky podle polohy":"V okolí nebyly nalezeny zastávky.";renderResults();
      }catch(e){if(v!==searchVersion)return;searchMessage="Poloha: "+textError(e);renderResults();}
      finally{if(v===searchVersion)searchController=null;}
    },err=>{if(v===searchVersion){searchMessage=err.code===1?"Poloha nebyla povolena. Použij vyhledávání.":"Polohu se nepodařilo zjistit.";renderResults();}},{enableHighAccuracy:false,timeout:12000,maximumAge:60000});
  });
  $("favorite-stop").addEventListener("click",()=>{
    if(!stop)return;
    if(isFavorite())favorites=favorites.filter(x=>x.id!==stop.id);
    else if(favorites.length<20)favorites.push(normalizeStop(stop));
    else{searchMessage="Můžeš uložit nejvýše 20 zastávek.";renderResults();return;}
    save("favorites",favorites);renderFavorites();syncFavoriteButton();
  });
  $("refresh").addEventListener("click",refresh);
  filters.forEach(f=>f.addEventListener("change",()=>updateMask(filters.reduce((n,x)=>n+(x.checked?Number(x.value):0),0))));
  $("all-types").addEventListener("click",()=>updateMask(15));
  $("line-filter").addEventListener("input",renderBoard);
  function setKiosk(on){
    document.body.classList.toggle("kiosk",on);
    if(on){window.scrollTo(0,0);if(document.documentElement.requestFullscreen)document.documentElement.requestFullscreen().catch(()=>{});}
    else if(document.fullscreenElement&&document.exitFullscreen)document.exitFullscreen().catch(()=>{});
  }
  $("fullscreen").addEventListener("click",()=>setKiosk(true));
  $("exit-full").addEventListener("click",()=>setKiosk(false));
  document.addEventListener("fullscreenchange",()=>{if(!document.fullscreenElement)document.body.classList.remove("kiosk");});
  document.addEventListener("keydown",event=>{if(event.key==="Escape"&&document.body.classList.contains("kiosk"))setKiosk(false);});
  function tick(){
    const now=Date.now();
    $("clock").textContent=timeFormatter.format(new Date(now));$("clock").dateTime=new Date(now).toISOString();
    $("today").textContent=dayFormatter.format(new Date(now));
    if(stop&&!boardBusy&&nextRefresh&&now>=nextRefresh&&!document.hidden)refresh();
    else if(stop)renderBoard();
    $("next-refresh").textContent=boardBusy?"Načítám…":(nextRefresh&&stop?"Obnovím za "+Math.max(0,Math.ceil((nextRefresh-now)/1000))+" s":"Automaticky každých 30 s");
  }
  document.addEventListener("visibilitychange",()=>{if(!document.hidden&&stop&&!boardBusy&&nextRefresh&&Date.now()>=nextRefresh)refresh();});
  window.addEventListener("offline",renderBoard);
  window.addEventListener("online",()=>{if(stop)refresh();else if($("search").value.trim())findStops($("search").value.trim());});
  syncFilters();renderFavorites();syncFavoriteButton();renderBoard();tick();setInterval(tick,1000);
  if(stop){$("station-title").textContent=stop.name;$("search").value=stop.name;$("refresh").disabled=false;refresh();}
  else{$("search").value="Hlavní nádraží";findStops("Hlavní nádraží",true);}
})();
