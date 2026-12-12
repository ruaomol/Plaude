"""Pi package gallery + MCP registry, projected onto the desktop catalogue protocol."""
from __future__ import annotations
import fcntl
import hashlib
import json
import os
import re
import subprocess
import tempfile
import time
import uuid
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlencode, urlsplit, quote

GALLERY = "https://pi.dev/packages"
REGISTRY = "https://registry.modelcontextprotocol.io/v0.1/servers"
NPM = re.compile(r"(?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*")
SERVER = re.compile(r"[a-zA-Z0-9_-]{1,120}")
TTL = 1800

def read(path, default):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return default

def save(path, value):
    path.parent.mkdir(exist_ok=True, parents=True, mode=0o700)
    with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False) as f:
        json.dump(value, f, ensure_ascii=False, separators=(',', ':'))
    os.replace(f.name, path)

def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()

def fetch(url, limit=3_000_000):
    # Requests are to the fixed public directories, never a connector URL.
    if urlsplit(url).netloc not in ('pi.dev','registry.modelcontextprotocol.io','registry.npmjs.org'):
        raise ValueError("目录地址无效。")
    # A retry starts with an empty buffer. curl --retry on a pipe can
    # concatenate an interrupted response and a fresh page into one result.
    attempts = 1 if url.startswith(GALLERY) else 2
    for _ in range(attempts):
        result = subprocess.run(['/usr/bin/curl','-q','--fail','--silent','--show-error','--proto','=https',
                                 '--connect-timeout','4','--max-time','7','--max-filesize',str(limit),url],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=9)
        if not result.returncode and result.stdout and len(result.stdout)<=limit:
            return result.stdout
        if result.returncode not in (6,7,18,28,35,52,56):
            break
    raise ValueError("暂时无法连接 " + urlsplit(url).hostname + "，请稍后刷新。")

class Gallery(HTMLParser):
    """Read only the public gallery card metadata. Discard HTML and scripts."""
    def __init__(self):
        super().__init__()
        self.rows = []
        self.total = None
        self.row = None
        self.field = ''
        self.meta = False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        names = (a.get('class') or '').split()
        if 'packages-count' in names:
            self.field = 'count'
        if tag == 'article' and a.get('data-package-card'):
            name = a.get('data-package-name','')
            if NPM.fullmatch(name):
                self.row = dict(id='npm:'+name, name=name, source='pi', provider='', description='',
                                types=a.get('data-package-types','').split(), url=GALLERY+'/'+name)
        if self.row is None:
            return
        if 'packages-desc' in names:
            self.field = 'description'
        if 'packages-meta' in names:
            self.meta = True
        if self.meta and tag == 'span' and not self.row['provider']:
            self.field = 'provider'
        if tag == 'a':
            repo = re.fullmatch(r'https://github.com/([\w.-]+/[\w.-]+)/?',a.get('href',''))
            if repo:
                self.row['repo'] = repo[1].removesuffix('.git')

    def handle_data(self, text):
        if self.field == 'count':
            n = re.search(r'/\s*([0-9,]+)', text)
            if n:
                self.total = int(n[1].replace(',',''))
        elif self.field and self.row is not None:
            self.row[self.field] = (self.row[self.field]+text)[:620]

    def handle_endtag(self, tag):
        if tag in ('p','span'):
            self.field = ''
        if tag == 'div':
            self.meta = False
        if tag == 'article' and self.row:
            self.row['provider'] = self.row['provider'] or "Pi · npm"
            self.rows.append(self.row)
            self.row = None

