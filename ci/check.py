"""Offline checks for the handoff, independent golden cases and release evidence."""
import hashlib, json, math, re, sys
from pathlib import Path
from collections import deque
root = Path(__file__).resolve().parents[1]
def read(p): return json.loads((root/p).read_text())
def digest(p): return hashlib.sha256((root/p).read_bytes()).hexdigest()
rules = read("contracts/rules-v1.json")
cases = read("contracts/cases-v1.json")
shapes = {s["id"]: {(x,y) for y,row in enumerate(s["rows"]) for x,c in enumerate(row) if c=="#"} for s in rules["shapes"]}
assert [s["id"] for s in rules["shapes"]]==["I","O","T","J","L","S","Z"]
assert all(sum(c=="#" for row in s["rows"] for c in row)==4 for s in rules["shapes"])
assert (rules["width"],rules["height"],rules["features"])==(9,16,29)
for p in [root/"README.md",*(root/"docs").glob("*.md")]:
    for url in re.findall(r"\]\(([^)]+)\)",p.read_text()):
        if not url.startswith(("http:", "https:", "#")):
            assert (p.parent/url.split("#")[0]).exists(),(p,url)
for v in cases["rng"]:
    m=(1<<64)-1
    s=v["seed"]
    for expected in v["draws"]:
        while True:
            s=(s+0x9e3779b97f4a7c15)&m
            z=((s^(s>>30))*0xbf58476d1ce4e5b9)&m
            z=((z^(z>>27))*0x94d049bb133111eb)&m
            bucket=(z^(z>>31))>>61
            if bucket < len(shapes):
                assert list(shapes)[bucket]==expected
                break
def shift(a,dx,dy): return frozenset((x+dx,y+dy) for x,y in a)
def spawn(i): return shift(shapes[i],(8-max(x for x,y in shapes[i]))//2,0)
def legal(a,b): return not (a&b) and all(0<=x<9 and 0<=y<16 for x,y in a)
def move(a,b,c):
    u=min(x for x,y in a)
    v=min(y for x,y in a)
    h=max(y for x,y in a)-v+1
    if c in ("cw","ccw"):
        r={(u+h-1-(y-v),v+x-u) for x,y in a} if c=="cw" else {(u+y-v,v+max(i for i,j in a)-x) for x,y in a}
        return next((shift(r,d,0) for d in [0,-1,1,-2,2] if legal(shift(r,d,0),b)),a)
    s=shift(a,1 if c=="right" else -1,0)
    return s if legal(s,b) else a
def drop(a,b):
    while legal(shift(a,0,1),b): a=shift(a,0,1)
    merged=a|b
    rows=[y for y in range(16) if sum(j==y for i,j in merged)==9]
    return len(rows), {(x,y+sum(r>y for r in rows)) for x,y in merged if y not in rows}
def best(b,n):
    options=[]
    for i,p in enumerate(shapes):
        a=spawn(p)
        if not legal(a,b): continue
        queue=deque([a])
        seen={a}
        while queue:
            a=queue.popleft()
            k,end=drop(a,b)
            options.append((legal(spawn(n),end),k,-i,p))
            for c in ("left","right","cw","ccw"):
                s=move(a,b,c)
                if s not in seen: seen.add(s);queue.append(s)
    return max(options)
for t in cases["tests"]:
    b={(x,int(y)) for y,row in t["rows"].items() for x,c in enumerate(row) if c=="#"}
    p,n=t["piece"],t["preview"]
    a=spawn(p)
    result=dict(gameOver=not legal(a,b),points=0,lines=0,active=p,preview=n,used=0,rngDelta=0)
    for c in t["commands"]:
        if c=="wish":
            if not result["used"]:
                safe,k,order,p=best(b,n)
                a=spawn(p)
                result.update(active=p,used=1,suggestLines=k)
        elif c=="hardDrop":
            k,b=drop(a,b)
            result.update(lines=k,points=50*k*(k+1),occupied=len(b),nextActive=n,bottom="".join("#" if (x,15) in b else "." for x in range(9)))
        else: a=move(a,b,c)
    for key,val in t["expect"].items(): assert result[key]==val,(t["id"],key,result,val)
print("PASS: local links, 36 draws and",len(cases["tests"]),"rule fixtures using zero-value oracle")
manifest=root/"Models/manifest.json"
if "--release" in sys.argv and not manifest.is_file():
    raise SystemExit("Release blocked: no trained model manifest")
if "--release" in sys.argv or (manifest.is_file() and read("Models/manifest.json")["eligible"]):
    def check(cond,msg):
        if not cond: raise SystemExit("Release blocked: "+msg)
    m=read("Models/manifest.json")
    w=read("Models/value-v1.json")
    e=read("reports/evaluation.json")
    h=digest("Models/value-v1.json")
    check(m["sha256"]==e["sha256"]==h and m["eligible"] is True,"hash or eligibility")
    feat, hidden = rules["features"], rules["hidden"]
    check(w["schema"]==w["featureVersion"]==1 and w["architecture"]==[feat, hidden, 1] and w["rulesSHA256"]==digest("contracts/rules-v1.json"),"dimensions/rules")
    check(w["trainingSteps"]>=300000 and w["updates"]>0 and len(w["sourceCommit"])==40 and w["modelID"],"training metadata")
    for k,size in [("w1", feat * hidden),("b1", hidden),("w2", hidden),("b2", 1)]:
        check(len(w[k])==size and all(math.isfinite(x) for x in w[k]),k)
    av={}
    for policy in ["random","heuristic","network"]:
        runs=e["runs"][policy]
        check(len(runs)==100 and sorted(r["seed"] for r in runs)==list(range(2000000,2000100)),policy+" seeds")
        check(all(r["illegal"]==r["fallbacks"]==0 and 0<=r["lines"]<=4*r["pieces"] and 1<=r["pieces"]<=1000 for r in runs),policy+" run")
        av[policy]=sum(r["lines"] for r in runs)/100
    check(av["network"]>=max(1,1.5*av["random"],.8*av["heuristic"]),"quality floor")
    check(e["wish"]["verified"]>=100 and e["wish"]["mismatches"]==0,"wish oracle")
    print("Release evidence passed",av)
