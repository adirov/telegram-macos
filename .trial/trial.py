import re,sys,pathlib,json,subprocess
B=pathlib.Path(__file__).parent; import os
SRC=pathlib.Path(os.environ.get('SRC','/Users/emil/Desktop/tg/pr-text-bubble/packages/LoomTelegram/Tests/LoomTelegramUITests'))
OUT=B/'trial/Tests/TrialTests'; OUT.mkdir(parents=True,exist_ok=True)
def mask(s):
    o=list(s);i=0;n=len(s)
    while i<n:
        if s.startswith('"""',i):
            j=s.find('"""',i+3); 
            while s[j-1]=='\\': j=s.find('"""',j+3)
            for k in range(i,j+3):
                if o[k]!='\n': o[k]=' '
            i=j+3
        elif s[i]=='"':
            j=i+1
            while s[j]!='"':
                if s[j]=='\\' and s[j+1]=='(':
                    d=1;j+=2
                    while d: 
                        d+= (s[j]=='(')-(s[j]==')'); j+=1
                    continue
                j+=2 if s[j]=='\\' else 1
            for k in range(i,j+1): o[k]=' '
            i=j+1
        else: i+=1
    return ''.join(o)
def members(s):
    """top-level decls -> (start,end,header); inside classes: members at depth1. returns list of (line0,line1,name,kind,owner)"""
    ins=[];q=False
    for l in s.split('\n'):
        if l.count('"""')%2: q=not q
        ins.append(q)
    m=mask(s).split('\n'); res=[];depth=0;start=None;owner=None;par=0
    for i,l in enumerate(m):
        if start is None and l.strip() and depth==(1 if owner else 0):
            if owner is None and re.match(r'(@\w+(\([^)]*\))? )?((private|final|fileprivate|public) )*(class|extension|struct|enum|protocol)\b',l) and l.rstrip().endswith('{') and re.search(r'(class|extension)\s+\w+',l) and re.search(r'TestCase|^extension \w+Tests',l):
                owner=re.search(r'(?:class|extension)\s+(\w+)',l).group(1); depth+=l.count('{')-l.count('}'); res.append((i,i,owner,'open',None)); continue
            if owner and l.startswith('}'):
                res.append((i,i,owner,'close',None)); owner=None; depth=0; continue
            start=i
        depth+=l.count('{')-l.count('}'); par+=l.count('(')+l.count('[')-l.count(')')-l.count(']')
        base=1 if owner else 0
        if start is not None and depth==base and par==0 and not ins[i]:
            nxt=m[i+1].strip() if i+1<len(m) else ''
            if nxt.startswith('.') or m[i].rstrip().endswith(('=','->',',')) or re.match(r'\s*@(MainActor|discardableResult|available\S*( .*)?)\s*$',m[i]) : continue
            h='\n'.join(m[start:i+1]); k=re.search(r'\b(func|var|let|class|struct|enum|import|typealias|protocol|extension|init|deinit)\s+(\w+)',h)
            res.append((start,i,k.group(2) if k else m[start].strip()[:30],k.group(1) if k else '?',owner)); start=None
    return res
