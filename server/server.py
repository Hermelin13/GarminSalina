#!/usr/bin/env python3
"""Read-only compact departure API for Garmin; Python 3.11+, no dependencies."""
import argparse, csv, io, json, math, os, re, sqlite3, threading, time, urllib.parse, urllib.request, zipfile
from contextlib import closing
from collections import defaultdict
from datetime import datetime, date, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from zoneinfo import ZoneInfo

GTFS='https://kordis-jmk.cz/gtfs/gtfs.zip'
REALTIME='https://kordis-jmk.cz/gtfs/gtfsReal.dat'
ATTRIBUTION='Statutární město Brno, KORDIS JMK — data.brno.cz'
TZ=ZoneInfo('Europe/Prague')
DB=Path(os.environ.get('SALINA_DB','data/gtfs.sqlite'))

def download(url):
    with urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'SalinaBrno/0.3 (personal transit board)'}),timeout=30) as r: return r.read()

def seconds(s):
    h,m,s=map(int,s.split(':')); return h*3600+m*60+s

def start_of_service(d):
    # GTFS defines day start as local noon minus 12 hours in absolute time.
    return int(datetime(d.year,d.month,d.day,12,tzinfo=TZ).timestamp())-43200

def rows(z,name):
    if name not in z.namelist(): return iter(())
    return csv.DictReader(io.TextIOWrapper(z.open(name),encoding='utf-8-sig',newline=''))

def import_gtfs(raw,dest=DB):
    dest=Path(dest);dest.parent.mkdir(parents=True,exist_ok=True);tmp=dest.with_suffix('.tmp')
    if tmp.exists():tmp.unlink()
    with zipfile.ZipFile(io.BytesIO(raw)) as z, closing(sqlite3.connect(tmp)) as c:
        c.executescript('''PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF;
        CREATE TABLE stops(id TEXT PRIMARY KEY,name TEXT,lat REAL,lon REAL,parent TEXT,kind INTEGER,platform TEXT);
        CREATE TABLE routes(id TEXT PRIMARY KEY,line TEXT,kind INTEGER);
        CREATE TABLE trips(id TEXT PRIMARY KEY,route TEXT,service TEXT,headsign TEXT);
        CREATE TABLE times(trip TEXT,stop TEXT,seq INTEGER,arr INTEGER,dep INTEGER,pickup INTEGER);
        CREATE TABLE cal(service TEXT PRIMARY KEY,start TEXT,end TEXT,days TEXT);
        CREATE TABLE exc(service TEXT,day TEXT,kind INTEGER);
        CREATE TABLE meta(imported INTEGER);''')
        c.executemany('INSERT INTO stops VALUES(?,?,?,?,?,?,?)',((r['stop_id'],r['stop_name'],float(r['stop_lat'] or 0),float(r['stop_lon'] or 0),r.get('parent_station',''),int(r.get('location_type') or 0),r.get('platform_code','')) for r in rows(z,'stops.txt')))
        c.executemany('INSERT INTO routes VALUES(?,?,?)',((r['route_id'],r['route_short_name'],int(r['route_type'])) for r in rows(z,'routes.txt')))
        c.executemany('INSERT INTO trips VALUES(?,?,?,?)',((r['trip_id'],r['route_id'],r['service_id'],r['trip_headsign']) for r in rows(z,'trips.txt')))
        c.executemany('INSERT INTO times VALUES(?,?,?,?,?,?)',((r['trip_id'],r['stop_id'],int(r['stop_sequence']),seconds(r['arrival_time']),seconds(r['departure_time']),int(r.get('pickup_type') or 0)) for r in rows(z,'stop_times.txt') if r['departure_time'] and r['arrival_time']))
        c.executemany('INSERT INTO cal VALUES(?,?,?,?)',((r['service_id'],r['start_date'],r['end_date'],''.join(r[x] for x in ('monday','tuesday','wednesday','thursday','friday','saturday','sunday'))) for r in rows(z,'calendar.txt')))
        c.executemany('INSERT INTO exc VALUES(?,?,?)',((r['service_id'],r['date'],int(r['exception_type'])) for r in rows(z,'calendar_dates.txt')))
        c.execute('INSERT INTO meta VALUES(?)',(int(time.time()),));c.executescript('CREATE INDEX times_stop ON times(stop,dep);CREATE INDEX times_trip ON times(trip,seq);CREATE INDEX stops_parent ON stops(parent);CREATE INDEX exc_day ON exc(day);')
        c.commit()
    # Windows cannot replace a SQLite file while another handle still holds it.
    # Close the import connection explicitly and retry brief concurrent reads.
    for attempt in range(12):
        try:
            os.replace(tmp,dest)
            break
        except PermissionError:
            if attempt==11:raise
            time.sleep(.25)

