"""Refreshes the OpenStreetMap extracts in data/raw/osm. Run: python tools/fetch_osm.py [name ...]"""
import sys,os,urllib.request,urllib.parse,time,concurrent.futures as cf
os.makedirs('data/raw/osm',exist_ok=True)
A='[out:json][timeout:100];area["ISO3166-2"="GB-NIR"]->.n;'
Q={
'paths':A+'way[highway~"^(path|footway|bridleway|steps|track|cycleway)$"][footway!=sidewalk][footway!=crossing](area.n);out tags geom qt;',
'roads':A+'way[highway~"^(motorway|trunk|primary|secondary|tertiary|unclassified)$"](area.n);out tags geom qt;',
'streams':A+'way[waterway~"^(river|stream)$"](area.n);out tags geom qt;',
'water':A+'(way[natural=water](area.n);relation[natural=water](area.n););out geom qt;',
'woods':A+'(way[landuse=forest](area.n);way[natural=wood](area.n);relation[landuse=forest](area.n);relation[natural=wood](area.n););out geom qt;',
'poi':A+'(nwr[amenity=parking][name](area.n);nwr[amenity=parking](54.0,-6.5,54.3,-5.8);node[amenity=shelter](area.n);node[historic~"^(cairn|archaeological_site|monument|ruins)$"][name](area.n);nwr[natural~"^(cliff|cave_entrance|spring|waterfall)$"][name](area.n);nwr[waterway=waterfall](area.n);node[place~"^(town|village|city|hamlet)$"](area.n);node[emergency~"phone|mountain_rescue"](area.n););out tags center qt;',
'walls':'[out:json][timeout:100];(way[barrier=wall](54.05,-6.2,54.25,-5.85);way[natural=cliff](54.0,-6.6,54.3,-5.8););out tags geom qt;',
'streets':A+'way[highway~"^(residential|living_street|pedestrian|service)$"][service!~"^(driveway|parking_aisle|drive-through)$"][access!~"^(private|no)$"](area.n);out tags geom qt;',
'peaks':A+'(node[natural~"^(peak|saddle)$"](area.n);node[tourism=information][information](area.n););out;',
'routes':A+'relation[route~"^(hiking|foot|walking)$"](area.n);out geom;',
'coast':'[out:json][timeout:100];way[natural=coastline](53.9,-8.3,55.5,-5.3);out geom qt;',
'border':'[out:json][timeout:100];relation["ISO3166-2"="GB-NIR"][boundary=administrative];out geom;',
}
def go(k):
    for i,host in enumerate(("https://overpass-api.de/api/interpreter",)*3):
        try:
            t=time.time()
            r=urllib.request.Request(host,data=urllib.parse.urlencode({"data":Q[k]}).encode(),headers={"User-Agent":"ni-hill-data/0.1"})
            b=urllib.request.urlopen(r,timeout=100).read()
            open('data/raw/osm/'+k+'.json',"wb").write(b); return k,len(b),round(time.time()-t),b[-300:] if len(b)<2000 else ''
        except Exception as e: last=e; time.sleep(6)
    return k,str(last)
with cf.ThreadPoolExecutor(2) as p:
    for r in p.map(go,sys.argv[1:] or Q): print(r,flush=True)
