import zipfile, re, sys, xml.etree.ElementTree as ET
NS={'m':'http://schemas.openxmlformats.org/spreadsheetml/2006/main','r':'http://schemas.openxmlformats.org/officeDocument/2006/relationships'}
def col(ref):
    n=0
    for ch in re.match(r'[A-Z]+',ref).group():
        n=n*26+ord(ch)-64
    return n-1
def sheets(path):
    z=zipfile.ZipFile(path)
    wb=ET.fromstring(z.read('xl/workbook.xml'))
    rels=ET.fromstring(z.read('xl/_rels/workbook.xml.rels'))
    rmap={r.get('Id'):r.get('Target') for r in rels}
    out=[]
    for s in wb.find('m:sheets',NS):
        out.append((s.get('name'),'xl/'+rmap[s.get('{%s}id'%NS['r'])].lstrip('/').replace('xl/','')))
    return z,out
def shared(z):
    try: root=ET.fromstring(z.read('xl/sharedStrings.xml'))
    except KeyError: return []
    return [''.join(t.text or '' for t in si.iter('{%s}t'%NS['m'])) for si in root.findall('m:si',NS)]
def rows(z,target,ss):
    root=ET.fromstring(z.read(target))
    for r in root.iter('{%s}row'%NS['m']):
        row={}
        for c in r.findall('m:c',NS):
            v=c.find('m:v',NS); t=c.get('t')
            if t=='inlineStr':
                val=''.join(x.text or '' for x in c.iter('{%s}t'%NS['m']))
            elif v is None: continue
            elif t=='s': val=ss[int(v.text)]
            else: val=v.text
            row[col(c.get('r'))]=val
        if row:
            m=max(row); yield [row.get(i) for i in range(m+1)]
if __name__=='__main__':
    z,sh=sheets(sys.argv[1]); ss=shared(z)
    for name,t in sh:
        print('==',name,t)
        for i,r in enumerate(rows(z,t,ss)):
            if i>=4: break
            print([x for x in r[:20]])
