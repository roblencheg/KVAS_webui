"""Integration test for a local unprivileged Linux build of lighttpd 1.4.85.
Usage: python tests/trial.py /path/to/meson/build/src
"""
import gzip, hashlib, sys, tempfile, subprocess, os, tarfile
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
    t=t.replace('sleep 30','sleep 1').replace('sleep 5','sleep 0').replace('sleep 2','sleep 0')
    t=t.replace('/opt/etc/kvas-webui-tls',str(d/'tls')).replace('$3=="0"',f'$3=="{os.getuid()}"')
    # Simulate other-user directory permissions in an unprivileged test.
    t=t.replace('    cd /\n    rm -rf', '    chmod 700 "$tmp/www" 2>/dev/null || :\n    cd /\n    rm -rf')
    t=t.replace('pid=$!', 'pid=$!\nif [ -n "$extra" ]; then rights=$(/usr/bin/stat -c %a www); other=${rights#??}; chmod "$other$other$other" www; fi')
    (d/'stat').write_text("#!/bin/sh\necho 'stat: unsupported option' >&2\nexit 1\n")
    (d/'stat').chmod(0o700)
    (d/'trial.sh').write_text(t)
    (d/'edit.sh').write_text(Path('scripts/edit.sh').read_text().replace('chown "$3"', 'true'))
    (d/'snapshot.sh').write_text('echo "<html>read-only</html>"')
    (d/'opkg').write_text('''#!/bin/sh
case "$1" in
print-architecture) echo "arch mipsel-3.4 150" ;;
info) echo "SHA256sum: $(sha256sum "$fixtures/$2.ipk" | cut -d" " -f1)" ;;
download) cp "$fixtures/$2.ipk" . ;;
esac
''')
    (d/'opkg').chmod(0o700)
    for m in ['lighttpd','auth','authn_file','openssl','magnet']:
        base=m=='lighttpd'
        f='lighttpd' if base else f'mod_{m}.so'
        pkg='lighttpd' if base else f'lighttpd-mod-{m}'
        with tarfile.open(d/'data.tar.gz','w:gz') as data:
            data.add(src/f,arcname='./opt/'+('sbin/' if base else 'lib/lighttpd/')+f)
        with tarfile.open(d/(pkg+'.ipk'),'w:gz') as archive:
            archive.add(d/'data.tar.gz',arcname='./data.tar.gz')
    # Local module links against system Lua. Simulate the extra Entware package.
    with tarfile.open(d/'data.tar.gz','w:gz') as data:
        pass
    with tarfile.open(d/'liblua.ipk','w:gz') as archive:
        archive.add(d/'data.tar.gz',arcname='./data.tar.gz')
    index = ''
    for archive in d.glob('*.ipk'):
        filename = archive.stem + '_1.4.85-1_mipsel-3.4.ipk'
        (d/filename).write_bytes(archive.read_bytes())
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        index += f'Package: {archive.stem}\nFilename: {filename}\nSHA256sum: {digest}\n\n'
    (d/'curl').write_text("""#!/bin/sh
if [ "$1" = -q ]; then exec /usr/bin/curl "$@"; fi
while [ "$#" -gt 3 ]; do shift; done
[ "$1" = "https://bin.entware.net/mipselsf-k3.4/${1##*/}" ] || exit 1
cp "$fixtures/${1##*/}" "$3"
""")
    (d/'curl').chmod(0o700)
    cmd=['sh',str(d/'trial.sh'),'127.0.0.1','mipselsf-k3.4']
    for bad, expected in [(index.replace('SHA256sum:', 'Missing:'), 'No SHA256 record'),
                          (index.replace('SHA256sum: ', 'SHA256sum: ' + '0'*64 + ' '), 'SHA256 mismatch')]:
        (d/'Packages.gz').write_bytes(gzip.compress(bad.encode()))
        result=subprocess.run(cmd, env=dict(os.environ,fixtures=td),capture_output=True,text=True)
        assert result.returncode and expected in result.stderr, result.stderr
    (d/'Packages.gz').write_bytes(gzip.compress(index.encode()))
    # If credentials are rejected, fail before any POST, without printing the password.
    (d/'reject.sh').write_text(t.replace(' | openssl base64 -A)', ' | sed s/kvas:/kvas:X/ | openssl base64 -A)'))
    rejected=subprocess.run(['sh',str(d/'reject.sh'),*cmd[2:],'edit'],env=dict(os.environ,fixtures=td),
                            capture_output=True,text=True,timeout=10)
    assert rejected.returncode and 'AUTH login: HTTP 401' in rejected.stdout, rejected.stderr
    assert 'Password:' not in rejected.stdout and 'PLAN POST:' not in rejected.stdout
    previous=None
    for args in [cmd[:2],cmd,cmd+['edit'],cmd+['edit','local-tls'],cmd+['edit','local-tls']]:
        if 'edit' in args:
            (d/'snapshot.sh').write_text('echo "read-only $KVAS_EDIT_TOKEN"')
        p=subprocess.Popen(args,env=dict(os.environ,fixtures=td),stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
        try:
            lines=[]
            for line in p.stdout:
                lines.append(line)
                if line.startswith('Password: '): pw=line.split()[1]
                if line.startswith('Open the URL'): break
            else: raise RuntimeError('trial did not start')
            def check(code,*args):
                result=subprocess.check_output(['curl','--noproxy','*','--max-time','4','-ksS','-w','%{http_code}',*args,'https://127.0.0.1:8787/']).decode()
                assert result.endswith(str(code)),result
                assert ('read-only' in result)==(code==200)
            if args[-1]=='local-tls':
                tls=d/'tls'
                assert {f.name for f in tls.iterdir()}=={'key.pem','ca.pem','cert.pem'}
                assert not Path(f'/proc/{p.pid}/cwd/issuer').exists()
                assert (tls/'key.pem').stat().st_mode & 0o077 == 0
                cert=(tls/'cert.pem').read_bytes()
                if previous: assert cert==previous
                previous=cert
                assert subprocess.call(['openssl','verify','-CAfile',str(tls/'ca.pem'),'-verify_ip','127.0.0.2',str(tls/'cert.pem')],stderr=subprocess.DEVNULL)!=0
                assert subprocess.check_output(['curl','--noproxy','*','--cacert',str(tls/'ca.pem'),'-sS','-w','%{http_code}','-o','/dev/null','https://127.0.0.1:8787/'])==b'401'
            check(401)
            check(401,'-u','kvas:incorrect')
            check(200,'-u','kvas:'+pw)
            check(403,'--interface','127.0.1.1','-u','kvas:'+pw)
            if 'edit' in args:
                assert any('AUTH anonymous: HTTP 401' in l for l in lines)
                assert any('AUTH login: HTTP 200' in l for l in lines)
                assert any('PLAN POST: HTTP 200' in l for l in lines)
                assert not Path(f'/proc/{p.pid}/cwd/probe.headers').exists()
                assert any('PLAN OK' in l for l in lines)
                assert not Path(f'/proc/{p.pid}/cwd/pending').read_bytes()
                url='https://127.0.0.1:8787'
                client=['curl','--noproxy','*','-ksS','-u','kvas:'+pw]
                token=subprocess.check_output(client+[url+'/']).decode().split()[-1]
                assert len(token)==48
                pending=Path(f'/proc/{p.pid}/cwd/pending')
                headers=['-H','Content-Type: text/plain','-H','Origin: '+url,'-H','X-Kvas-Token: '+token]
                for credentials,body,status in [(client[:4],'a'*80,401),(client,'a'*64,403),(client,'a'*16385,403)]:
                    code=subprocess.check_output(credentials+headers+['-o','/dev/null','-w','%{http_code}','--data-binary',body,url+'/plan'])
                    assert code.decode()==str(status) and not pending.read_bytes(),code
                for source,key,code in [('https://example.org',token,403),(url,'no',403),(url,token,200)]:
                    response=subprocess.check_output(client+['-w','%{http_code}','-H','Content-Type: text/plain','-H','Origin: '+source,'-H','X-Kvas-Token: '+key,'--data-binary','a'*64+'\n+example.org',url+'/plan']).decode()
                    assert response.endswith(str(code)),response
                    if code==403: assert not pending.read_bytes()
                    assert ('QUEUED' in response)==(code==200)
                plan=Path(f'/proc/{p.pid}/cwd/pending').read_text()
                assert plan=='a'*64+'\n+example.org\n'
                # Restore the test owner rights before simulating root refresh.
                Path(f"/proc/{p.pid}/cwd/www").chmod(0o700)
            (d/'snapshot.sh').write_text('echo "<html>read-only fresh</html>"')
            p.stdin.write('r\n')
            p.stdin.flush()
            assert any('Snapshot updated.' in line for line in p.stdout)
            assert b'fresh' in subprocess.check_output(['curl','--noproxy','*','-ksS','-u','kvas:'+pw,'https://127.0.0.1:8787/'])
            (d/'snapshot.sh').write_text('echo "<html>read-only</html>"')
            report,_=p.communicate('\n',timeout=5)
            assert 'CPU_ticks_delta:' in report and 'PSS_KiB:' in report and '=== END REPORT ===' in report
            assert pw not in report
            assert p.returncode==0
            print('HTTPS, auth, subnet and stop checks passed')
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=5)

    # Reuse must fail closed for shared directories, other owners and symlinks.
    def reject_store():
        result=subprocess.run(cmd+['edit','local-tls'],env=dict(os.environ,fixtures=td),
                              input='',capture_output=True,text=True,timeout=10)
        assert result.returncode and 'Expected a root-only TLS directory' in result.stderr, result.stderr
    tls.chmod(0o750)
    reject_store()
    tls.chmod(0o700)
    (d/'trial.sh').write_text(t.replace(f'$3=="{os.getuid()}"', '$3=="0"'))
    reject_store()
    (d/'trial.sh').write_text(t)
    tls.rename(d/'real')
    tls.symlink_to(d/'real')
    reject_store()
    print('TLS store permission checks passed')
