import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class SalinaView extends WatchUi.View {
    // SALINALIVE 0.3.1: stale stop recovery
    var repairOldId = null;
    var repairOldName = null;
    var repairCandidate = false;
    var stopId = null;
    var stopName = "Odjezdy";
    var items = [];
    var stops = [];
    var favorites = [];
    var favoriteRoutes = [];
    var routeChoices = [];
    var transportMask = 15;
    var onlyFavorites = false;
    var scrollTexts = {};
    var scrollStarts = {};
    var animate = false;
    var tickSecond = 0;
    var mode = "board";
    var message = "Načítám…";
    var cursor = 0;
    var boardPageSize = 3;
    // SALINALIVE 0.7.2: reserve room for resting hands, conservative footer.
    var hybridHands = false;
    // Compact fonts are lazy-loaded only by the responsive renderer.
    var salinaMetaFont = null;
    var salinaBodyFont = null;
    var salinaTitleFont = null;
    var fetched = 0;
    var lastTry = 0;
    var busy = false;
    var locating = false;
    var gpsStart = 0;
    var started = false;
    var visible = false;
    var timer = null;
    var reqKind = "";
    var baseUrl = "";

    function initialize() { View.initialize(); }
    function onShow() as Void {
        visible=true;
        // Capability check only; let the device manage its resting hands.
        hybridHands=(WatchUi.View has :setClockHandPosition);
        if (!started) {
            started=true;
            var fav=Application.Storage.getValue("favs"); if(fav instanceof Array){favorites=fav;}
            var savedRoutes=Application.Storage.getValue("favoriteRoutes");
            if(savedRoutes instanceof Array){favoriteRoutes=savedRoutes;}
            var savedMask=Application.Storage.getValue("transportMask");
            if(savedMask instanceof Number && savedMask>=1 && savedMask<=15){transportMask=savedMask;}
            var savedOnly=Application.Storage.getValue("onlyFavorites");
            if(savedOnly instanceof Boolean){onlyFavorites=savedOnly;}
            var old=Application.Storage.getValue("selected");
            baseUrl = "https://salinalive.adjcode.dev";
            while(baseUrl.length()>0 && baseUrl.substring(baseUrl.length()-1,null).equals("/")){baseUrl=baseUrl.substring(0,baseUrl.length()-1);}
            if(!hasUrl()) {message="Nastav HTTPS server";}
            else if(old instanceof Dictionary){chooseStop(old);}
            else {searchDefault();}
        }
        resetScroll();
        timer=new Timer.Timer();timer.start(method(:tick),125,true);
    }
    function onHide() as Void {
        visible=false;if(timer!=null){timer.stop();timer=null;}
        if(locating){Position.enableLocationEvents(Position.LOCATION_DISABLE,method(:onPosition));locating=false;message="GPS přerušeno";}
    }
    function hasUrl(){
        // Loopback is permitted only for local simulator testing.
        return baseUrl.equals("http://127.0.0.1:8080") ||
            (baseUrl.length()>8 && baseUrl.substring(0,8).equals("https://"));
    }
    function tick() as Void {
        var now=Time.now().value();
        if(now!=tickSecond){
            tickSecond=now;
            if(locating && now-gpsStart>45){Position.enableLocationEvents(Position.LOCATION_DISABLE,method(:onPosition));locating=false;message="GPS nedostupná";}
            if(mode.equals("board") && stopId!=null && !busy && !locating && now-lastTry>=30){refresh();}
            WatchUi.requestUpdate();
        }else if(animate){WatchUi.requestUpdate();}
    }
    function request(path,params,kind){
        if(busy){return;}
        if(!hasUrl()){message="Nastav HTTPS server";WatchUi.requestUpdate();return;}
        busy=true;reqKind=kind;lastTry=Time.now().value();message="Načítám…";
        try {
            Communications.makeWebRequest(baseUrl+path,params,{:method=>Communications.HTTP_REQUEST_METHOD_GET,:responseType=>Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON},method(:onResponse));
        } catch(e) {busy=false;message="Chyba připojení";}
        WatchUi.requestUpdate();
    }
    function searchDefault(){
        searchStops(Application.Properties.getValue("defaultStop"));
    }
    function searchStops(term){
        if(busy || !(term instanceof String) || term.length()==0){return;}
        clearStopRepair();
        request("/search",{"q"=>term},"stops");
    }
    function locate(){
        if(busy || locating){return;}
        if(!hasUrl()){message="Nastav HTTPS server";WatchUi.requestUpdate();return;}
        clearStopRepair();
        locating=true;gpsStart=Time.now().value();message="Hledám GPS venku…";
        try { Position.enableLocationEvents(Position.LOCATION_ONE_SHOT,method(:onPosition)); }
        catch(e){locating=false;message="GPS nedostupná";}
        WatchUi.requestUpdate();
    }
    function onPosition(info as Position.Info) as Void {
        if(!locating){return;}
        if(info.position==null){return;}
        locating=false;Position.enableLocationEvents(Position.LOCATION_DISABLE,method(:onPosition));
        var p=info.position.toDegrees();request("/nearby",{"lat"=>p[0],"lon"=>p[1]},"stops");
    }
    function chooseStop(s){
        if(busy || s==null || s["id"]==null){return;}
        clearStopRepair();
        activateStop(s,true);
    }
    function activateStop(s,persist){
        if(busy || s==null || s["id"]==null){return;}
        stopId=s["id"];stopName=s["name"];items=[];fetched=0;mode="board";cursor=0;resetScroll();
        if(persist){Application.Storage.setValue("selected",{"id"=>stopId,"name"=>stopName});}
        refresh();
    }
    // A replacement is provisional until the server confirms the new stop ID.
    function clearStopRepair(){
        repairOldId=null;repairOldName=null;repairCandidate=false;
    }
    function beginStopRepair(){
        repairOldId=stopId;repairOldName=stopName;repairCandidate=false;
        stops=[];items=[];fetched=0;mode="stops";cursor=0;resetScroll();
        Application.Storage.deleteValue("lastGlance");
        request("/search",{"q"=>repairOldName,"exact"=>"1"},"repair");
    }
    function receiveStopRepair(data){
        if(repairOldId==null){return;}
        var matches=data["stops"];
        stops=[];mode="stops";cursor=0;resetScroll();
        // Never auto-rebind from an old backend's partial-name search.
        if(data["exact"]!=true || !(matches instanceof Array) || !(data["truncated"] instanceof Boolean)){
            message="Aktualizuj server";WatchUi.requestUpdate();return;
        }
        for(var i=0;i<matches.size();i++){
            var s=matches[i];
            if(s instanceof Dictionary && s["id"] instanceof String && s["name"] instanceof String && !s["id"].equals(repairOldId)){
                stops.add(s);
            }
        }
        if(matches.size()==1 && stops.size()==1 && data["truncated"]==false){
            selectStopRepair(stops[0]);return;
        }
        message=stops.size()==0?"Náhrada nenalezena":(data["truncated"]?"Další zastávky existují":"Vyber náhradu");
        WatchUi.requestUpdate();
    }
    function selectStopRepair(s){
        if(busy || repairOldId==null || s==null || !(s["id"] instanceof String) || s["id"].equals(repairOldId)){return;}
        repairCandidate=true;
        activateStop(s,false);
    }
    function rejectStopRepair(){
        // Keep the original favorite and any other candidates. No recursive repair.
        stopId=repairOldId;stopName=repairOldName;repairCandidate=false;
        items=[];fetched=0;mode="stops";cursor=0;resetScroll();
        message="Náhrada neplatná";WatchUi.requestUpdate();
    }
    function commitStopRepair(){
        if(!repairCandidate || repairOldId==null){return;}
        var replacement={"id"=>stopId,"name"=>stopName};
        var hasNew=false;
        for(var i=0;i<favorites.size();i++){
            if(favorites[i]["id"].equals(stopId)){hasNew=true;}
        }
        var out=[];var changed=false;
        for(var j=0;j<favorites.size();j++){
            var f=favorites[j];
            if(f["id"].equals(repairOldId)){
                changed=true;
                if(!hasNew){out.add(replacement);hasNew=true;}
            }else{out.add(f);}
        }
        if(changed){
            favorites=out;
            Application.Storage.setValue("favs",favorites);
        }
        Application.Storage.setValue("selected",replacement);
        clearStopRepair();
        message="Zastávka obnovena";
    }
    function refresh(){
        if(busy || locating){return;}
        if(stopId==null){searchDefault();return;}
        var params={"stop_id"=>stopId,"mode_mask"=>transportMask};
        if(onlyFavorites){
            params["favorite_only"]="1";
            for(var i=0;i<favoriteRoutes.size() && i<10;i++){
                var f=favoriteRoutes[i];
                params["fav"+i.toString()]=f["type"].toString()+"|"+f["line"]+"|"+f["direction"];
            }
        }
        request("/departures",params,"board");
    }
    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        busy=false;
        if(reqKind.equals("repair") && repairOldId==null){WatchUi.requestUpdate();return;}
        if(code==404 && reqKind.equals("board") && stopId!=null && stopName instanceof String && stopName.length()>0){
            if(repairCandidate){rejectStopRepair();}
            else{beginStopRepair();}
            return;
        }
        if(code!=200 || !(data instanceof Dictionary)) {
            message=reqKind.equals("repair")?"Obnova nedostupná":("Chyba dat ("+code.toString()+")");
            WatchUi.requestUpdate();return;
        }
        if(reqKind.equals("repair")){receiveStopRepair(data);return;}
        if(reqKind.equals("stops")) {
            var s=data["stops"];
            if(s instanceof Array){stops=s;mode="stops";cursor=0;resetScroll();message=s.size()>0?"":"Žádné zastávky";}
            else{message="Neplatná odpověď";}
        }else if(reqKind.equals("routes")){
            var r=data["routes"];
            if(r instanceof Array){routeChoices=r;mode="routes";cursor=0;resetScroll();message=r.size()>0?"":"Žádné linky";}
            else{message="Neplatná odpověď";}
        } else {
            var ds=data["departures"];
            if(ds instanceof Array && data["generated"]!=null){
                // Omit malformed rows instead of displaying invented data.
                items=[];
                for(var i=0;i<ds.size();i++){
                    var d=ds[i];
                    if(d instanceof Dictionary && d["line"]!=null && d["direction"]!=null && d["departure"]!=null && d["source"]!=null){items.add(d);}
                }
                fetched=data["generated"];message="";
                if(repairCandidate){commitStopRepair();}
                var shown=displayRows();
                if(shown.size()>0){var first=shown[0];Application.Storage.setValue("lastGlance",{"line"=>first["line"],"source"=>sourceLabel(first),"departure"=>first["departure"],"generated"=>fetched,"observed"=>first["observed"]});}
                else{Application.Storage.deleteValue("lastGlance");}
            }else{message="Neplatná odpověď";}
        }
        WatchUi.requestUpdate();
    }
    function sourceLabel(d){
        if(d["source"].equals("live")){return "LIVE";}
        if(d["source"].equals("estimate")){return "ODH";}
        return "JŘ";
    }
    function transportBit(kind){
        if(kind==0 || (kind>=900 && kind<=999)){return 1;}
        if(kind==2 || (kind>=100 && kind<=199)){return 2;}
        if(kind==3 || (kind>=700 && kind<=799)){return 4;}
        if(kind==11 || (kind>=800 && kind<=899)){return 8;}
        return 16;
    }
    function isFavoriteRoute(d){
        for(var i=0;i<favoriteRoutes.size();i++){
            var f=favoriteRoutes[i];
            if(f["type"]==d["type"] && f["line"].equals(d["line"]) && (f["direction"].equals("") || f["direction"].equals(d["direction"]))){return true;}
        }
        return false;
    }
    function displayRows(){
        var now=Time.now().value();var out=[];
        for(var i=0;i<items.size();i++){
            var d=items[i];
            if(d["departure"]>=now && (transportMask==15 || (transportMask & transportBit(d["type"]))!=0) && (!onlyFavorites || isFavoriteRoute(d))){out.add(d);}
        }
        return out;
    }
    function move(delta){
        var n=mode.equals("board")?displayRows().size():(mode.equals("routes")?routeChoices.size():stops.size());
        // Each UP/DOWN click advances to the next visible departure page.
        if(mode.equals("board")){
            cursor=((cursor/boardPageSize)+delta)*boardPageSize;
        }else{cursor+=delta;}
        if(cursor<0){cursor=0;}
        if(cursor>=n){cursor=n>0?n-1:0;}
        resetScroll();WatchUi.requestUpdate();
    }
    function select(){
        if(mode.equals("stops") && stops.size()>cursor){
            if(repairOldId!=null && !repairCandidate){selectStopRepair(stops[cursor]);}
            else{chooseStop(stops[cursor]);}
        }
        else if(mode.equals("routes") && routeChoices.size()>cursor){showRouteChoice(routeChoices[cursor]);}
        else if(mode.equals("board")){refresh();}
    }
    function showFavorites(){
        if(busy){return;}clearStopRepair();stops=favorites;mode="stops";cursor=0;resetScroll();message=stops.size()==0?"Bez oblíbených":"";WatchUi.requestUpdate();
    }
    function stopIsFavorite(){
        if(stopId==null){return false;}
        for(var i=0;i<favorites.size();i++){if(favorites[i]["id"].equals(stopId)){return true;}}
        return false;
    }
    function toggleFavorite(){
        if(stopId==null || repairCandidate){return;}
        for(var i=0;i<favorites.size();i++){
            if(favorites[i]["id"].equals(stopId)){favorites.remove(favorites[i]);Application.Storage.setValue("favs",favorites);message="Odebráno z oblíbených";WatchUi.requestUpdate();return;}
        }
        if(favorites.size()<10){favorites.add({"id"=>stopId,"name"=>stopName});Application.Storage.setValue("favs",favorites);message="Uloženo do oblíbených";}
        else{message="Max. 10 oblíbených";}
        WatchUi.requestUpdate();
    }
    function saveRouteSettings(){
        Application.Storage.setValue("favoriteRoutes",favoriteRoutes);
        Application.Storage.setValue("onlyFavorites",onlyFavorites);
        Application.Storage.setValue("transportMask",transportMask);
        Application.Storage.deleteValue("lastGlance");
    }
    function setTransport(bit,enabled){
        var next=enabled?(transportMask | bit):(transportMask & ~bit);
        if(next==0){return false;}
        transportMask=next;saveRouteSettings();return true;
    }
    function setOnlyFavorites(enabled){onlyFavorites=enabled;saveRouteSettings();}
    function applyFilters(){
        cursor=0;resetScroll();lastTry=0;
        if(mode.equals("board")){refresh();}
    }
    function returnBoard(){
        if(repairOldId!=null && !repairCandidate){
            // Cancel recovery without deleting or changing the favorite.
            clearStopRepair();stopId=null;stopName="Odjezdy";items=[];fetched=0;
            Application.Storage.deleteValue("selected");
        }
        if(stopId==null){mode="board";cursor=0;message="Vyhledej zastávku";resetScroll();WatchUi.requestUpdate();return;}
        mode="board";message="";applyFilters();WatchUi.requestUpdate();
    }
    function routesFromBoard(){
        var shown=displayRows();
        var unique={};routeChoices=[];
        for(var i=0;i<shown.size();i++){
            var d=shown[i];var key=d["type"].toString()+"|"+d["line"]+"|"+d["direction"];
            if(!unique.hasKey(key)){
                unique[key]=true;
                routeChoices.add({"line"=>d["line"],"type"=>d["type"],"direction"=>d["direction"]});
            }
        }
        mode="routes";cursor=0;resetScroll();message=routeChoices.size()>0?"":"Použij seznam linek";
        WatchUi.requestUpdate();
    }
    function loadRoutes(){
        if(stopId==null){message="Nejdřív vyber zastávku";WatchUi.requestUpdate();return;}
        request("/lines",{"stop_id"=>stopId},"routes");
    }
    function favoriteIndex(d,wholeLine){
        var dir=wholeLine?"":d["direction"];
        for(var i=0;i<favoriteRoutes.size();i++){
            var f=favoriteRoutes[i];
            if(f["type"]==d["type"] && f["line"].equals(d["line"]) && f["direction"].equals(dir)){return i;}
        }
        return -1;
    }
    function toggleRoute(d,wholeLine){
        var index=favoriteIndex(d,wholeLine);
        if(index>=0){favoriteRoutes.remove(favoriteRoutes[index]);message="Spoj odebrán";}
        else if(favoriteRoutes.size()<10){
            favoriteRoutes.add({"line"=>d["line"],"type"=>d["type"],"direction"=>(wholeLine?"":d["direction"])});
            message="Spoj uložen";
        }else{message="Nejvýše 10 spojů";}
        saveRouteSettings();WatchUi.requestUpdate();
    }
    function removeRoute(i){
        if(i>=0 && i<favoriteRoutes.size()){favoriteRoutes.remove(favoriteRoutes[i]);saveRouteSettings();}
    }
    function menu(){
        var m=new WatchUi.Menu2({:title=>"Šalina Live"});
        m.addItem(new WatchUi.MenuItem("Najít zastávku",null,:search,{}));
        m.addItem(new WatchUi.MenuItem("Nejbližší GPS",null,:near,{}));
        m.addItem(new WatchUi.MenuItem("Oblíbené zastávky",favorites.size().toString()+" uložených",:favs,{}));
        m.addItem(new WatchUi.MenuItem(stopIsFavorite()?"Odebrat zastávku":"Uložit zastávku",stopName,:toggle,{}));
        m.addItem(new WatchUi.MenuItem("Druhy dopravy",null,:types,{}));
        m.addItem(new WatchUi.MenuItem("Oblíbené spoje",favoriteRoutes.size().toString()+" uložených",:routes,{}));
        m.addItem(new WatchUi.MenuItem("Obnovit",null,:refresh,{}));
        m.addItem(new WatchUi.MenuItem("O datech","KORDIS JMK / data.brno.cz",:about,{}));
        WatchUi.pushView(m,new SalinaMenuDelegate(self),WatchUi.SLIDE_UP);
    }
    function showTransportMenu(){
        var m=new WatchUi.Menu2({:title=>"Druhy dopravy"});
        m.addItem(new WatchUi.ToggleMenuItem("Tramvaje",null,1,(transportMask & 1)!=0,null));
        m.addItem(new WatchUi.ToggleMenuItem("Vlaky",null,2,(transportMask & 2)!=0,null));
        m.addItem(new WatchUi.ToggleMenuItem("Autobusy",null,4,(transportMask & 4)!=0,null));
        m.addItem(new WatchUi.ToggleMenuItem("Trolejbusy",null,8,(transportMask & 8)!=0,null));
        m.addItem(new WatchUi.MenuItem("Použít",null,:done,{}));
        WatchUi.switchToView(m,new SalinaFilterDelegate(self),WatchUi.SLIDE_IMMEDIATE);
    }
    function showFavoriteRoutesMenu(){
        var m=new WatchUi.Menu2({:title=>"Oblíbené spoje"});
        m.addItem(new WatchUi.MenuItem("Přidat z odjezdů",null,:fromBoard,{}));
        m.addItem(new WatchUi.MenuItem("Všechny linky zastávky",stopId==null?"Nejdřív vyber zastávku":stopName,:add,{}));
        m.addItem(new WatchUi.ToggleMenuItem("Jen oblíbené spoje",null,:only,onlyFavorites,null));
        for(var i=0;i<favoriteRoutes.size();i++){
            var f=favoriteRoutes[i];
            var label=f["line"]+" · "+(f["direction"].equals("")?"Všechny směry":f["direction"]);
            m.addItem(new WatchUi.MenuItem(label,"START odebrat",i,{}));
        }
        m.addItem(new WatchUi.MenuItem("Hotovo",null,:done,{}));
        WatchUi.switchToView(m,new SalinaFavoriteDelegate(self),WatchUi.SLIDE_IMMEDIATE);
    }
    function showRouteChoice(d){
        var m=new WatchUi.Menu2({:title=>"Linka "+d["line"]});
        m.addItem(new WatchUi.MenuItem("Celá linka",favoriteIndex(d,true)>=0?"Odebrat":"Uložit pro všechny směry",:whole,{}));
        m.addItem(new WatchUi.MenuItem(d["direction"],favoriteIndex(d,false)>=0?"Odebrat tento směr":"Uložit tento směr",:direction,{}));
        WatchUi.pushView(m,new SalinaRouteChoiceDelegate(self,d),WatchUi.SLIDE_UP);
    }
    function resetScroll(){scrollTexts={};scrollStarts={};animate=false;}
    function marquee(dc,key,x,y,width,font,value,color,centered){
        if(value==null || width<1){return;}
        var t=value.toString();var tw=dc.getTextWidthInPixels(t,font);
        if(tw<=width){
            txt(dc,centered?x+width/2:x,y,font,t,color,centered?Graphics.TEXT_JUSTIFY_CENTER:Graphics.TEXT_JUSTIFY_LEFT);
            return;
        }
        animate=true;
        var clock=System.getTimer();
        if(!scrollTexts.hasKey(key) || !scrollTexts[key].equals(t)){
            scrollTexts[key]=t;scrollStarts[key]=clock;
        }
        var elapsed=clock-scrollStarts[key];if(elapsed<0){scrollStarts[key]=clock;elapsed=0;}
        var distance=tw-width;
        var travel=(distance*1000)/14;
        var phase=elapsed%(2000+travel+1400);
        var offset=0;
        if(phase>2000){offset=((phase-2000)*14)/1000;if(offset>distance){offset=distance;}}
        // Clip the moving text inside its own column, never over the ETA or badge.
        dc.setClip(x,y,width,dc.getFontHeight(font)+1);
        txt(dc,x-offset,y,font,t,color,Graphics.TEXT_JUSTIFY_LEFT);
        dc.clearClip();
    }
    function fit(dc,t,font,width){
        if(t==null){return "";}
        t=t.toString();if(dc.getTextWidthInPixels(t,font)<=width){return t;}
        while(t.length()>1 && dc.getTextWidthInPixels(t+"…",font)>width){t=t.substring(0,t.length()-1);}
        return t+"…";
    }
    function txt(dc,x,y,font,t,color,justify){dc.setColor(color,Graphics.COLOR_TRANSPARENT);dc.drawText(x,y,font,t,justify);}
    // SALINALIVE 0.5.1: responsive layout for rectangular and large round displays.
    // Font resources are loaded lazily; existing small round devices use their old renderer.
    function loadCompactFonts(w){
        if(salinaBodyFont!=null){return;}
        try {
            // SALINALIVE 0.5.2: compact font layout for original Venu Sq
            // Only small rectangular screens use this branch. Existing round
            // MIP and larger AMOLED devices retain the tested layout.
            if(w<300){
                salinaMetaFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact19);
                salinaBodyFont=salinaMetaFont;
                salinaTitleFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact23);
            }else if(w>=410){
                salinaMetaFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact23);
                salinaBodyFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact28);
                salinaTitleFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact32);
            }else{
                salinaMetaFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact19);
                salinaBodyFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact23);
                salinaTitleFont=WatchUi.loadResource(Rez.Fonts.SalinaCompact28);
            }
        }catch(e){
            // Still use safe display geometry if font loading fails.
            salinaMetaFont=Graphics.FONT_XTINY;
            salinaBodyFont=Graphics.FONT_XTINY;
            salinaTitleFont=Graphics.FONT_TINY;
        }
        if(salinaMetaFont==null || salinaBodyFont==null || salinaTitleFont==null){
            salinaMetaFont=Graphics.FONT_XTINY;
            salinaBodyFont=Graphics.FONT_XTINY;
            salinaTitleFont=Graphics.FONT_TINY;
        }
    }

    // Horizontal inset for the complete vertical band [y, y + bandH - 1].
    // Use the narrowest chord of the circle, not a constant x coordinate.
    // Integer binary search avoids a floating-point dependency.
    function safeInset(w,h,y,bandH,isRound){
        var margin=w/27;
        if(margin<8){margin=8;}
        if(!isRound){return margin;}
        var r=(w<h?w:h)/2-5;
        var cy=h/2;
        var d1=y-cy;if(d1<0){d1=-d1;}
        var d2=y+bandH-1-cy;if(d2<0){d2=-d2;}
        var dy=d1>d2?d1:d2;
        if(dy>=r){return w/2;}
        var target=r*r-dy*dy;
        var low=0;var high=r;var chord=0;
        while(low<=high){
            var m=(low+high)/2;
            if(m*m<=target){chord=m;low=m+1;}
            else{high=m-1;}
        }
        var inset=w/2-chord+2;
        return inset>margin?inset:margin;
    }

    function responsiveEmpty(dc,w,h,top,bottom,font,value,isRound){
        var fh=dc.getFontHeight(font);
        var y=top+(bottom-top-fh)/2;
        var inset=safeInset(w,h,y,fh,isRound);
        var width=w-2*inset;
        if(width>0){marquee(dc,"empty",inset,y,width,font,value,Graphics.COLOR_WHITE,true);}
    }

    function drawResponsive(dc,isRound){
        var w=dc.getWidth();var h=dc.getHeight();var center=w/2;
        var now=Time.now().value();animate=false;
        dc.setColor(Graphics.COLOR_BLACK,Graphics.COLOR_BLACK);dc.clear();
        var white=Graphics.COLOR_WHITE;var grey=Graphics.COLOR_LT_GRAY;
        var red=Graphics.COLOR_RED;
        var mid=Graphics.TEXT_JUSTIFY_CENTER;
        var left=Graphics.TEXT_JUSTIFY_LEFT;
        var right=Graphics.TEXT_JUSTIFY_RIGHT;

        loadCompactFonts(w);
        var metaFont=salinaMetaFont;
        var bodyFont=salinaBodyFont;
        var titleFont=salinaTitleFont;
        var metaH=dc.getFontHeight(metaFont);
        var bodyH=dc.getFontHeight(bodyFont);
        var titleH=dc.getFontHeight(titleFont);
        var gap=w/80;if(gap<3){gap=3;}
        var top=isRound?(hybridHands?h*8/100:h*9/100):10;
        var titleY=top+metaH+gap;
        var rowsY=titleY+titleH+2*gap;
        // The entire footer, including descenders, must be inside the circle.
        var footerY=h-(isRound?h*11/100:10)-metaH;
        var rowsEnd=footerY-2*gap;
        var available=rowsEnd-rowsY;

        var heading=mode.equals("board")?(onlyFavorites?"MENU · OBLÍBENÉ":(transportMask!=15?"MENU · FILTR":"MENU")):"MENU";
        if(!System.getDeviceSettings().isTouchScreen){
            heading=mode.equals("board")?(onlyFavorites?"OBLÍBENÉ SPOJE":(transportMask!=15?"FILTROVANÉ ODJEZDY":"Šalina Live")):"Šalina Live";
        }
        var headingInset=safeInset(w,h,top,metaH,isRound);
        var headingW=w-2*headingInset;
        if(headingW>0){txt(dc,center,top,metaFont,fit(dc,heading,metaFont,headingW),red,mid);}
        var title=mode.equals("stops")?(repairOldId!=null?"Vyber náhradu":"Zastávky"):(mode.equals("routes")?"Vyber spoj":(stopId==null?"Odjezdy":stopName));
        var titleInset=safeInset(w,h,titleY,titleH,isRound);
        marquee(dc,"title",titleInset,titleY,w-2*titleInset,titleFont,title,white,true);
        var dividerY=rowsY-gap;
        var dividerInset=safeInset(w,h,dividerY,1,isRound)+gap;
        dc.setColor(Graphics.COLOR_DK_GRAY,Graphics.COLOR_TRANSPARENT);
        if(dividerInset<w/2){dc.drawLine(dividerInset,dividerY,w-dividerInset-1,dividerY);}

        var first=0;var page=1;var pages=1;
        var y=rowsY;
        if(mode.equals("stops") || mode.equals("routes")){
            var listRows=mode.equals("routes")?routeChoices:stops;
            var stopH=bodyH+2*gap;
            var stopPage=available/stopH;
            if(stopPage<1){stopPage=1;}
            if(stopPage>4){stopPage=4;}
            // Stretch the rows within the available area, but never into the footer.
            stopH=available/stopPage;
            if(hybridHands && isRound && w>=300){
                // Keep one list item on either side of the hands. No motor API.
                stopH=h/2-h*8/100-rowsY;
                if(stopH>rowsEnd-h/2-h*8/100){stopH=rowsEnd-h/2-h*8/100;}
                if(stopH>=bodyH+2*gap){stopPage=2;}
                else{stopPage=1;stopH=rowsEnd-h/2-h*8/100;}
            }
            if(cursor>=listRows.size()){cursor=listRows.size()>0?listRows.size()-1:0;}
            first=(cursor/stopPage)*stopPage;
            page=(first/stopPage)+1;
            pages=(listRows.size()+stopPage-1)/stopPage;
            for(var i=first;i<listRows.size() && i<first+stopPage;i++){
                if(hybridHands && isRound && w>=300){
                    y=(stopPage==2 && i==first)?rowsY:h/2+h*8/100;
                }
                var s=listRows[i];
                var dist=mode.equals("stops")?s["distance"]:null;
                var display=mode.equals("routes")?(s["line"]+" · "+s["direction"]+(isFavoriteRoute(s)?" ★":"")):s["name"];
                if(mode.equals("stops") && repairOldId!=null){display+=" · "+s["id"];}
                var textY=y+(stopH-bodyH)/2;
                var inset=safeInset(w,h,textY,bodyH,isRound)+gap;
                var distanceY=y+(stopH-metaH)/2;
                var distanceInset=safeInset(w,h,distanceY,metaH,isRound)+gap;
                var distanceText=dist==null?"":dist.toString()+" m";
                var distanceW=dist==null?0:dc.getTextWidthInPixels(distanceText,metaFont)+gap;
                var labelRight=w-inset;
                if(dist!=null && w-distanceInset-distanceW<labelRight){labelRight=w-distanceInset-distanceW;}
                var labelW=labelRight-inset;
                if(i==cursor){
                    var boxY=y+1;
                    var boxH=stopH-2;
                    var boxInset=safeInset(w,h,boxY,boxH,isRound);
                    // The highlight may be narrower than the text chord; all text
                    // remains within its own safe band independently.
                    if(boxH>0 && w-2*boxInset>0){
                        dc.setColor(Graphics.COLOR_DK_GRAY,Graphics.COLOR_TRANSPARENT);
                        dc.fillRoundedRectangle(boxInset,boxY,w-2*boxInset,boxH,5);
                    }
                    marquee(dc,"selected",inset,textY,labelW,bodyFont,display,white,false);
                }else if(labelW>0){txt(dc,inset,textY,bodyFont,fit(dc,display,bodyFont,labelW),white,left);}
                if(dist!=null){txt(dc,w-distanceInset-1,distanceY,metaFont,distanceText,grey,right);}
                y+=stopH;
            }
            if(listRows.size()==0){
                var emptyList=mode.equals("routes")?"Žádné linky":(repairOldId!=null?(busy?"Hledám zastávku…":"Náhrada nenalezena"):"Žádné zastávky");
                responsiveEmpty(dc,w,h,(hybridHands && isRound && w>=300)?h/2+h*8/100:rowsY,rowsEnd,bodyFont,emptyList,isRound);
            }
        }else{
            var rows=displayRows();
            var lineGap=2;
            var minRowH=bodyH+metaH+lineGap+4;
            boardPageSize=available/minRowH;
            if(boardPageSize<1){boardPageSize=1;}
            var maxRows=isRound?3:(w<300?2:4);
            if(boardPageSize>maxRows){boardPageSize=maxRows;}
            var rowH=available/boardPageSize;
            if(hybridHands && isRound && w>=300){
                // Two slots separated by the 16% high central resting-hands band.
                rowH=h/2-h*8/100-rowsY;
                if(rowH>rowsEnd-h/2-h*8/100){rowH=rowsEnd-h/2-h*8/100;}
                if(rowH>=minRowH){boardPageSize=2;}
                else{boardPageSize=1;rowH=rowsEnd-h/2-h*8/100;}
            }
            if(cursor>=rows.size()){cursor=rows.size()>0?rows.size()-1:0;}
            first=(cursor/boardPageSize)*boardPageSize;
            page=(first/boardPageSize)+1;
            pages=(rows.size()+boardPageSize-1)/boardPageSize;

            for(var i=first;i<rows.size() && i<first+boardPageSize;i++){
                if(hybridHands && isRound && w>=300){
                    y=(boardPageSize==2 && i==first)?rowsY:h/2+h*8/100;
                }
                var d=rows[i];
                var remain=(d["departure"]-now+59)/60;
                // Keep the existing transport colours and delay/data semantics.
                var badgeColor=Graphics.COLOR_BLUE;
                if(d["type"]==0 || d["type"]==900){badgeColor=red;}
                else if(d["type"]==11 || d["type"]==800){badgeColor=Graphics.COLOR_DK_GREEN;}
                else if(d["type"]==2){badgeColor=Graphics.COLOR_DK_GRAY;}

                var badgeH=bodyH+4;
                var badgeY=y+(rowH-badgeH)/2;
                var badgeX=safeInset(w,h,badgeY,badgeH,isRound);
                var badgeW=w*15/100;
                var lineWidth=dc.getTextWidthInPixels(d["line"].toString(),bodyFont)+8;
                if(lineWidth>badgeW){badgeW=lineWidth;}
                if(badgeW>w/5){badgeW=w/5;}

                var source=sourceLabel(d);
                var stale=fetched==0 || now-fetched>120 || now<fetched || (d["observed"]!=null && now-d["observed"]>120);
                var label=stale?"Stará data":(source.equals("JŘ")?"Jízdní řád":(source.equals("ODH")?"Odhad":"Živě"));
                if(!stale && d["delay"]!=null && d["delay"]>=60){label+=" +"+((d["delay"]+30)/60).toString()+"m";}
                if(d["platform"]!=null && !d["platform"].equals("")){label+=" · st. "+d["platform"];}
                var eta=remain<=0?"teď":remain.toString()+"'";
                var etaY=y+(rowH-titleH)/2;
                var etaInset=safeInset(w,h,etaY,titleH,isRound);
                var etaX=w-etaInset-1;
                var etaW=dc.getTextWidthInPixels(eta,titleFont);
                var textH=bodyH+metaH+lineGap;
                var dataY=y+(rowH-textH)/2;
                var bodyInset=safeInset(w,h,dataY,textH,isRound);
                var bodyX=badgeX+badgeW+gap;
                if(bodyX<bodyInset){bodyX=bodyInset;}
                var bodyRight=etaX-etaW-gap;
                if(bodyRight>w-bodyInset){bodyRight=w-bodyInset;}
                var bodyW=bodyRight-bodyX;
                dc.setColor(badgeColor,Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(badgeX,badgeY,badgeW,badgeH,5);
                txt(dc,badgeX+badgeW/2,badgeY+(badgeH-bodyH)/2,bodyFont,fit(dc,d["line"],bodyFont,badgeW-4),white,mid);
                marquee(dc,"dir"+(i-first).toString(),bodyX,dataY,bodyW,bodyFont,d["direction"],white,false);
                marquee(dc,"meta"+(i-first).toString(),bodyX,dataY+bodyH+lineGap,bodyW,metaFont,label,grey,false);
                var color=stale?grey:(source.equals("JŘ")?white:Graphics.COLOR_GREEN);
                txt(dc,etaX,etaY,titleFont,eta,color,right);
                if(!hybridHands && i+1<rows.size() && i+1<first+boardPageSize){
                    var lineY=y+rowH-1;
                    var lineInset=safeInset(w,h,lineY,1,isRound)+gap;
                    dc.setColor(Graphics.COLOR_DK_GRAY,Graphics.COLOR_TRANSPARENT);
                    if(lineInset<w/2){dc.drawLine(lineInset,lineY,w-lineInset-1,lineY);}
                }
                y+=rowH;
            }
            if(rows.size()==0){
                var empty=stopId==null?"Vyber zastávku":(onlyFavorites && favoriteRoutes.size()==0?"Ulož oblíbený spoj":"Žádné další odjezdy");
                responsiveEmpty(dc,w,h,(hybridHands && isRound && w>=300)?h/2+h*8/100:rowsY,rowsEnd,bodyFont,empty,isRound);
            }
        }

        var footer=message;
        var footerInset=safeInset(w,h,footerY,metaH+1,isRound)+(isRound?w/50:0);
        var footerW=w-2*footerInset;
        if(footer.equals("")){
            if(mode.equals("stops") || mode.equals("routes")){footer="START vybrat";}
            else if(fetched>0){
                var age=now-fetched;
                if(age<0){age=0;}
                footer=(age>120?"STARÁ DATA · ":"KORDIS JMK · ")+age.toString()+"s";
                if(age<=120 && dc.getTextWidthInPixels(footer,metaFont)>footerW){
                    footer="KORDIS · "+age.toString()+"s";
                }
            }else{footer="START obnovit";}
        }
        if(pages>1){
            var suffix="  "+page.toString()+"/"+pages.toString();
            if(dc.getTextWidthInPixels(footer+suffix,metaFont)<=footerW){footer+=suffix;}
        }
        if(footerW>0){marquee(dc,"footer",footerInset,footerY,footerW,metaFont,footer,grey,true);}
    }

    function onUpdate(dc as Dc) as Void {
        // Preserve the exactly tested rendering on FR955 and other small round MIP devices.
        var device=System.getDeviceSettings();
        var isRound=device.screenShape==System.SCREEN_SHAPE_ROUND;
        if(!isRound || dc.getWidth()>=300){
            drawResponsive(dc,isRound);
            return;
        }
        var w=dc.getWidth();
        var h=dc.getHeight();
        var center=w/2;
        var now=Time.now().value();
        animate=false;
        dc.setColor(Graphics.COLOR_BLACK,Graphics.COLOR_BLACK);dc.clear();
        var white=Graphics.COLOR_WHITE;
        var red=Graphics.COLOR_RED;
        var grey=Graphics.COLOR_LT_GRAY;
        var left=Graphics.TEXT_JUSTIFY_LEFT;
        var mid=Graphics.TEXT_JUSTIFY_CENTER;
        var right=Graphics.TEXT_JUSTIFY_RIGHT;

        // The layout is sized against the actual Garmin font metrics.
        // On FR955 we aim for three departure rows, with room for both lines.
        var detailFont=Graphics.FONT_XTINY;
        var titleFont=Graphics.FONT_TINY;
        var detailH=dc.getFontHeight(detailFont);
        var titleH=dc.getFontHeight(titleFont);
        var top=21;
        var titleY=top+detailH+3;
        var rowsY=titleY+titleH+7;
        var footerY=h-37;
        if(footerY>h-h/10-detailH){footerY=h-h/10-detailH;}
        var heading=mode.equals("board")?(onlyFavorites?"OBLÍBENÉ SPOJE":(transportMask!=15?"FILTROVANÉ ODJEZDY":"Šalina Live")):"Šalina Live";
        // SALINALIVE 0.5: touch header
        if (System.getDeviceSettings().isTouchScreen && (System.getDeviceSettings().screenWidth >= 300 || System.getDeviceSettings().screenShape != System.SCREEN_SHAPE_ROUND) && heading.equals("Šalina Live")) { heading = "MENU"; }
        txt(dc,center,top,detailFont,fit(dc,heading,detailFont,w-100),red,mid);
        var title=mode.equals("stops")?(repairOldId!=null?"Vyber náhradu":"Zastávky"):(mode.equals("routes")?"Vyber spoj":(stopId==null?"Odjezdy":stopName));
        marquee(dc,"title",34,titleY,w-68,titleFont,title,white,true);
        dc.setColor(Graphics.COLOR_DK_GRAY,Graphics.COLOR_TRANSPARENT);
        dc.drawLine(47,rowsY-4,w-47,rowsY-4);

        var first=0;
        var page=1;
        var pages=1;
        var y=rowsY;
        if(mode.equals("stops") || mode.equals("routes")){
            var listRows=mode.equals("routes")?routeChoices:stops;
            var stopH=titleH+9;
            var stopPage=(footerY-rowsY-4)/stopH;
            if(stopPage<1){stopPage=1;}
            if(stopPage>4){stopPage=4;}
            if(cursor>=listRows.size()){cursor=listRows.size()>0?listRows.size()-1:0;}
            first=(cursor/stopPage)*stopPage;
            page=(first/stopPage)+1;
            pages=(listRows.size()+stopPage-1)/stopPage;
            for(var i=first;i<listRows.size() && i<first+stopPage;i++){
                var s=listRows[i];var dist=mode.equals("stops")?s["distance"]:null;
                var display=mode.equals("routes")?(s["line"]+" · "+s["direction"]+(isFavoriteRoute(s)?" ★":"")):s["name"];
                // Same-name stops remain separate; their IDs distinguish candidates.
                if(mode.equals("stops") && repairOldId!=null){display+=" · "+s["id"];}
                if(i==cursor){
                    dc.setColor(Graphics.COLOR_DK_GRAY,Graphics.COLOR_TRANSPARENT);
                    dc.fillRoundedRectangle(31,y,w-62,stopH-4,5);
                }
                var distanceText=dist==null?"":dist.toString()+" m";
                var distanceW=dist==null?0:dc.getTextWidthInPixels(distanceText,detailFont)+7;
                var labelW=w-78-distanceW;
                if(i==cursor){marquee(dc,"selected",39,y+2,labelW,titleFont,display,white,false);}
                else{txt(dc,39,y+2,titleFont,fit(dc,display,titleFont,labelW),white,left);}
                if(dist!=null){txt(dc,w-39,y+4,detailFont,distanceText,grey,right);}
                y+=stopH;
            }
            if(listRows.size()==0){
                var emptyList=mode.equals("routes")?"Žádné linky":(repairOldId!=null?(busy?"Hledám zastávku…":"Náhrada nenalezena"):"Žádné zastávky");
                txt(dc,center,116,titleFont,fit(dc,emptyList,titleFont,w-55),white,mid);
            }
        }else{
            var rows=displayRows();
            var minRowH=detailH*2+6;
            if(minRowH<43){minRowH=43;}
            boardPageSize=(footerY-rowsY-5)/minRowH;
            if(boardPageSize<1){boardPageSize=1;}
            // SALINALIVE 0.5: adaptive board page cap
            var salinaMaxRows = ((System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND) ? 3 : 4);
            if (boardPageSize > salinaMaxRows) { boardPageSize = salinaMaxRows; }
            var rowH=(footerY-rowsY-5)/boardPageSize;
            if(cursor>=rows.size()){cursor=rows.size()>0?rows.size()-1:0;}
            first=(cursor/boardPageSize)*boardPageSize;
            page=(first/boardPageSize)+1;
            pages=(rows.size()+boardPageSize-1)/boardPageSize;
            for(var i=first;i<rows.size() && i<first+boardPageSize;i++){
                var d=rows[i];
                var remain=(d["departure"]-now+59)/60;
                var badgeColor=Graphics.COLOR_BLUE;
                if(d["type"]==0 || d["type"]==900){badgeColor=red;}
                else if(d["type"]==11 || d["type"]==800){badgeColor=Graphics.COLOR_DK_GREEN;}
                else if(d["type"]==2){badgeColor=Graphics.COLOR_DK_GRAY;}
                var badgeX=30;
                var badgeW=43;
                var badgeH=detailH+8;
                var badgeY=y+((rowH-badgeH)/2)-2;
                dc.setColor(badgeColor,Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(badgeX,badgeY,badgeW,badgeH,5);
                txt(dc,badgeX+badgeW/2,badgeY+4,detailFont,fit(dc,d["line"],detailFont,badgeW-4),white,mid);

                var source=sourceLabel(d);
                var stale=fetched==0 || now-fetched>120 || now<fetched || (d["observed"]!=null && now-d["observed"]>120);
                var label=stale?"Stará data":(source.equals("JŘ")?"Jízdní řád":(source.equals("ODH")?"Odhad":"Živě"));
                if(!stale && d["delay"]!=null && d["delay"]>=60){label+=" +"+((d["delay"]+30)/60).toString()+"m";}
                if(d["platform"]!=null && !d["platform"].equals("")){label+=" · st. "+d["platform"];}
                var eta=remain<=0?"teď":remain.toString()+"'";
                var etaW=dc.getTextWidthInPixels(eta,titleFont);
                var etaX=w-31;
                var bodyX=80;
                var bodyW=etaX-etaW-bodyX-7;
                var dataY=y+((rowH-2*detailH-2)/2);
                // The second text baseline is derived from the first line's real height.
                marquee(dc,"dir"+(i-first).toString(),bodyX,dataY,bodyW,detailFont,d["direction"],white,false);
                marquee(dc,"meta"+(i-first).toString(),bodyX,dataY+detailH+2,bodyW,detailFont,label,grey,false);
                var color=stale?grey:(source.equals("JŘ")?white:Graphics.COLOR_GREEN);
                txt(dc,etaX,y+(rowH-titleH)/2-2,titleFont,eta,color,right);
                if(i+1<rows.size() && i+1<first+boardPageSize){
                    dc.setColor(Graphics.COLOR_DK_GRAY,Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(39,y+rowH-1,w-39,y+rowH-1);
                }
                y+=rowH;
            }
            if(rows.size()==0){
                var empty=stopId==null?"Vyber zastávku":(onlyFavorites && favoriteRoutes.size()==0?"Ulož oblíbený spoj":"Žádné další odjezdy");
                txt(dc,center,116,titleFont,fit(dc,empty,titleFont,w-55),white,mid);
            }
        }
        // Compact single footer; avoids running into the curved screen edge.
        var footer=message;
        if(footer.equals("")){
            if(mode.equals("stops") || mode.equals("routes")){footer="START vybrat";}
            else if(fetched>0){footer=(now-fetched>120?"STARÁ DATA · ":"KORDIS · ")+(now-fetched).toString()+"s";}
            else{footer="START obnovit";}
        }
        if(pages>1){
            var suffix="  "+page.toString()+"/"+pages.toString();
            if(dc.getTextWidthInPixels(footer+suffix,detailFont)<=w/2-8){footer+=suffix;}
        }
        txt(dc,center,footerY,detailFont,fit(dc,footer,detailFont,w/2-8),grey,mid);
    }
}

class SalinaDelegate extends WatchUi.BehaviorDelegate {
    var view;
    function initialize(v){BehaviorDelegate.initialize();view=v;}
    function onSelect() as Boolean {view.select();return true;}
    function onNextPage() as Boolean {view.move(1);return true;}
    function onPreviousPage() as Boolean {view.move(-1);return true;}
    function onMenu() as Boolean {view.menu();return true;}
    function onBack() as Boolean {if(view.mode.equals("routes") || (view.mode.equals("stops") && view.stopId!=null)){view.returnBoard();return true;}return false;}

    // SALINALIVE 0.5: touch menu and selection
    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var device = System.getDeviceSettings();
        // Keep the tested FR955 / smaller MIP controls unchanged.
        if (device.screenShape == System.SCREEN_SHAPE_ROUND && device.screenWidth < 300) {
            return false;
        }
        var point = evt.getCoordinates();
        // Tap the upper area to open menu, otherwise use existing select.
        if (point[1] < device.screenHeight / 6) { return onMenu(); }
        return onSelect();
    }
}
class SalinaMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view;
    function initialize(v){Menu2InputDelegate.initialize();view=v;}
    function onSelect(item as MenuItem) as Void {
        var id=item.getId();
        if(id==:types){view.showTransportMenu();return;}
        if(id==:routes){view.showFavoriteRoutesMenu();return;}
        if(id==:search){WatchUi.switchToView(new WatchUi.TextPicker(""),new SalinaSearchDelegate(view),WatchUi.SLIDE_IMMEDIATE);return;}
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        if(id==:near){view.locate();}
        else if(id==:favs){view.showFavorites();}
        else if(id==:toggle){view.toggleFavorite();}
        else if(id==:refresh){view.returnBoard();}
        else if(id==:about){
            view.message="Jízdní řád / odhad / živě";WatchUi.requestUpdate();
        }
    }
}
class SalinaFilterDelegate extends WatchUi.Menu2InputDelegate {
    var view;
    function initialize(v){Menu2InputDelegate.initialize();view=v;}
    function onSelect(item as MenuItem) as Void {
        if(item.getId()==:done){onBack();return;}
        if(item instanceof WatchUi.ToggleMenuItem){
            if(!view.setTransport(item.getId(),item.isEnabled())){item.setEnabled(true);}
            WatchUi.requestUpdate();
        }
    }
    function onBack() as Void {WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);view.returnBoard();}
}
class SalinaFavoriteDelegate extends WatchUi.Menu2InputDelegate {
    var view;
    function initialize(v){Menu2InputDelegate.initialize();view=v;}
    function onSelect(item as MenuItem) as Void {
        var id=item.getId();
        if(id==:add){WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);view.loadRoutes();}
        else if(id==:fromBoard){WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);view.routesFromBoard();}
        else if(id==:done){onBack();}
        else if(id==:only && item instanceof WatchUi.ToggleMenuItem){view.setOnlyFavorites(item.isEnabled());}
        else if(id instanceof Number){view.removeRoute(id);view.showFavoriteRoutesMenu();}
    }
    function onBack() as Void {WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);view.returnBoard();}
}
class SalinaRouteChoiceDelegate extends WatchUi.Menu2InputDelegate {
    var view;
    var route;
    function initialize(v,d){Menu2InputDelegate.initialize();view=v;route=d;}
    function onSelect(item as MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);view.toggleRoute(route,item.getId()==:whole);
    }
}
class SalinaSearchDelegate extends WatchUi.TextPickerDelegate {
    var view;
    function initialize(v){TextPickerDelegate.initialize();view=v;}
    function onTextEntered(text as String,changed as Boolean) as Boolean {view.searchStops(text);return true;}
    function onCancel() as Boolean {return true;}
}
