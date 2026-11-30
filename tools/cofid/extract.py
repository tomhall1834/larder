import sys, json, collections
sys.path.insert(0, sys.argv[3])
import xlsx
z, sh = xlsx.sheets(sys.argv[1]); ss = xlsx.shared(z)
target = dict(sh)['1.3 Proximates']
def num(v):
    if v is None: return None
    v = v.strip()
    if v in ('Tr', 'tr'): return 0.0
    try: return round(float(v), 1)
    except ValueError: return None
out = []; groups = collections.Counter(); skipped = 0
for i, r in enumerate(xlsx.rows(z, target, ss)):
    if i < 3: continue
    r = r + [None] * (14 - len(r))
    code, name, group = r[0], r[1], r[3]
    kcal = num(r[12])
    if not code or not name or kcal is None: skipped += 1; continue
    e = {"c": code, "n": " ".join(name.split()), "g": group or "", "k": int(round(kcal)),
         "p": num(r[9]), "f": num(r[10]), "cb": num(r[11])}
    if (group or "").startswith("Q"): e["ml"] = 1
    out.append(e); groups[(group or "")[:1]] += 1
json.dump(out, open(sys.argv[2], "w"), ensure_ascii=False, separators=(",", ":"))
print(len(out), "foods, skipped", skipped); print(sorted(groups.items()))
