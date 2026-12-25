import re,json,sys,trial,pathlib
B=trial.B; drop=json.loads((B/'drop.json').read_text()) if (B/'drop.json').exists() else {}
n=0; other=set()
why=json.loads((B/'why.json').read_text()) if (B/'why.json').exists() else {}
for f,l,msg in set(re.findall(r'(?:TrialTests|Portable)/([\w+]+\.swift):(\d+):\d+: error: (.*)',(B/sys.argv[1]).read_text())):
    if f=='Host.swift': other.add((f,l,msg)); continue
    s=trial.load(trial.SRC/f); hit=False
    for a,b,name,kind,owner in trial.members(s):
        if a<=int(l)-1<=b:
            hit=True
            if kind in('open','close','import'): other.add((f,l,msg)); continue
            e=[name,owner or '']
            if e not in drop.setdefault(f,[]): drop[f].append(e); n+=1
            why.setdefault(f+':'+name,[]).append(msg)
    if not hit: other.add((f,l,msg))
(B/'drop.json').write_text(json.dumps(drop)); (B/'why.json').write_text(json.dumps(why))
print('dropped',n); [print('OTHER',*o) for o in sorted(other)[:15]]
sys.exit(0 if n else 1)