def active_services(c,d):
    day=d.strftime('%Y%m%d');services={r[0] for r in c.execute('SELECT service,days FROM cal WHERE start<=? AND end>=?',(day,day)) if r[1][d.weekday()]=='1'}
    for service,kind in c.execute('SELECT service,kind FROM exc WHERE day=?',(day,)):
        if kind==1:services.add(service)
        elif kind==2:services.discard(service)
    return services

# Minimal protobuf wire decoder for standard GTFS-Realtime messages. Unknown fields ignored.
def varint(b,i):
    value=0
    for shift in range(0,70,7):
        x=b[i];i+=1;value|=(x&127)<<shift
        if x<128:return value,i
    raise ValueError('invalid protobuf varint')

def fields(b):
    i=0
    while i<len(b):
        tag,i=varint(b,i);f,w=tag>>3,tag&7
        if w==0:v,i=varint(b,i)
        elif w==2:n,i=varint(b,i);v=b[i:i+n];i+=n
        elif w in (1,5):n=8 if w==1 else 4;v=b[i:i+n];i+=n
        else:raise ValueError('unsupported protobuf wire type')
        if i>len(b):raise ValueError('truncated protobuf')
        yield f,v

def fdict(b):return dict(fields(b))
def txt(x):return x.decode('utf-8') if isinstance(x,bytes) else ''
def signed(x):return x-(1<<64) if x>=1<<63 else x

def decode_realtime(raw):
    import struct
    header=0;positions=defaultdict(list);updates=defaultdict(list)
    for key,value in fields(raw):
        if key==1:header=fdict(value).get(3,0)
        if key!=2:continue
        entity=fdict(value)
        if entity.get(2):continue
        if 4 in entity:
            v=fdict(entity[4]);trip=fdict(v.get(1,b''));tid=txt(trip.get(1));p=fdict(v.get(2,b''))
            if tid and 1 in p and 2 in p and v.get(5) and v.get(7):
                positions[tid].append({'timestamp':v[5],'stop':txt(v[7]),'seq':v.get(3),'status':v.get(4,2),'lat':struct.unpack('<f',p[1])[0],'lon':struct.unpack('<f',p[2])[0],'day':txt(trip.get(3))})
        if 3 in entity:
            trip_updates=list(fields(entity[3]));u=dict(trip_updates);trip=fdict(u.get(1,b''));tid=txt(trip.get(1))
            if tid:
                updates[tid].append({'timestamp':u.get(4,header),'day':txt(trip.get(3)),'relation':trip.get(4,0),'stops':[fdict(v) for f,v in trip_updates if f==2]})
    return header,dict(positions),dict(updates)

class Live:
    def __init__(self):self.lock=threading.Lock();self.result=(0,{},{});self.attempt=0
    def get(self,now):
        with self.lock:
            if now-self.attempt>=20:
                self.attempt=now
                try:self.result=decode_realtime(download(REALTIME))
                except Exception as e: print('Realtime not available:',type(e).__name__,flush=True)
            if not -30<=now-self.result[0]<=120:return (0,{}, {})
            return self.result

LIVE=Live()

def metres(a,b,c,d):
    x=(d-b)*math.cos(math.radians((a+c)/2))*111195;y=(c-a)*111195
    return math.hypot(x,y)

