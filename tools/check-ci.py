import importlib.machinery, importlib.util, os, sys, json, re, shutil, collections
sys.dont_write_bytecode=True
R=os.environ['REPO']
def load(name,path):
    l=importlib.machinery.SourceFileLoader(name,path); s=importlib.util.spec_from_loader(name,l); m=importlib.util.module_from_spec(s); l.exec_module(m); return m
lint=load('lint_linux',R+'/tools/lint-linux')
E=os.environ['ENGINE']
src=sys.argv[1]
cache=os.environ['CACHE']
mac,libs=lint.load_allowed(R)
g=lint.Graph(R,cache,E,mac,libs)
import platform
c=lint.Checker(g,lint.Toolchain(platform.machine().replace('arm64','aarch64')),cache)
W=[k for k in g.modules if k[1]=='WalletEngineFFI'][0]
want=[(E,'PasscodeCore'),(E,'TelegramCore'),(E,'SwiftSignalKit'),W]
c.run(want,3,True)
for k in want: print(k[1],c.results[k]['state'],c.results[k].get('errors') or c.results[k].get('by') or '')
inc=[]
for k in dict.fromkeys(want+[n for w in want for n in c.closure(w)]): inc+=c.results[k].get('flags',[])
files=[os.path.join(d,f) for d,_,fs in os.walk(src) for f in fs if f.endswith('.swift')]
import subprocess
t=c.toolchain
cmd=[t.swiftc,*t.flags,'-swift-version','5','-module-name','WalletContext','-wmo','-Onone','-parse-as-library','-suppress-warnings','-no-color-diagnostics','-DDEBUG','-DSWIFT_PACKAGE','-Xfrontend','-import-module','-Xfrontend','PortableFoundation',*inc,'-typecheck',*sorted(files)]
d=subprocess.run(cmd,capture_output=True,text=True,errors='replace')
o=d.stderr+d.stdout
es=[]
for l in o.splitlines():
    m=re.match(r'(.*?):(\d+):\d+: (?:fatal )?error: (.*)',l)
    if m: es.append(f'{os.path.basename(m[1])}:{m[2]}: {m[3]}')
    elif 'error:' in l: es.append(l)
es=list(dict.fromkeys(es))
print('exit',d.returncode,'errors',len(es)); print('\n'.join(es))
