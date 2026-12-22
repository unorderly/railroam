#!/usr/bin/env python3
"""Makes Mac/rails.json from OpenStreetMap: the lines long-distance
trains run on, reduced to one thin line each, and the stations they stop at.

Usage: python3 Tools/rails.py <folder for the downloads>
Data: © OpenStreetMap contributors, ODbL, https://www.openstreetmap.org/copyright
"""
import gzip, json, math, os, re, sys, time, urllib.parse, urllib.request
from collections import defaultdict

folder = os.path.abspath(sys.argv[1])
result = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Mac/rails.json")
TRAINS = 'relation["route"="train"]["service"~"^(high_speed|long_distance)$"](45.8,5.8,55.1,15.2)'
SOUTH, WEST, NORTH, EAST = 45.4, 4.2, 55.2, 16.6


def fetch(name, query, seconds):
    path = f"{folder}/{name}.json"
    wait = 10
    while not os.path.exists(path):
        try:
            request = urllib.request.Request("https://overpass-api.de/api/interpreter", urllib.parse.urlencode({"data": query}).encode(),
                                             {"User-Agent": "rail-map-import/1.0", "Accept-Encoding": "gzip"})
            with urllib.request.urlopen(request, timeout=seconds + 30) as reply:
                data = reply.read()
                if reply.headers.get("Content-Encoding") == "gzip": data = gzip.decompress(data)
            if "remark" in json.loads(data): raise ValueError("incomplete")
            open(path, "wb").write(data)
        except (OSError, ValueError) as error:
            print(name, error, "- trying again", flush=True)
            time.sleep(wait)
            wait = min(60, wait * 1.5)
    return json.load(open(path))["elements"]


def metres(a, b):
    return math.hypot(a[0] - b[0], (a[1] - b[1]) * math.cos(math.radians(a[0]))) * 111_195


def join(lines, key):
    """Puts lines together wherever exactly two of them meet."""
    lines = {i: l for i, l in enumerate(lines)}
    ends = defaultdict(set)
    for i, l in lines.items():
        ends[key(l[0])].add(i)
        ends[key(l[-1])].add(i)
    for place in list(ends):
        if len(ends[place]) != 2: continue
        a, b = ends[place]
        first, second = lines[a], lines[b]
        if key(first[0]) == key(first[-1]) or key(second[0]) == key(second[-1]): continue
        if key(first[-1]) != place: first = first[::-1]
        if key(second[0]) != place: second = second[::-1]
        lines[a] = first + second[1:]
        del lines[b], ends[place]
        far = ends[key(second[-1])]
        far.discard(b)
        far.add(a)
    return list(lines.values())


def evenly(line, step):
    out, left = [line[0]], step
    for a, b in zip(line, line[1:]):
        length = metres(a, b)
        at = left
        while at <= length:
            out.append((a[0] + (b[0] - a[0]) * at / length, a[1] + (b[1] - a[1]) * at / length))
            at += step
        left = at - length
    return out + [line[-1]]


def simple(line, tolerance):
    """Douglas-Peucker"""
    keep, stack = {0, len(line) - 1}, [(0, len(line) - 1)]
    while stack:
        i, j = stack.pop()
        a, b = line[i], line[j]
        k = math.cos(math.radians(a[0]))
        dx, dy = (b[1] - a[1]) * k, b[0] - a[0]
        length = dx * dx + dy * dy
        worst, index = 0, None
        for n in range(i + 1, j):
            px, py = (line[n][1] - a[1]) * k, line[n][0] - a[0]
            t = max(0, min(1, (px * dx + py * dy) / length)) if length else 0
            d = math.hypot(px - t * dx, py - t * dy) * 111_195
            if d > worst: worst, index = d, n
        if worst > tolerance:
            keep.add(index)
            stack += [(i, index), (index, j)]
    return [line[n] for n in sorted(keep)]


ways = fetch("ways", f'[out:json][timeout:180];{TRAINS};way(r)["railway"];out tags geom qt;', 180)
stops = fetch("stops", f"[out:json][timeout:120];{TRAINS};node(r);out body qt;", 120)

# Some trains only list platforms, which leaves out these.
more = fetch("more", '[out:json][timeout:60];node["railway"="station"]["name"~"^(Köln|Düsseldorf|Rostock|Saarbrücken|Aachen|Magdeburg) (Hbf|Hauptbahnhof)$"];out body;', 60)