def nearby(c,lat,lon,limit=8):
    candidates=c.execute('SELECT * FROM stops WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?',(lat-.1,lat+.1,lon-.16,lon+.16)).fetchall();best={}
    for s in candidates:
        if not s['lat'] or not s['lon']:continue
        distance=metres(lat,lon,s['lat'],s['lon']);sid=s['parent'] or s['id']
        if sid not in best or distance<best[sid][0]:best[sid]=(distance,s)
    out=[]
    for sid,(dist,s) in sorted(best.items(),key=lambda x:x[1][0])[:limit]:
        parent=c.execute('SELECT * FROM stops WHERE id=?',(sid,)).fetchone() or s
        out.append({'id':parent['id'],'name':parent['name'],'distance':round(dist)})
    return out

def stop_key(value):
    # KORDIS realtime pads both numeric parts (U01357Z04), static GTFS does not (U1357Z4).
    m=re.fullmatch(r"U(\d+)([ZN])(\d+)",value)
    return (int(m[1]),m[2],int(m[3])) if m else value

def estimate(c,tid,d,base,now,positions):
    """Position-based estimate, never represented as operator's prediction."""
    eligible=[p for p in positions if -15<=now-p['timestamp']<=90 and (not p['day'] or p['day']==d.strftime('%Y%m%d'))]
    if len(eligible)!=1:return None
    p=eligible[0];seqs=c.execute('SELECT t.*,s.lat,s.lon FROM times t JOIN stops s ON s.id=t.stop WHERE t.trip=? ORDER BY t.seq',(tid,)).fetchall()
    # KORDIS publishes stop id; require unique match, or explicit sequence.
    matches=[i for i,s in enumerate(seqs) if stop_key(s['stop'])==stop_key(p['stop']) and (p['seq'] is None or s['seq']==p['seq'])]
    if len(matches)!=1:return None
    i=matches[0];s=seqs[i];dist=metres(p['lat'],p['lon'],s['lat'],s['lon'])
    if p['status']==1: # STOPPED_AT
        if dist>180:return None
        delta=p['timestamp']-(base+s['arr'])
        passed=s['seq']-1
    elif p['status'] in (0,2) and i>0: # approaching next stop; approximate progress
        prev=seqs[i-1];segment=metres(prev['lat'],prev['lon'],s['lat'],s['lon'])
        if segment<20 or metres(p['lat'],p['lon'],prev['lat'],prev['lon'])+dist>segment+max(150,segment*.7):return None
        frac=max(0,min(1,1-dist/segment));planned=base+prev['dep']+frac*(s['arr']-prev['dep']);delta=p['timestamp']-planned;passed=prev['seq']
    elif dist<=180:
        delta=p['timestamp']-(base+s['arr']);passed=s['seq']-1
    else:return None
    if not -300<=delta<=1800:return None # avoid wrong service day / stale vehicle match
    return max(0,round(delta)),passed,p['timestamp']

def prediction(seq,stop,planned,d,updates,now):
    for u in updates:
        if not -15<=now-u['timestamp']<=120 or (u['day'] and u['day']!=d.strftime('%Y%m%d')) or (not u['day'] and abs(planned-now)>3600):continue
        if u['relation'] in (3,7):return 'cancelled',planned,0,u['timestamp']
        if u['relation'] not in (0,):continue
        matches=[s for s in u['stops'] if (s.get(1)==seq if 1 in s else stop_key(txt(s.get(4)))==stop_key(stop))]
        if len(matches)!=1:continue
        s=matches[0]
        if s.get(5)==1:return 'cancelled',planned,0,u['timestamp']
        if s.get(5)==2:continue
        if 3 not in s:continue
        event=fdict(s[3]);dep=event.get(2)
        if dep is None and 1 in event:dep=planned+signed(event[1])
        if dep is not None and abs(dep-planned)<14400:return 'live',dep,dep-planned,u['timestamp']
    return None

def transport_bit(kind):
    if kind==0 or 900<=kind<=999:return 1       # tram
    if kind==2 or 100<=kind<=199:return 2       # rail
    if kind==3 or 700<=kind<=799:return 4       # bus
    if kind==11 or 800<=kind<=899:return 8      # trolleybus
    return 16

def matches_favorites(line,kind,direction,favorites):
    # None = all; empty list = explicitly no favorites.
    return favorites is None or any(k==kind and l==line and (not d or d==direction) for k,l,d in favorites)