def gallery_page(data):
    parser = Gallery()
    parser.feed(data.decode())
    if parser.total is None or (parser.total and not parser.rows):
        if b'No packages' in data:
            return dict(items=[],total=0,pages=1)
        raise ValueError("Pi 目录格式已变化，暂时无法刷新。")
    if len(parser.rows)>50 or len({row['id'] for row in parser.rows})!=len(parser.rows):
        raise ValueError("Pi 目录页数据不完整。")
    return dict(items=parser.rows,total=parser.total,pages=max(1,(parser.total+49)//50))

def npm_page(kind, query, page, sort):
    """Public fallback for unavailable gallery pages. Only show Pi-tagged packages."""
    filters = "keywords:pi-package " + (query or ("skills" if kind=="skill" else "extension"))
    fields = {"text":filters, "size":100, "from":(page-1)*100}
    data = json.loads(fetch("https://registry.npmjs.org/-/v1/search?" + urlencode(fields)))
    entries = {}
    for hit in data["objects"]:
        pkg = hit["package"]
        name = pkg["name"]
        tags = set(pkg.get("keywords") or [])
        if not NPM.fullmatch(name) or "pi-package" not in tags:
            continue
        description = str(pkg.get("description") or "")[:620]
        words = (" ".join(tags)+" "+description+" "+name).lower()
        if query and not all(word in words for word in query.lower().split()):
            continue
        if kind=="skill" and not re.search(r"\bskills?\b",words):
            continue
        if kind=="plugin" and not re.search(r"\b(extensions?|plugins?)\b",words):
            continue
        publisher = pkg.get("publisher",{}).get("username") or "npm"
        entries[name] = dict(id="npm:"+name,name=name,description=description,
                             provider=publisher,source="pi",url="https://www.npmjs.com/package/"+name)
    items = list(entries.values())
    if sort=="name":
        items.sort(key=lambda x:x["name"].casefold())
    # npm totals include unrelated hits. Never present them as Pi package counts.
    more = bool(items) and len(data["objects"])==100 and data["total"]>page*100
    return dict(items=items, total=len(items), pages=page+int(more), partial=True,
                notice="Pi 目录暂时不可用，当前显示 npm 上的 Pi 包。")

def web_url(value):
    try:
        u = urlsplit(value)
        return u.scheme == 'https' and u.hostname and not u.username and not u.password and not u.fragment and not re.search(r'[\s{}$]',value)
    except ValueError:
        return False

def connector(row):
    if row.get('_meta',{}).get('io.modelcontextprotocol.registry/official',{}).get('status','active')!='active':
        return None
    s = row['server']
    for remote in s.get('remotes',[]):
        url = remote.get('url','')
        if remote.get('type') != 'streamable-http' or not web_url(url) or urlsplit(url).query:
            continue
        name = s['name']
        icon = next((i['src'] for i in s.get('icons',[]) if i.get('src','').startswith('https://raw.githubusercontent.com/')),None)
        result = dict(id='registry:'+name, registry=name, name=(s.get('title') or name.split('/')[-1])[:100],
                      url=url, transport='http', provider=urlsplit(url).hostname, source="MCP Registry",
                      description=s.get('description','')[:450],version=s.get('version',''))
        if icon:
            result['iconURL'] = icon
        return result
    return None

def registry_page(data):
    parsed=json.loads(data)
    rows={}
    for entry in parsed['servers']:
        c = connector(entry)
        if c: rows[c['id']]=c
    return dict(items=list(rows.values()), cursor=parsed.get('metadata',{}).get('nextCursor',''))

def skill_card(row):
    return dict(row,identifier=row['id'],extra={'provider':row['provider']})

def discovery(kind, items):
    if not items: return {}
    if kind == 'connector':
        banners = [dict(id='cloud',title='连接常用服务',label='MCP Registry',
                        description='在对话里查阅文档、处理任务和使用工作区资料。',entryIDs=[r['id'] for r in items[:6]]),
                   dict(id='tools',title='探索更多工具',label='MCP Registry',description='通过 Pi 连接远程 MCP 服务。',
                        entryIDs=[r['id'] for r in items[6:12]])]
        title,source = 'MCP 连接器','MCP Registry'
    else:
        first=items[0]
        banners=[dict(id='popular',title=first['name'],label=first['provider'],
                      description=first['description'][:150],entryIDs=[first['id']])]
        title,source='Pi 扩展','Pi · npm'
    return dict(banners=banners,groups=[dict(id=kind,title=title,entryIDs=[r['id'] for r in items])],
                sources=[dict(id=kind,label=source)])

class Catalog:
    def __init__(self, state, request):
        self.request=request
        self.agent=Path(os.environ.get("PI_CODING_AGENT_DIR", str(Path.home()/'.pi/agent')))
        self.pi=os.environ.get('PLAUDE_PI_EXECUTABLE','pi')
        self.cache=state/'catalog'
        self.cache.mkdir(exist_ok=True,mode=0o700)
        self.seed=read(Path(__file__).with_name('pi-discovery.json'),{})
        self.settings=self.agent/'settings.json'
        self.mcp=self.agent/'mcp.json'
        self.owner=request.get('profile','default')

    def run_pi(self,*args,agent=None,timeout=145):
        # Never import packages or start servers during discovery.
        env=dict(os.environ, PI_TELEMETRY="0", PI_CODING_AGENT_DIR=str(agent or self.agent))
        base=self.cache/'work'
        base.mkdir(exist_ok=True)
        result=subprocess.run([self.pi,*args],cwd=base,env=env,stdin=subprocess.DEVNULL,
                              capture_output=True,timeout=timeout)
        if result.returncode: raise ValueError("Pi 未完成操作，请检查网络、依赖和配置后重试。")
        return result.stdout

    def browse(self, kind):
        r=self.request
        page=max(1,min(10000, int(r.get('page',1))))
        query=r.get('query','').strip()[:300]
        sort='name' if r.get('sort')=='name' else 'downloads'
        home=not query and page==1 and sort=='downloads'
        page_key=lambda number:self.cache/('page-'+digest([kind,query,sort,number])+'.json')
        path=page_key(page)
        result=read(path,None)
        fallback=self.seed.get(kind,{})
        old = not result or time.time()-result.get('fetched',0)>TTL
        if not r.get('cachedOnly'):
            try:
                if kind=='connector':
                    fields=dict(version='latest',limit=50)
                    if query: fields['search']=query
                    if page>1:
                        fields['cursor']=read(page_key(page-1),{}).get('cursor') or ''
                        if not fields['cursor']: raise ValueError("请刷新上一页后重试。")
                    result=registry_page(fetch(REGISTRY+'?'+urlencode(fields)))
                    if not query and page==1:
                        top=self.seed.get('recommended',[])
                        ids={x['id'] for x in top}
                        result['items']=top+[x for x in result['items'] if x['id'] not in ids]
                    if sort=='name': result['items'].sort(key=lambda x:x['name'].casefold())
                    result.update(total=len(result['items']),pages=page+int(bool(result['cursor'])))
                else:
                    fields=dict(type='skill' if kind=='skill' else 'extension')
                    if query: fields['name']=query
                    if sort=='name': fields['sort']=sort
                    if page>1: fields['page']=page
                    try:
                        result=gallery_page(fetch(GALLERY+'?'+urlencode(fields)))
                    except (ValueError, OSError, subprocess.TimeoutExpired):
                        # Keep a known-good gallery page when temporarily offline.
                        if result and result.get('items') and not result.get('partial'):
                            raise
                        result=npm_page(kind, query, page, sort)
                        if not result['items'] and home:
                            raise ValueError('未读取到 Pi 目录。')
                result.update(fetched=time.time())
                save(path,result)
                old=False
                for entry in result['items']:
                    save(self.cache/('entry-'+digest(entry['id'])),entry)
                pages=sorted(self.cache.glob('page-*.json'),key=lambda path:path.stat().st_mtime)
                for entry in pages[:-96]: entry.unlink(missing_ok=True)
            except (ValueError,OSError,subprocess.TimeoutExpired) as exc:
                raise ValueError('目录刷新失败，请检查网络后重试。') from exc
        if not result:
            if page==1 and fallback:
                result=dict(fallback)
                if query:
                    matches=[x for x in result['items'] if query.casefold() in ' '.join([x['name'],x['provider'],x['description']]).casefold()]
                    result.update(items=matches,total=len(matches),pages=1)
                if sort=='name':
                    result['items']=sorted(result['items'],key=lambda x:x['name'].casefold())
            else: result=dict(items=[],pages=page,total=0)
        return dict(result,page=page,refreshNeeded=old, cursorBased=kind=='connector')

    def lookup(self, identifier, kind):
        row=read(self.cache/('entry-'+digest(identifier)),None)
        if not row:
            row=next((x for x in self.seed.get(kind,{}).get('items',[]) if x['id']==identifier),None)
        if row and ((kind=='connector') != identifier.startswith('registry:')): raise ValueError('目录类型不匹配。')
        if not row and kind in ('plugin','skill') and NPM.fullmatch(identifier.removeprefix('npm:')):
            name=identifier.removeprefix('npm:')
            row=dict(id='npm:'+name,name=name,source='pi',provider='npm',description='')
        if not row: raise ValueError("此项目已不可用，请刷新目录。")
        return row

    def list(self,kind):
        installed=self.connectors() if kind=='connector' else self.plugins()
        if self.request.get('discover'):
            page=self.browse(kind)
            entries=[]
            endpoints = self.servers() if kind=='connector' else {}
            for row in page['items']:
                entry=installed.get(row['id'])
                if kind=='connector' and not entry:
                    entry=next((i for i in installed.values() if endpoints[i['name']].get('url')==row['url']),None)
                entries.append(dict(row, **(entry or dict(installed=False,canInstall=True,status='available'))))
            page.update(items=entries,discovery=dict(discovery(kind,entries),cursorBased=kind=='connector' or page.get('partial',False)))
            return page
        query=self.request.get('query','').casefold()
        rows=[i for i in installed.values() if query in (i['name']+' '+i['description']).casefold()]
        return dict(items=rows,total=len(rows),pages=1,page=1)

    def servers(self):
        return read(self.mcp,{}).get('mcpServers',{})

    def connectors(self):
        output={}
        for name,cfg in self.servers().items():
            if not SERVER.fullmatch(name) or not isinstance(cfg,dict): continue
            enabled=cfg.get("enabled",True)
            url=cfg.get('url','')
            # Configured endpoints can include tokens. Only the origin is public.
            host=urlsplit(url).hostname if web_url(url) else ''
            item=dict(id='mcp:'+name,name=name,description=cfg.get('description') or host or name,
                      provider=host or 'Pi',transport='http' if url else 'stdio',installed=True,
                      status='configured' if enabled else 'disabled',enabled=enabled,
                      canToggle=True,canRemove=True,canConfigure=True,authType='oauth' if url and not cfg.get('headers') else '')
            output[item['id']]=item
        return output

    def packages(self):
        return read(self.settings,{}).get("packages",[])

    def package_paths(self):
        for declaration in self.packages():
            item=declaration if isinstance(declaration,dict) else {'source':declaration}
            source=item.get('source','')
            if source.startswith('npm:'):
                name=source[4:].split('@',2 if source.startswith('npm:@') else 1)
                name='@'+name[1] if name[0]=='' else name[0]
                if not NPM.fullmatch(name): continue
                folder=self.agent/'npm/node_modules'/name
                identifier='npm:'+name
            else:
                name=source.rstrip('/').split('/')[-1]
                identifier='local:'+digest(source)[:24]
                folder=Path(source).expanduser()
                if not folder.is_absolute(): folder=self.agent/folder
            yield identifier,name,item,folder

    def plugins(self):
        output={}
        for identifier,name,item,folder in self.package_paths():
            manifest=read(folder/'package.json',{})
            enabled=item.get('extensions')!=[]
            output[identifier]=dict(id=identifier,name=manifest.get('name') or name,provider='Pi · npm' if identifier.startswith('npm:') else 'Pi',
                description=manifest.get('description') or name,version=manifest.get('version',''),installed=True,enabled=enabled,
                status='enabled' if enabled else 'disabled',canToggle=identifier.startswith('npm:'),canConfigure=False,
                canRemove=identifier.startswith('npm:'))
        return output

    def skill_sources(self):
        sources=[]
        for _,name,settings,folder in self.package_paths():
            if settings.get('skills')==[]: continue
            root=folder.resolve()
            manifest=read(root/'package.json',{}).get('pi',{})
            for pattern in manifest.get('skills',['skills']):
                if not isinstance(pattern,str) or pattern.startswith(('!','/')) or '..' in pattern.split('/'): continue
                for path in root.glob(pattern):
                    if path.name=='SKILL.md': path=path.parent
                    if path.is_dir() and path.resolve().is_relative_to(root):
                        sources.append(dict(name=name,path=str(path.resolve())))
        return dict(sources=sources)

    def details(self,kind,identifier):
        custom=identifier=='__custom__'
        connector=kind=='connector'
        if kind not in ('plugin','connector'): raise ValueError('目录类型无效。')
        installed=self.connectors() if connector else self.plugins()
        row=installed.get(identifier)
        if custom:
            row=dict(id=identifier,name='添加连接器' if connector else '添加 Pi 扩展',provider='Pi',installed=False)
        elif not row:
            row=dict(self.lookup(identifier,kind),installed=False)
        fields=[]
        if custom:
            fields=[dict(name='name',label='名称' if connector else 'npm 包名',required=True)]
            if connector: fields.append(dict(name='url',label="HTTPS",required=True))
        if connector:
            current=self.servers().get(identifier.removeprefix('mcp:'),{})
            fields.append(dict(name='exposure',label='工具调用方式',type='select',
                    value=current.get('exposure','codemode'),options=['codemode','direct','deferred','hidden']))
        revision=digest([self.owner,kind,row,read(self.mcp if connector else self.settings,{})])
        form=dict(id=digest([revision,fields]),revision=revision,fields=fields,title=row['name'])
        settings=[dict(name=k,value=row[k]) for k in ('version','url','registry') if row.get(k)]
        return dict(entry=row,revision=revision,form=form,settings=settings)

    def prepare(self):
        r=self.request
        kind,ident,intent=r['kind'],r['name'],r['intent']
        detail=self.details(kind,ident)
        entry=detail['entry']
        if r.get('revision',detail['revision'])!=detail['revision'] or r.get('formID',detail['form']['id'])!=detail['form']['id']:
            raise ValueError('配置已变化，请重新打开。')
        data=r.get('values',{})
        if not data.keys() <= {i['name'] for i in detail['form']['fields']}:
            raise ValueError("配置项不受支持。")
        titles={'install':'添加','remove':'移除','configure':'配置','login':'登录','toggle':'启用' if r.get('enabled') else '停用'}
        if intent not in titles or (intent=='install')==entry['installed']:
            raise ValueError('当前状态不允许此操作。')
        if intent=='toggle' and (not entry.get('canToggle') or type(r.get('enabled'))!=bool):
            raise ValueError("无法切换此项目。")
        if intent=='login' and entry.get('authType')!='oauth': raise ValueError("此连接器不支持登录。")
        custom=ident=='__custom__'
        target=data.get('name','').strip() if custom else entry['name']
        url=''
        if kind=='connector':
            if intent=='install':
                url=(data.get('url','') if custom else entry.get('url','')).strip()
                if not web_url(url) or urlsplit(url).query or len(url)>1024:
                    raise ValueError("请输入不含凭据和查询参数的 HTTPS 服务地址。")
                if not custom: target=re.sub(r'[^a-zA-Z0-9_-]+','-',target).strip('-')[:60] or 'mcp-'+digest(ident)[:8]
                if not SERVER.fullmatch(target) or target.startswith('-') or any(k.replace('-','_')==target.replace('-','_') for k in self.servers()):
                    raise ValueError('名称已存在或格式不正确。')
            if data.get('exposure','codemode') not in ['codemode','direct','deferred','hidden']:
                raise ValueError("无法识别工具调用方式。")
            note=url or entry.get('provider','')
            if data.get('exposure'): note+='\n'+data['exposure']
        else:
            if not custom and not ident.startswith("npm:"): raise ValueError("本地扩展由原安装来源管理。")
            target=target.removeprefix('npm:') if custom else ident.removeprefix('npm:')
            if not NPM.fullmatch(target) or len(target)>214: raise ValueError("请输入有效的 Pi npm 包名。")
            if custom and ('npm:'+target) in self.plugins(): raise ValueError("该扩展已安装。")
            if intent=='configure': raise ValueError('该插件没有可编辑的配置。')
            note='npm:'+target
            if intent=='install':
                meta=json.loads(fetch('https://registry.npmjs.org/'+quote(target,safe='@')+'/latest'))
                if meta.get('name')!=target or 'pi-package' not in meta.get('keywords',[]): raise ValueError('不是 Pi 市场包。')
                version=meta['version']
                if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+(?:[-+][\w.+-]+)?',version):raise ValueError("扩展版本无效。")
                data=dict(version=version)
                note+='@'+version+'\n此扩展可在本机运行代码并访问工作区，请确认信任发布者。'
        token=dict(id=uuid.uuid4().hex,revision=detail['revision'],title=titles[intent]+' '+target,detail=note)
        save(self.cache/token['id'],dict(token,profile=self.owner,kind=kind,name=ident,target=target,url=url,
                                          intent=intent,values=data,enabled=r.get('enabled'),expires=time.time()+600))
        return dict(requiresConsent=True,transaction=token)

    def commit(self):
        r=self.request
        token=r.get('transactionID','')
        if not re.fullmatch('[0-9a-f]{32}',token): raise ValueError('请求无效。')
        path=self.cache/token
        txn=read(path,{})
        if not txn or txn['profile']!=self.owner or r.get('revision')!=txn['revision']:
            raise ValueError('操作已失效，请重新打开。')
        path.unlink()
        if r['action']=='discard': return {'ok':True}
        kind,ident,intent=txn['kind'],txn['name'],txn['intent']
        if r.get('approved') is not True or txn['expires']<time.time() or self.details(kind,ident)['revision']!=txn['revision']:
            raise ValueError('操作已失效，请重新打开。')
        name=txn['target']
        if kind=='connector':
            key='mcp:'+name
            if intent=='install':
                self.run_pi('mcp','add',name,'--url',txn['url'],'--exposure',txn['values'].get('exposure','codemode'))
            elif intent=='remove': self.run_pi('mcp','remove',name)
            elif intent=='login': self.run_pi('mcp','login',name,'--timeout','120')
            else:
                cfg=read(self.mcp,{})
                server=cfg["mcpServers"][name]
                if intent=='toggle': server['enabled']=txn['enabled']
                else: server['exposure']=txn['values']['exposure']
                save(self.mcp,cfg)
            installed=self.connectors()
        else:
            key='npm:'+name
            if intent=='install':
                self.run_pi('install',key+'@'+txn['values']['version'],'--no-approve')
            else:
                declaration=next(i for k,_,i,_ in self.package_paths() if k==key)
                if intent=='remove':
                    self.run_pi('remove',declaration['source'])
                else:
                    cfg=read(self.settings,{})
                    packages=cfg['packages']
                    index=next(i for i,p in enumerate(packages) if p==declaration or p==declaration['source'])
                    original=self.cache/('filters-'+digest(declaration['source']))
                    if txn['enabled']:
                        packages[index]=read(original,declaration['source'])
                        original.unlink(missing_ok=True)
                    else:
                        if declaration.get('extensions')!=[]: save(original,packages[index])
                        packages[index]=dict(declaration,extensions=[])
                    save(self.settings,cfg)
            installed=self.plugins()
        if (key in installed)!=(intent!='remove') or (intent=='toggle' and installed[key]['enabled']!=txn['enabled']):
            raise ValueError("Pi 尚未确认变更，请刷新后重试。")
        entry=installed.get(key,dict(id=ident,installed=False))
        return dict(ok=True,entry=entry,runtime=dict(status='restart',message='已保存。重启 Plaude 后，Pi 会载入新配置。'))

    def test_connector(self):
        key=self.request['name']
        details=self.details('connector',key)
        name=key.removeprefix('mcp:')
        if not key.startswith('mcp:') or not details['entry'].get('enabled'): raise ValueError("请先启用连接器。")
        # Pi's list probes every configured server. Copy only the selected
        # record into a private disposable agent directory, never the whole list.
        with tempfile.TemporaryDirectory(dir=self.cache) as temp:
            save(Path(temp)/'mcp.json',dict(mcpServers={name:self.servers()[name]}))
            info=json.loads(self.run_pi('mcp','list','--json',agent=temp,timeout=65))
        item=next((s for s in info['servers'] if s['name']==name),{})
        if item.get('state')!='connected': raise ValueError('连接测试未通过，请检查登录状态与服务地址。')
        tools=[dict(name=t,description='') if isinstance(t,str) else dict(name=t['name'],description=t.get('description','')[:350]) for t in item.get('tools',[])]
        return dict(ok=True,tools=tools,status='connected',revision=details['revision'])

    def dispatch(self):
        r=self.request
        action=r.get('action','catalog')
        if r.get('operation')=='skills_market':
            from pi_skills import SkillShelf
            return SkillShelf(self).dispatch(action)
        if action in ('plugins','connectors'): return self.list(action[:-1])
        if action=='skill_sources': return self.skill_sources()
        if action=='details': return self.details(r['kind'],r['name'])
        if action=='connector_test': return self.test_connector()
        if action=='prepare' and r.get('kind') in ('plugin','connector'): return self.prepare()
        if action in ('apply','discard'):
            with (self.cache/'write.lock').open("a") as lock:
                fcntl.flock(lock,fcntl.LOCK_EX)
                return self.commit()
        raise ValueError('没有可执行的 Pi 目录操作。')
