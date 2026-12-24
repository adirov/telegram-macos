import sys,os
sys.path.insert(0,'tools/engine'); sys.dont_write_bytecode=True
import stage
from pathlib import Path
import shutil
shutil.copytree(stage.SUB/'WalletContext/Sources',sys.argv[1])
for p in Path(sys.argv[1]).rglob('*.swift'):
    t=p.read_text(encoding='utf-8')
    if len(sys.argv)>2:
        for a,b in stage.COMMON_RENAMES: t=a.sub(b,t)
    p.write_text(t.replace('import WalletBackupCrypto\n','\n'),encoding='utf-8')