def stop_ids(c,stop_id):
    s=c.execute('SELECT * FROM stops WHERE id=?',(stop_id,)).fetchone()
    if not s:raise KeyError('unknown stop')
    return s,[stop_id]+[r[0] for r in c.execute('SELECT id FROM stops WHERE parent=?',(stop_id,))]

def route_choices(c,stop_id,now):
    # Include active services from the next week, not just the first few departures.
    s,ids=stop_ids(c,stop_id);q=','.join('?'*len(ids));today=datetime.fromtimestamp(now,TZ).date()
    active=set()
    for offset in range(8):active.update(active_services(c,today+timedelta(days=offset)))
    sql=f'''SELECT DISTINCT r.line,r.kind,p.headsign,p.service FROM times t JOIN trips p ON p.id=t.trip JOIN routes r ON r.id=p.route WHERE t.stop IN ({q}) AND t.pickup!=1 AND EXISTS (SELECT 1 FROM times next WHERE next.trip=t.trip AND next.seq>t.seq)'''
    unique={(r['line'],r['kind'],r['headsign']) for r in c.execute(sql,ids) if r['service'] in active}
    def natural(v):return tuple((0,int(x)) if x.isdigit() else (1,x.casefold()) for x in re.split(r'(\d+)',v))
    choices=sorted(unique,key=lambda v:(natural(v[0]),v[2].casefold(),v[1]))
    return {'stop':{'id':s['id'],'name':s['name']},'routes':[{'line':l,'type':k,'direction':d} for l,k,d in choices[:180]],'truncated':len(choices)>180,'attribution':ATTRIBUTION}

def board(c,stop_id,now,rt,limit=12,mode_mask=15,favorites=None):
    s,ids=stop_ids(c,stop_id);q=','.join('?'*len(ids));header,positions,updates=rt
    today=datetime.fromtimestamp(now,TZ).date();out=[];estimates={}
    end=c.execute('SELECT MAX(end) FROM cal').fetchone()[0]
    if not end or today.strftime('%Y%m%d')>end:raise RuntimeError('timetable expired')
    for d in [today-timedelta(days=1),today,today+timedelta(days=1)]:
        active=active_services(c,d);base=start_of_service(d)
        if not active:continue
        sql=f'''SELECT t.*,p.headsign,p.service,r.line,r.kind,s.platform FROM times t JOIN trips p ON p.id=t.trip JOIN routes r ON r.id=p.route JOIN stops s ON s.id=t.stop WHERE t.stop IN ({q}) AND t.pickup!=1 AND t.dep BETWEEN ? AND ? AND EXISTS (SELECT 1 FROM times next WHERE next.trip=t.trip AND next.seq>t.seq)'''
        for r in c.execute(sql,[*ids,now-base-1800,now-base+7200]):
            if r['service'] not in active:continue
            if mode_mask!=15 and not (mode_mask & transport_bit(r['kind'])):continue
            if not matches_favorites(r['line'],r['kind'],r['headsign'],favorites):continue
            planned=base+r['dep'];tid=r['trip'];kind='schedule';dep=planned;delay=0;stamp=None
            pred=prediction(r['seq'],r['stop'],planned,d,updates.get(tid,[]),now)
            if pred:
                kind,dep,delay,stamp=pred
                if kind=='cancelled':continue
            elif tid in positions:
                key=(tid,d)
                if key not in estimates:estimates[key]=estimate(c,tid,d,base,now,positions[tid])
                est=estimates[key]
                if est:
                    delay,passed,stamp=est
                    if r['seq']<=passed:continue
                    kind='estimate';dep=planned+delay
            if dep<now or dep>now+7200:continue
            out.append({'line':r['line'],'direction':r['headsign'],'type':r['kind'],'platform':r['platform'],'departure':dep,'scheduled':planned,'source':kind,'delay':delay if kind!='schedule' else None,'observed':stamp})
    out.sort(key=lambda r:r['departure']);return {'stop':{'id':s['id'],'name':s['name']},'generated':now,'feed':header,'departures':out[:limit],'attribution':ATTRIBUTION}

