"""Integration test for a local unprivileged Linux build of lighttpd 1.4.85.
Usage: python tests/trial.py /path/to/meson/build/src
"""
import sys, tempfile, subprocess, os, tarfile
from pathlib import Path

assert os.getuid() != 0, 'Run tests without root privileges'
src=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as td:
    d=Path(td)
    t=Path('scripts/trial.sh').read_text()
    # Only the privilege transition and the package source are simulated.
    t=t.replace('[ "$(id -u)" = 0 ]','true').replace('uid=$(id -u nobody)','uid=$(id -u)')
    t=t.replace('server.username = "nobody"','').replace('chown "$uid"','true')
    t=t.replace('PATH=/opt/bin:',f'PATH={d}:/opt/bin:').replace('bin=/opt/sbin/lighttpd','bin=/not-installed')
    t=t.replace('sleep 10','sleep 1')
    (d/'trial.sh').write_text(t)
    (d/'snapshot.sh').write_text('echo "<html>read-only</html>"')
    (d/'opkg').write_text('''#!/bin/sh
case "$1" in
info) echo "SHA256sum: $(sha256sum "$fixtures/$2.ipk" | cut -d" " -f1)" ;;
download) cp "$fixtures/$2.ipk" . ;;
esac
''')
    (d/'opkg').chmod(0o700)
    for m in ['lighttpd','auth','authn_file','openssl']:
        base=m=='lighttpd'
        f='lighttpd' if base else f'mod_{m}.so'
        pkg='lighttpd' if base else f'lighttpd-mod-{m}'
        with tarfile.open(d/'data.tar.gz','w:gz') as data:
            data.add(src/f,arcname='./opt/'+('sbin/' if base else 'lib/lighttpd/')+f)
        with tarfile.open(d/(pkg+'.ipk'),'w:gz') as archive:
            archive.add(d/'data.tar.gz',arcname='./data.tar.gz')
    p=subprocess.Popen(['sh',str(d/'trial.sh')],env=dict(os.environ,fixtures=td),stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
    try:
        for line in p.stdout:
            if line.startswith('Password: '): pw=line.split()[1]
            if line.startswith('Open the URL'): break
        else: raise RuntimeError('trial did not start')
        def check(code,*args):
            result=subprocess.check_output(['curl','--noproxy','*','--max-time','4','-ksS','-w','%{http_code}',*args,'https://127.0.0.1:8787/']).decode()
            assert result.endswith(str(code)),result
            assert ('read-only' in result)==(code==200)
        check(401)
        check(401,'-u','kvas:incorrect')
        check(200,'-u','kvas:'+pw)
        check(403,'--interface','127.0.1.1','-u','kvas:'+pw)
        p.communicate('\n',timeout=5)
        assert p.returncode==0
        print('HTTPS, auth, subnet and stop checks passed')
    finally:
        if p.poll() is None:
            p.terminate()
            p.wait(timeout=5)
