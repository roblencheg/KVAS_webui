"""Linux integration test. Run python tests/service.py ../build/src as non-root."""
from pathlib import Path
import os, re, subprocess, time, hashlib, secrets, sys, tempfile, gzip, tarfile
assert os.getuid() != 0
src=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as td:
    d=Path(td)
    from fixtures_entware import packages
    index=packages(d,src)
    (d/'Packages.gz').write_bytes(gzip.compress(index.encode()))
    (d/'init.d').mkdir()
    (d/'kvas.conf').write_text("SETUP_FINISHED=true\n")
    hosts=d/'hosts.list'
    hosts.write_text('base.example\n')
    (d/'kvas').write_text('#!/bin/sh\necho "$1" >> '+td+'/calls\nif [ -f '+td+'/fail ]; then rm '+td+'/fail; exit 1; fi\n')
    (d/'kvas').chmod(0o700)
    for f in Path('scripts').glob('*'):
        if f.suffix not in ('.sh','.lua'): continue
        s=f.read_text().replace('/opt/etc/',td+'/').replace('/opt/bin/kvas-webui',td+'/bin-kvas-webui').replace('/opt/bin/kvas',td+'/kvas').replace('/tmp/kvas-webui-service',td+'/run')
        s=s.replace('PATH=/opt/bin:',f'PATH={d}:/opt/bin:').replace('server.username = "nobody"','')
        s=s.replace('uid=$(id -u nobody)','uid=$(id -u)').replace('[ "$(id -u)" = 0 ]','true').replace('chown "$uid"','true').replace('chown "$3"','true')
        s=s.replace('$3=="0"',f'$3=="{os.getuid()}"').replace('hash=$(openssl passwd -6)','hash=$(echo testpassword1234 | openssl passwd -6 -stdin)')
        s=s.replace('/tmp/kvas-menu',td+'/kvas-menu')
        (d/f.name).write_text(s)
    def service(action,fail=False):
        p=subprocess.run(['sh',str(d/'service.sh'),action,'127.0.0.1'],text=True,input='operator\n',env=dict(os.environ,fixtures=td),timeout=40,capture_output=True)
        print(action,p.returncode,p.stdout[-140:],flush=True)
        if bool(p.returncode)!=fail: raise RuntimeError(p.stderr)
    tls=d/'kvas-webui-tls'
    url='https://127.0.0.1:8787'
    def http(path='/',body=None,code=200,user=True,origin=url):
        args=['curl','-q','--noproxy','*','--max-time','5','--cacert',str(tls/'ca.pem'),'-sS','-w','%{http_code}']
        if user: args+=['-u','operator:testpassword1234']
        if body is not None: args+=['-H','Origin: '+origin,'-H','Content-Type: text/plain','-H','X-Kvas-Token: '+token,'--data-binary',body]
        res=subprocess.check_output(args+[url+path]).decode()
        assert res.endswith(str(code)),res[-200:]
        return res[:-3]
    def base(): return hashlib.sha256(hosts.read_bytes()).hexdigest()
    def job(action,body='',expected='saved'):
        ident=secrets.token_hex(16)
        assert http('/api',ident+' '+action+'\n'+body,202)==ident
        for n in range(100):
            reply=http('/api','status')
            if reply.startswith(ident):
                assert reply==ident+' '+expected,reply
                return
            time.sleep(.1)
        raise RuntimeError('worker timeout')
    try:
        service('install')
        service('status')
        def menu(action,expected=0):
            result=subprocess.run([str(d/'bin-kvas-webui'),'menu',action],text=True,capture_output=True)
            assert result.returncode==expected,(result.stdout,result.stderr)
            return result.stdout
        assert 'enabled=no' in menu('status')
        menu('enable',1) # unsupported address must leave WebUI running
        menu('disable')
        (d/'kvas-webui/state/menu.sha256').write_text('0'*64+'\n')
        cert=(tls/'cert.pem').read_bytes()
        http(code=401,user=False)
        assert (d/'bin-kvas-webui').is_symlink()
        http('/kvas-ca.cer',user=False,code=401)
        der=subprocess.check_output(['curl','-q','--noproxy','*','--cacert',str(tls/'ca.pem'),'-fsS','-u','operator:testpassword1234',url+'/kvas-ca.cer'])
        assert der==subprocess.check_output(['openssl','x509','-in',str(tls/'ca.pem'),'-outform','DER'])
        page=http()
        assert re.search(r'data-metrics="[1-9]\d*,[1-9]\d*,',page)
        service('certificate')
        token=re.search('data-token="([0-9a-f]+)"',page)[1]
        http('/api','status',403,origin='https://other.invalid')
        http('/api','status',401,user=False)
        http('/api','a'*32+' apply\n'+base()+'\n+bad;command',400)
        job('refresh',expected='ok')
        job('apply','0'*64+'\n+test.example','stale')
        job('apply',base()+'\n+test.example')
        assert hosts.read_text()=='base.example\ntest.example\n'
        job('restore',base())
        assert hosts.read_text()=='base.example\n'
        (d/'fail').touch()
        job('apply',base()+'\n+demo.example','reverted')
        assert hosts.read_text()=='base.example\n'
        if os.getenv('CHROME_BIN'):
            from playwright.sync_api import sync_playwright
            with sync_playwright() as pw:
                browser=pw.chromium.launch(executable_path=os.environ['CHROME_BIN'],args=['--disable-gpu'])
                tab=browser.new_page(ignore_https_errors=True,http_credentials=dict(username='operator',password='testpassword1234'))
                tab.set_default_timeout(6000)
                errors=[]
                tab.on('pageerror',lambda e:errors.append(str(e)))
                tab.goto(url)
                tab.click('#openList')
                tab.fill('#names','test.example')
                tab.click('#add')
                tab.click('#send')
                assert tab.inner_text('#review')=='+test.example'
                tab.click('#cancel')
                assert hosts.read_text()=='base.example\n'
                tab.click('#send')
                with tab.expect_navigation(): tab.click('#accept')
                assert hosts.read_text()=='base.example\ntest.example\n'
                assert tab.locator('#list b').count()==2
                tab.locator('nav button').nth(6).click()
                tab.click('#restore')
                with tab.expect_navigation(): tab.click('#accept')
                assert hosts.read_text()=='base.example\n'
                with tab.expect_navigation(): tab.click('#refresh')
                tab.set_viewport_size({'width':320,'height':720})
                assert tab.evaluate('document.documentElement.scrollWidth')<=320
                assert not errors,errors
                browser.close()
                print('Browser tests OK')
        job('apply',base()+'\n+remove.example')
        job('apply',base()+'\n-remove.example')
        assert hosts.read_text()=='base.example\n'
        service('password')
        http()
        service('restart')
        http()
        service('update')
        http()
        assert (tls/'cert.pem').read_bytes()==cert
        (d/'api.lua').write_text('bad syntax here')
        service('update',True)
        http()
        assert 'enabled=yes' in menu('status')
        service('remove')
        assert not (d/'kvas-webui/state/menu.sha256').exists()
        assert not (d/'bin-kvas-webui').is_symlink()
        assert (tls/'cert.pem').read_bytes()==cert and not list((d/'init.d').iterdir())
        print('Service tests OK')
    finally:
        if (d/'run').exists():
            for l in (d/'run/private').glob('*.log'): print(l.name,l.read_text()[-550:])
            service('stop')