def connection():
    c=sqlite3.connect(DB);c.row_factory=sqlite3.Row;return c

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*a):pass # no logging of location or IP
    def do_GET(self):
        # SALINALIVE WEB 1.0: serve web UI before existing API
        from salina_web import serve_web as _salinalive_serve_web
        if _salinalive_serve_web(self):
            return
        u=urllib.parse.urlsplit(self.path);q=urllib.parse.parse_qs(u.query);now=int(time.time())
        def arg(k,default=''):return q.get(k,[default])[0]
        try:
            with closing(connection()) as c:
                if u.path=='/nearby':
                    lat,lon=float(arg('lat')),float(arg('lon'))
                    if not -90<=lat<=90 or not -180<=lon<=180:raise ValueError('invalid coordinates')
                    data={'stops':nearby(c,lat,lon),'attribution':ATTRIBUTION}
                elif u.path=='/departures':
                    mask=int(arg('mode_mask','15'))
                    if not 0<=mask<=15:raise ValueError('invalid mode mask')
                    favorites=None
                    if arg('favorite_only')=='1':
                        favorites=[]
                        for i in range(10):
                            f=arg('fav'+str(i))
                            if not f:continue
                            k,l,d=f.split('|',2)
                            if not l or len(l)>20 or len(d)>200:raise ValueError('invalid favorite')
                            favorites.append((int(k),l,d))
                    data=board(c,arg('stop_id'),now,LIVE.get(now),mode_mask=mask,favorites=favorites)
                elif u.path=='/lines':data=route_choices(c,arg('stop_id'),now)
                elif u.path=='/search':
                    data=search_stop_data(c,arg('q'),arg('exact')=='1')
                elif u.path=='/health':data={'ok':True,'imported':c.execute('SELECT imported FROM meta').fetchone()[0]}
                else:return self.reply(404,{'error':'not found'})
            self.reply(200,data)
        except KeyError:self.reply(404,{'error':'unknown stop'})
        except (ValueError,TypeError):self.reply(400,{'error':'invalid parameters'})
        except Exception as e:print('Request failed:',type(e).__name__,flush=True);self.reply(503,{'error':'data unavailable'})
    def reply(self,status,data):
        body=json.dumps(data,ensure_ascii=False,separators=(',',':')).encode();self.send_response(status);self.send_header('Content-Type','application/json; charset=utf-8');self.send_header('Cache-Control','no-store');self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)

# SALINALIVE 0.3.1: exact stop recovery search
# Preserve the original partial lookup for regular stop searches. Exact lookup
# explicitly reports truncation; the watch must not guess among ambiguous stops.
def search_stop_data(c, query, exact=False):
    import unicodedata
    def norm(value):
        return ''.join(x for x in unicodedata.normalize('NFD',value.casefold()) if not unicodedata.combining(x))
    term=norm(query.strip())
    matches=[]
    if term:
        for r in c.execute('SELECT id,name FROM stops WHERE kind=1 OR parent="" ORDER BY name,id'):
            name=norm(r['name'])
            if (name==term if exact else term in name):
                matches.append({'id':r['id'],'name':r['name']})
                if len(matches)==13:
                    break
    result={'stops':matches[:12]}
    if exact:
        result.update(exact=True,truncated=len(matches)>12)
    return result

def main():
    p=argparse.ArgumentParser();p.add_argument('--host',default='127.0.0.1');p.add_argument('--port',type=int,default=8080);p.add_argument('--import-only',action='store_true');p.add_argument('--gtfs-file');args=p.parse_args()
    if args.import_only or not DB.exists() or time.time()-DB.stat().st_mtime>86400:
        try:import_gtfs(Path(args.gtfs_file).read_bytes() if args.gtfs_file else download(GTFS))
        except Exception:
            if not DB.exists() or args.import_only:raise
    if args.import_only:return
    def refresh():
        while True:
            time.sleep(3600)
            if time.time()-DB.stat().st_mtime>86400:
                try:import_gtfs(download(GTFS))
                except Exception as e:print('GTFS refresh failed:',type(e).__name__,flush=True)
    threading.Thread(target=refresh,daemon=True).start(); print('Salina API',args.host,args.port,flush=True);ThreadingHTTPServer((args.host,args.port),Handler).serve_forever()
if __name__=='__main__':main()
