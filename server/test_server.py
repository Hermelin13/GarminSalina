import io, sqlite3, tempfile, time, unittest, zipfile
from datetime import date
from pathlib import Path
import server

class TransitTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.db=Path(self.tmp.name)/'gtfs.sqlite';mem=io.BytesIO()
        fixture={
            'stops.txt':'stop_id,stop_name,stop_lat,stop_lon,location_type,parent_station,platform_code\nA,Brno test,49.19,16.61,1,,\nA1,Brno test,49.19,16.61,0,A,1\nB,Ulice,49.2,16.61,0,,2\nC,Konec,49.21,16.61,0,,\n',
            'routes.txt':'route_id,route_short_name,route_type\nR,N99,3\n',
            'trips.txt':'route_id,service_id,trip_id,trip_headsign\nR,WK,NIGHT,Konec\n',
            'stop_times.txt':'trip_id,arrival_time,departure_time,stop_id,stop_sequence,pickup_type\nNIGHT,24:50:00,24:50:00,A1,1,0\nNIGHT,25:00:00,25:01:00,B,2,0\nNIGHT,25:10:00,25:10:00,C,3,0\n',
            'calendar.txt':'service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nWK,1,1,1,1,1,1,1,20261201,20261231\n',
            'calendar_dates.txt':'service_id,date,exception_type\nWK,20261220,2\n'}
        with zipfile.ZipFile(mem,'w') as z:
            for k,v in fixture.items():z.writestr(k,v)
        server.import_gtfs(mem.getvalue(),self.db);self.c=sqlite3.connect(self.db);self.c.row_factory=sqlite3.Row
        self.day=date(2026,12,15);self.base=server.start_of_service(self.day);self.now=self.base+24*3600+49*60
    def tearDown(self):self.c.close();self.tmp.cleanup()
    def test_midnight_and_parent(self):
        b=server.board(self.c,'A',self.now,(0,{},{}));d=b['departures'][0];self.assertEqual(d['line'],'N99');self.assertEqual(d['departure']-self.now,60);self.assertEqual(d['source'],'schedule');self.assertIsNone(d['delay'])
    def test_kordis_padded_stop_ids(self):
        self.assertEqual(server.stop_key("U01357Z04"),server.stop_key("U1357Z4"));self.assertNotEqual(server.stop_key("U01357Z04"),server.stop_key("U1357Z3"))
    def test_calendar_exception(self):self.assertNotIn('WK',server.active_services(self.c,date(2026,12,20)))
    def test_terminal_not_departure(self):self.assertEqual(server.board(self.c,'C',self.now,(0,{},{}))['departures'],[])
    def test_nearby_groups_platform(self):self.assertEqual(server.nearby(self.c,49.19,16.61)[0]['id'],'A')
    def test_cancelled(self):
        update={'timestamp':self.now,'day':'20261215','relation':3,'stops':[]};self.assertEqual(server.board(self.c,'A',self.now,(self.now,{}, {'NIGHT':[update]}))['departures'],[])
    def test_direct_trip_update(self):
        # protobuf departure event field 1 delay = 120 sec
        update={'timestamp':self.now,'day':'20261215','relation':0,'stops':[{1:1,3:b'\x08\x78'}]};d=server.board(self.c,'A',self.now,(self.now,{}, {'NIGHT':[update]}))['departures'][0];self.assertEqual((d['source'],d['delay']),('live',120))
    def test_gps_estimate(self):
        now=self.base+24*3600+52*60;pos={'timestamp':now,'stop':'A1','seq':1,'status':1,'lat':49.19,'lon':16.61,'day':'20261215'}
        b=server.board(self.c,'B',now,(now,{'NIGHT':[pos]},{}));d=b['departures'][0];self.assertEqual((d['source'],d['delay']),('estimate',120))
    def test_stale_gps_schedule(self):
        pos={'timestamp':self.now-200,'stop':'A1','seq':1,'status':1,'lat':49.19,'lon':16.61,'day':'20261215'}
        self.assertEqual(server.board(self.c,'A',self.now,(self.now,{'NIGHT':[pos]},{}))['departures'][0]['source'],'schedule')

if __name__=='__main__':unittest.main()