PATCH_OLD={'ButtonContentStateTests.swift':[('        theme.images = { ButtonContentStateTests.images[$0] }\n','')],'ModalChromeTests.swift':[('guard let (e, _) = view.hit(view.runtime.root, p, view.isInteractive) else { return nil }\n        view.activate(e)','guard view.interactiveElement(at: p) != nil else { return nil }\n        sendClick(view, p)')],
'MenuPresenterTests.swift':[('.changed','.ended'),('func click(_ window: NSWindow','func click(_ window: TestWindow'),('func key(_ code: UInt16, _ chars: String = "", flags: NSEvent.ModifierFlags = [], window: NSWindow','func key(_ code: UInt16, _ chars: String = "", flags: NSEvent.ModifierFlags = [], window: TestWindow'),('        NSEvent.mouseEvent(with: type','        NSWindow.current = window; return NSEvent.mouseEvent(with: type'),('        NSEvent.keyEvent(','        NSWindow.current = window; return NSEvent.keyEvent('),('weak var weakWindow: NSWindow?','weak var weakWindow: AnyObject?'),('.appKitView','.hostView'),('CGColor(gray: 1, alpha: 1)','LoomColor(red: 1, green: 1, blue: 1, alpha: 1)'),
('let point = content.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)\n        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {\n            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: level.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!\n            if type == .leftMouseDown { content.mouseDown(with: event) } else { content.mouseUp(with: event) }\n        }','sendClick(content, CGPoint(x: rect.midX, y: rect.midY))')],
'SelectorRowTests.swift':[('XCTAssertNotNil(view.hit(view.runtime.root, CGPoint(x: r.midX, y: r.midY), { $0 === row }))','XCTAssertTrue(view.deepestElement(at: CGPoint(x: r.midX, y: r.midY)) { $0 === row } === row)')]}
PATCH={}
ONLY=os.environ.get('CLASSES','').split()
def scope(): return [SRC/(n+'Tests.swift') for n in sorted(ONLY)]
def scope_old():
    shared={p.name.split('+')[0]+'.swift' for p in (SRC/'Portable').glob('*+Shared.swift')}
    return [p for p in sorted(SRC.glob('*.swift')) if p.name not in shared or p.name in('SelectorRowTests.swift','OverlayTests.swift','SettingsScreenTests.swift')]
def load(f):
    s=f.read_text().replace(': LoomNativeControl {',': TestControl {')
    for a,b in PATCH.get(f.name,[]):
        assert a in s,(f.name,a); s=s.replace(a,b)
    return s
if __name__=='__main__':
    drop=json.loads((B/'drop.json').read_text()) if (B/'drop.json').exists() else {}
    total=0
    for f in OUT.glob('*.swift'): f.unlink()
    (OUT/'Host.swift').write_text((B/'host.swift').read_text())
    for f in scope():
        if f.name in('AudioPluginTests.swift','WindowTestCase.swift','ButtonTestSupport.swift','PortableTestHost.swift'): continue
        s=load(f); L=s.split('\n'); d=set(map(tuple,drop.get(f.name,[]))); left=0
        for a,b,name,kind,owner in members(s):
            if (name,owner or '') in d:
                for i in range(a,b+1): L[i]=''
            elif kind=='func' and name.startswith('test') and owner: left+=1
        total+=left
        if not left: 
            if f.name not in ('x',): 
                if not drop.get(f.name): pass
                else: continue
        t='\n'.join(L)
        t=re.sub(r'^import (AppKit|AVFoundation|QuartzCore|Loom2D|LoomGalleryDemos|Darwin|Combine|Metal|SwiftUI)$','import Foundation',t,flags=re.M)
        t=re.sub(r'^(@testable )?import Loom3D$','',t,flags=re.M)
        t=re.sub(r'^((@testable |@_spi\(\w+\) )*)import (?!XCTest|Foundation|Loom(Core|Compiler|UI|Tools|Telegram|Navigation)\b).*$','import Foundation',t,flags=re.M)
        t=re.sub(r'\bNS(Rect|Point|Size)\b',r'CG\1',t); t=re.sub(r'\.contentView = (\w+)',r'.mount(\1)',t)
        t=t.replace(': XCTestCase {',': WindowTestCase {').replace('import XCTest\n','import XCTest; @testable import LoomDesktop\n',1)
        if f.name=='LoadMoreTests.swift': t=t.replace('view.updateNow()','view.updateNow(); drawTestFrame()')
        (OUT/f.name).write_text(t)
    for n in ONLY:
        p=SRC/'Portable'/(n+'Tests+Shared.swift')
        if p.exists(): (OUT/p.name).write_text(p.read_text())
    for p in (B/'own').glob('*.swift'): (OUT/p.name).write_text(p.read_text())
    print('tests in trial',total)
