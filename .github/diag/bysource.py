import sys,collections,re
# Input: nm -ap output. Prints code bytes per object file.
cur=None;size=collections.Counter()
for l in sys.stdin:
    p=l.rstrip('\n').split(None,5)
    if len(p)<5 or p[1]!='-':continue
    t=p[4]; name=p[5] if len(p)>5 else ''
    if t=='OSO': cur=name
    elif t=='FUN' and not name and cur: size[cur]+=int(p[0],16)
def key(o):
    m=re.search(r'/([^/]+)\.build/(?:Objects-normal/)?(?:arm64|x86_64)?/?([^/]+)\.o\)?$',o)
    m2=re.search(r'([^/]+)\.build/Objects-normal/[^/]+/([^/]+)\.o',o)
    return f'{m2[1]}/{m2[2]}' if m2 else o
print('OBJTOTAL',sum(size.values()),len(size))
for o,s in size.most_common(): print('OBJ',s,key(o))
