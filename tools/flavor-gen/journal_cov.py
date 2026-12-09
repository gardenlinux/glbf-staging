import json,collections,sys
d={k:v for k,v in json.load(open("/home/admin/project-glbf-massive-pkg-extravaganza/glbf-staging/tools/flavor-gen/flavor-coverage.json")).items() if v["total"]>0}
p="/home/admin/project-glbf-massive-pkg-extravaganza/PACKAGE-JOURNAL.md"; s=open(p).read()
a=s.index("## Flavor rootfs coverage"); b=s.index("\n---\n\n## GL image closure"); sec=s[a:b]
hist=sec[sec.index("### Most-common missing"):]; old={}
for l in hist.split("\n"):
    if l.startswith("| `"):
        pr=[x.strip() for x in l.strip("|").split("|")]; old[pr[0].strip("`")]=pr[2]
head=sec[:sec.index("flavor manifests ·")]; head=head[:head.rindex("**")]
rows=[];covs=[]
for cn,v in sorted(d.items()):
    t=v["total"]; h=len(set(v["have"])); c=round(100*h/t); covs.append(c)
    rows.append(f"| `{cn}` | {t} | {h} | {c}% | {'metal→cloud' if v.get('metal_kernel_cheat') else 'cloud'} |")
cnt=collections.Counter(m for v in d.values() for m in v["missing"])
tot=sum(v["total"] for v in d.values()); have=sum(len(set(v["have"])) for v in d.values())
nm=sum(1 for v in d.values() if v.get("metal_kernel_cheat"))
out=head+"\n".join([f"**{len(d)} flavor manifests · avg {round(sum(covs)/len(covs))}% feature-pkg coverage · {have}/{tot} slots ({100*have/tot:.1f}%)** (best {max(covs)}%, worst {min(covs)}%; {nm} carry the metal-kernel disclaimer). Regenerated 2026-12-09.","",
"| Flavor (cname) | GL pkgs | Shipped | Coverage | Kernel |","|---|---:|---:|---:|---|",*rows,"",
"### Most-common missing packages across flavors","","| Package | # flavors | Blocker class |","|---|---:|---|",
*[f"| `{p}` | {n} | {old.get(p,'?')} |" for p,n in cnt.most_common()]])+"\n"
s=s[:a]+out+s[b:]; open(p,"w").write(s); print(f"{have}/{tot}", cnt.most_common(4))
