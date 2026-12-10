"""Static check: columns referenced in supabase-js query chains vs a real schema.
usage: python3 colcheck.py <app_dir> <schema.tsv>   (schema.tsv: table\tcolumn)"""
import re,sys,os,collections
app,schema=sys.argv[1],sys.argv[2]
cols=collections.defaultdict(set)
for line in open(schema):
    t,c=line.rstrip('\n').split('\t'); cols[t].add(c)
FROM=re.compile(r'\.from\(\s*["\']([a-z_]+)["\']\s*\)')
STR=r'(?:"([^"]*)"|\'([^\']*)\'|`([^`]*)`)'
CALL=re.compile(r'\.(select|eq|neq|gt|gte|lt|lte|in|is|not|order|ilike|like|contains|overlaps|match|filter)\(\s*'+STR,re.S)
OBJ=re.compile(r'\.(insert|update|upsert)\(\s*\{([^{}]*(?:\{[^{}]*\}[^{}]*)*)\}',re.S)
KEY=re.compile(r'(?:^|[,{\n])\s*([a-z_][a-z0-9_]*)\s*:',re.M)
def top_cols(sel):
    out=[];depth=0;cur=''
    for ch in sel:
        if ch=='(':depth+=1
        if ch==')':depth-=1
        if ch==',' and depth==0: out.append(cur);cur=''
        else: cur+=ch
    out.append(cur);res=[]
    for c in out:
        c=c.strip()
        if not c or c=='*' or '(' in c or '${' in c: continue
        c=c.split(':')[-1].split('::')[0].strip()   # alias:col / col::cast
        c=c.split('->')[0].strip()
        if c.startswith('...'): continue
        res.append(c)
    return res
issues=collections.defaultdict(set)
for root,_,files in os.walk(app):
    if 'node_modules' in root or '.next' in root: continue
    for f in files:
        if not f.endswith(('.ts','.tsx')): continue
        p=os.path.join(root,f); s=open(p,encoding='utf8',errors='ignore').read()
        ms=list(FROM.finditer(s))
        for i,m in enumerate(ms):
            t=m.group(1)
            if t not in cols: continue
            end=ms[i+1].start() if i+1<len(ms) else len(s)
            chunk=s[m.end():min(end,m.end()+1500)]
            # stop chunk at statement end ';' at depth 0 roughly
            semi=chunk.find(';\n'); chunk=chunk if semi<0 else chunk[:semi]
            line=s.count('\n',0,m.start())+1
            for cm in CALL.finditer(chunk):
                kind=cm.group(1); arg=next(g for g in cm.groups()[1:] if g is not None)
                if kind!='select' and '.' in arg.split('->')[0]:
                    continue   # filter on an embedded resource, e.g. .eq("jobs.company_id", …)
                names=top_cols(arg) if kind=='select' else ([arg.split('->')[0]] if kind!='filter' else [arg])
                for n in names:
                    if '.' in n or not re.fullmatch(r'[a-z_][a-z0-9_]*',n): continue
                    if n not in cols[t]: issues[(p,line,t)].add(n)
            for om in OBJ.finditer(chunk):
                body=re.sub(r'\{[^{}]*\}','{}',om.group(2))
                body=re.sub(r'\[[^\[\]]*\]','[]',body)
                for k in KEY.findall('{'+body):
                    if k not in cols[t]: issues[(p,line,t)].add(k)
for (p,l,t),ns in sorted(issues.items()):
    print(f"{os.path.relpath(p,app)}:{l}\t{t}\t{','.join(sorted(ns))}")
