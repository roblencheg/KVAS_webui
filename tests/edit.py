"""Test exact changes, stale data, malformed requests and recovery without KVAS."""
import hashlib
import subprocess
import tempfile
from pathlib import Path

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    script = Path('scripts/edit.sh').read_text().replace('/opt/etc/',td+'/').replace('/opt/bin/kvas',td+'/kvas')
    (root/'kvas.conf').write_text('SETUP_FINISHED=true\n')
    (root/'edit.sh').write_text(script)
    cli=root/'kvas'
    cli.write_text('#!/bin/sh\necho "$1" >> calls\nif [ -f fail ]; then rm fail;exit 1;fi\n')
    cli.chmod(0o700)
    hosts=root/'hosts.list'
    old='example.org\n*.example.org\nsub.example.org\n192.0.2.0/24\n'
    hosts.write_text(old)
    digest=hashlib.sha256(old.encode()).hexdigest()
    def review(ops,confirm='APPLY',base=digest):
        (root/'pending').write_text(base+'\n'+ops+'\n')
        return subprocess.run(['sh','edit.sh','review'],cwd=root,input=confirm+'\n',text=True,capture_output=True)
    for ops in ['+bad;echo bad','-example.org\n-example.org','-other.org','+EXAMPLE.ORG','+a..org','+192.0.2.5','+abc.org\n+bad.','+abc.org\x00','+*.a.*.org']:
        assert review(ops).returncode!=0,ops
    assert review('+abc.org',base='a'*64).returncode!=0
    assert review('+abc.org',confirm='cancel').returncode!=0
    assert not (root/'calls').exists()
    assert hosts.read_text()==old
    (root/'fail').touch()
    failed=review('-example.org')
    assert failed.returncode!=0 and 'restored' in failed.stderr,failed
    assert hosts.read_text()==old
    result=review('-example.org\n+*.new.example')
    assert result.returncode==0,result
    assert set(hosts.read_text().splitlines())=={'*.example.org','sub.example.org','192.0.2.0/24','*.new.example'}
    assert review('+stale.org').returncode!=0
    assert (root/'calls').read_text()=='update\n'*3
    print('Edit checks OK')
