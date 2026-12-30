from pathlib import Path
import json,re,subprocess,collections
from urllib.parse import quote
rows=[]
dirs=collections.Counter()
roles=dict(zip('analytics api_docs confirmation corporate docs locale patches pgroonga puppet scripts starlight_help static templates tools web zerver zilencer zproject android ios assets lib integration_test test packages patrol_test pigeon linux windows macos'.split(),'Usage statistics|API documentation|Verification links|Hosted service and billing|Documentation|Translations|Dependency fixes|Search extension|Service configuration|Deployment and maintenance|Help site|Static assets|Server HTML|Developer utilities|Browser application|Django backend|Hosted services and push relay|Django settings and routes|Android platform|Apple platform|App resources|Flutter application|Integration tests|Unit and widget tests|Local plugins|Device tests|Native interface definitions|Linux runner|Windows runner|macOS runner'.split('|')))
roles.update({'web/src':'Web client logic','web/styles':'Web appearance','web/templates':'Handlebars UI','zerver/actions':'Business logic','zerver/views':'Request handlers','zerver/models':'Database models','zerver/tornado':'Live event delivery','zerver/worker':'Background jobs','zerver/webhooks':'Integrations','zerver/migrations':'Schema and data migrations','zerver/tests':'Backend tests','zerver/lib':'Shared server logic','lib/model':'Mobile state and persistence','lib/api':'API and event client','lib/widgets':'Mobile UI','lib/notifications':'Mobile alerts'})
for repo in ['web-server','mobile']:
 root=Path(repo).resolve()
 files=subprocess.check_output(['git','-c','safe.directory='+root.as_posix(),'-C',repo,'ls-files','-z']).decode().split('\0')[:-1]
 print(repo,len(files))
 reader=subprocess.Popen(['git','-c','safe.directory='+root.as_posix(),'-C',repo,'cat-file','--batch'],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
 for name in files:
  p=root/name
  reader.stdin.write(('HEAD:'+name+'\n').encode())
  reader.stdin.flush()
  header=reader.stdout.readline().split()
  assert header[1]==b'blob',header
  b=reader.stdout.read(int(header[-1]))
  assert reader.stdout.read(1)==b'\n'
  path=repo+'/'+name
  for parent in Path(path).parents:
   if parent!=Path('.'): dirs[parent.as_posix()]+=1
  role=next((roles[x.as_posix()] for x in Path(name).parents if x.as_posix() in roles),'Repository setup')
  try:
   if b'\0' in b: raise UnicodeError
   s=b.decode()
   lines=s.count('\n')+int(bool(s) and not s.endswith('\n'))
   sym=re.findall(r'(?m)^(?:export |abstract |final |async |public |default |sealed |base )*(?:(?:class|def|function|enum|interface|mixin|type|struct|fun) +(?:async +)?([\w$]+)|(?:Future(?:<.*?>)?|void|String|bool|int|Widget) +(\w+)\()',s)
   desc=', '.join(dict.fromkeys(a or c for a,c in sym))
   if not desc:
    match=re.search(r'(?m)^(?:#+ |// |/\* |<!-- |"""|title: )(.{4,150})$',s[:4000])
    desc=match[1] if match else p.suffix.lstrip('.') or 'Text'
   detail=desc[:480]
  except UnicodeError: lines='–';detail='Binary '+p.suffix
  rows.append([path,role,lines,len(b),detail,quote(path)])
print(len(dirs),len(rows),sum(x[2] for x in rows if isinstance(x[2],int)))
print(collections.Counter('/'.join(x[0].split('/')[:2]) for x in rows).most_common(25))
html="""<!doctype html><meta charset=utf-8><title>NIVASKY · Zulip source map</title>
<style>body{font:15px system-ui;margin:3%;color:#183047}h1{letter-spacing:-1px}a{color:#006767}input,select,button{padding:9px;font:inherit}input{width:40%}table{width:100%;border-collapse:collapse;font-size:13px}td,th{text-align:left;vertical-align:top;padding:8px;border-bottom:1px solid #ddd;overflow-wrap:anywhere;max-width:34vw}th{background:#edf5f5}p{line-height:1.6}</style>
<h1>NIVASKY / Zulip source map</h1>
<p>Server 4682dd9 · Mobile e822dcf · Tracked files only. Search paths, areas and extracted symbols or headings. Folder counts include descendants. Select a path to open the local file. Labels are inferred from the directory and excerpts are abbreviated.</p>
<input id=q placeholder="Try message_send, lib/widgets or notifications"> <select id=mode><option>Files</option><option>Folders</option></select> <button id=prev>Previous</button> <button id=next>Next</button> <span id=count></span><table id=t></table>
<script>const files=DATA,folders=DIRS;let page=0;
function render(){let f=mode.selectedIndex,rows=(f?folders:files).filter(x=>x.slice(0,5).join(' ').toLowerCase().includes(q.value.toLowerCase())),start=page*100;
prev.disabled=!page;next.disabled=start+100>=rows.length;count.textContent=(rows.length?start+1:0)+'–'+Math.min(start+100,rows.length)+' of '+rows.length;t.replaceChildren();
let h=t.insertRow();for(let label of f?['Path','Files']:['Path','Area','Lines','Bytes','Symbols or excerpt'])h.appendChild(document.createElement('th')).textContent=label;
for(let x of rows.slice(start,start+100)){let r=t.insertRow(),a=r.insertCell().appendChild(document.createElement('a'));a.textContent=x[0];a.href=x.at(-1);a.target='_blank';for(let v of x.slice(1,-1))r.insertCell().textContent=v}}
q.oninput=mode.onchange=()=>{page=0;render()};prev.onclick=()=>{page--;render()};next.onclick=()=>{page++;render()};render()</script>"""
Path('Source-map.html').write_text(html.replace('DIRS',json.dumps([[k,v,quote(k)+'/'] for k,v in sorted(dirs.items())])).replace('DATA',json.dumps(rows).replace('<',r'\u003c')),encoding='utf8')