groups = {True: [], False: []}
for way in ways:
    tags = way["tags"]
    if tags.get("railway") != "rail" or "service" in tags: continue
    line = [(p["lat"], p["lon"]) for p in way["geometry"] if p]
    if len(line) < 2 or not all(SOUTH < p[0] < NORTH and WEST < p[1] < EAST for p in line): continue
    speed = tags.get("maxspeed", "0")
    groups[tags.get("highspeed") == "yes" or (speed.isdigit() and int(speed) >= 200)].append(line)

# Every line has two tracks or more. The first one wins, others only add stretches further away.
STEP, NEAR = 50, 90
marks = defaultdict(list)
def cell(p): return int(p[0] / 0.001), int(p[1] / 0.0015)
def known(p, line):
    x, y = cell(p)
    best = None
    for i in (x - 1, x, x + 1):
        for j in (y - 1, y, y + 1):
            for q, other in marks[i, j]:
                if other != line:
                    d = metres(p, q)
                    if d < NEAR and (best is None or d < best[0]): best = (d, q)
    return best and best[1]

output, number = {}, 0
for fast in (True, False):
    tracks = join(groups[fast], lambda p: p)
    tracks.sort(key=lambda l: -sum(metres(a, b) for a, b in zip(l, l[1:])))
    runs = []
    for track in tracks:
        number += 1
        run, new = [], 0
        for p in evenly(track, STEP):
            before = known(p, number)
            if before:
                if new * STEP >= 600: runs.append(run + [before])
                run, new = [before], 0
            else:
                run.append(p)
                new += 1
                marks[cell(p)].append((p, number))
        if new * STEP >= 600: runs.append(run)
    joined = join(runs, lambda p: (round(p[0] / 0.002), round(p[1] / 0.003)))
    output[fast] = [simple(l, 40) for l in joined]

stations = {}
for stop in stops + more:
    name = stop.get("tags", {}).get("name")
    if not name or not (SOUTH < stop["lat"] < NORTH and WEST < stop["lon"] < EAST): continue
    if not any(marks[cell((stop["lat"], stop["lon"]))[0] + i, cell((stop["lat"], stop["lon"]))[1] + j] for i in range(-3, 4) for j in range(-3, 4)): continue
    # As on the train's displays. Berlin and others have separate names for their lower platforms.
    name = re.sub(r" \((tief|Tief|oben)\)$", "", name.replace("Hauptbahnhof", "Hbf"))
    stations.setdefault(name, []).append((stop["lat"], stop["lon"]))
# These are named first when there's little room. After them, the more platforms long-distance trains use, the bigger the station.
BIG = ["Berlin Hbf", "Hamburg Hbf", "München Hbf", "Köln Hbf", "Frankfurt (Main) Hbf", "Zürich Hbf", "Stuttgart Hbf", "Hannover Hbf",
       "Leipzig Hbf", "Nürnberg Hbf", "Dresden Hbf", "Basel SBB", "Bern", "Genève-Cornavin", "Wien Hbf", "Amsterdam Centraal", "Bremen Hbf", "Erfurt Hbf",
       "Dortmund Hbf", "Düsseldorf Hbf", "Essen Hbf", "Mannheim Hbf", "Karlsruhe Hbf", "Kassel-Wilhelmshöhe", "Würzburg Hbf", "Freiburg (Breisgau) Hbf",
       "Halle (Saale) Hbf", "Lausanne", "Lugano", "Luzern", "St. Gallen", "Innsbruck Hbf", "Salzburg Hbf", "Rostock Hbf", "Kiel Hbf", "Münster (Westf) Hbf", "Saarbrücken Hbf", "Aachen Hbf", "Magdeburg Hbf"]
print("not found:", [n for n in BIG if n not in stations])
stations = sorted(stations.items(), key=lambda s: (BIG.index(s[0]) if s[0] in BIG else len(BIG), -len(s[1]), s[0]))

def flat(line): return [round(v, 5) for p in line for v in p]
json.dump({"fast": [flat(l) for l in output[True]], "other": [flat(l) for l in output[False]],
           "stations": [{"name": n, "lat": round(sum(p[0] for p in ps) / len(ps), 5), "lon": round(sum(p[1] for p in ps) / len(ps), 5)} for n, ps in stations]},
          open(result, "w"), ensure_ascii=False, separators=(",", ":"))
for fast, lines in output.items():
    print("fast" if fast else "other", len(lines), "lines", sum(len(l) for l in lines), "points",
          round(sum(metres(a, b) for l in lines for a, b in zip(l, l[1:])) / 1000), "km")
print(len(stations), "stations:", ", ".join(n for n, _ in stations[:25]), "|", os.path.getsize(result) // 1000, "kB")
