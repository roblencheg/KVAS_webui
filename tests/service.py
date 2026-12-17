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
    (d/'kvas.control').write_text('Version: 1.1.8-release_2\n')
    (d/'kvas.conf').write_text('SETUP_FINISHED=true\nINFACE_ENT=nwg2\nINFACE_CLI=Wireguard2\nDNS_CRYPT_PORT=9153\nDNS_STATIC_1=1.1.1.1\n')
    (d/'inface_equals').write_text('Wireguard2|nwg2|AWG1\nWireguard1|nwg1|AWG0\n')
    (d/'curl').write_text((d/'curl').read_text().replace('if [ "$1" = -q ]',"""case "$*" in *79/rci/show/interface*) echo '[{"id":"Wireguard1","type":"Wireguard","state":"up","connected":"yes","description":"AWG0"},{"id":"Wireguard2","type":"Wireguard","state":"up","connected":"yes","description":"AWG1"}]';exit;;esac
if [ "$1" = -q ]"""))
    for name in ['adblock/ads.hosts.list','ndm/fs.d/100-vpn','cron.5mins/check_vpn','libs/check','libs/update','libs/hosts','main/setup']:
        item=d/name
        item.parent.mkdir(exist_ok=True,parents=True)
        item.write_text('# fixture\n')
    (d/'adblock/ads.hosts.list').write_text('# comment\n0.0.0.0 ads.example\n\n  # ignored\n127.0.0.1 second.example\n')
    (d/'dnsmasq.conf').write_text('server=1.1.1.1\n')
    for name,body in [('pidof','case "$1" in dnsmasq) exit 0;; dnscrypt-proxy) grep -q 9153 '+td+'/dnsmasq.conf;; *) exit 1;; esac'),
                      ('init.d/S56dnsmasq','[ ! -f '+td+'/restartfail ] || { rm '+td+'/restartfail; exit 1; }'),
                      ('init.d/S09dnscrypt-proxy2','exit 0')]:
        (d/name).write_text('#!/bin/sh\n'+body+'\n')
        (d/name).chmod(0o700)
    (d/'adblock/sources.list').write_text('https://raw.githubusercontent.com/test/base/main/hosts\n')
    (d/'main/adblock').write_text('# fixture\n')
    for name,body in [('kdig','echo 192.0.2.10'),('ipset','exit 0'),('ip',"""case "$*" in
 *'rule show') [ -e "$fixtures/paused" ] || echo '1778: from all fwmark 0xd1000/0xd1000 lookup 1001';;
 *'rule del'*) touch "$fixtures/paused";;
 *'rule add'*) rm "$fixtures/paused";;
 *'table main') echo 'default dev eth0';;
 *) echo 'default dev nwg2';;esac""")]:
        (d/name).write_text('#!/bin/sh\n'+body+'\n')
        (d/name).chmod(0o700)
    (d/'curl').write_text((d/'curl').read_text().replace('case "$*" in *79',"""case "$*" in
    *ipwho.is*) echo '{"success":true,"country":"Demo","ip":"192.0.2.1","connection":{"isp":"Operator"}}';exit;;
    *api.ipify.org*) printf '192.0.2.1\\n0.123';exit;;
    *'-I '*raw.githubusercontent.com*) echo 200; exit;;
    *generate_204*) echo 204;exit;;
    *raw.githubusercontent.com*) for dest do :;done
    case "$*" in
    *install.sh*) printf '#!/bin/sh\\n# KVAS WebUI 1.0.1 test\\nexit 1\\n' > "$dest";;
    *broken*) exit 22;;
    *) printf '0.0.0.0 ads.example\\n127.0.0.1 second.example\\n0.0.0.0 sub.ads.example\\n' > "$dest";;esac;exit;;
    *79"""))
    lib=d/'libs/vpn'
    lib.write_text("""cmd_dns_crypt_on(){ sed -i 's/1.1.1.1/127.0.0.1#9153/' "$dns"; }
cmd_dns_crypt_off(){ sed -i 's/127.0.0.1#9153/1.1.1.1/' "$dns"; }
switch_vpn_on(){ sed -i "s/^INFACE_ENT=.*/INFACE_ENT=$1/;s/^INFACE_CLI=.*/INFACE_CLI=$2/" "$cfg"; }
cmd_kvas_init(){ :; }
cmd_vpn_iptable_reset(){ :; }
""")
    hosts=d/'hosts.list'
    hosts.write_text('base.example\n')
    (d/'kvas').write_text('#!/bin/sh\necho "$1" >> '+td+'/calls\nif [ -f '+td+'/fail ]; then rm '+td+'/fail; exit 1; fi\n')
    (d/'kvas').chmod(0o700)
    def stage(folder):
        for f in Path(folder).glob('*'):
            if f.suffix not in ('.sh','.lua','.html'): continue
            s=f.read_text().replace('/opt/etc/',td+'/').replace('/opt/bin/kvas-webui',td+'/bin-kvas-webui').replace('/opt/bin/kvas',td+'/kvas').replace('/tmp/kvas-webui-service',td+'/run')
            s=s.replace('PATH=/opt/bin:',f'PATH={d}:/opt/bin:').replace('server.username = "nobody"','')
            s=s.replace('uid=$(id -u nobody)','uid=$(id -u)').replace('[ "$(id -u)" = 0 ]','true').replace('chown "$uid"','true').replace('chown "$3"','true')
            s=s.replace('$3=="0"',f'$3=="{os.getuid()}"').replace('hash=$(openssl passwd -6)','hash=$(echo testpassword1234 | openssl passwd -6 -stdin)')
            s=s.replace('/tmp/kvas-menu',td+'/kvas-menu')
            s=s.replace('/opt/lib/opkg/info/kvas.control',td+'/kvas.control').replace('/opt/apps/kvas/bin/',td+'/')
            s=s.replace('2303f66a3373bcba84dd153356dcb9aace1184be85ba41199cd10aaeeff1f445',hashlib.sha256(lib.read_bytes()).hexdigest())
            s=s.replace('4d70adc6c1bf4cabb2a84103cc8da105a3fd027c7398d065312076f1448f76e6',hashlib.sha256((d/'main/adblock').read_bytes()).hexdigest())
            # Simulate Entware lighttpd running without writable upload storage.
            if f.name=='service.sh':
                s=s.replace('server.port = 8787','server.port = 8787\nserver.upload-dirs = ("/proc")')
            (d/f.name).write_text(s)
    old=os.getenv("KVAS_UPGRADE_FROM")
    old_only=os.getenv('KVAS_ONLY_FROM')
    if old_only: assert os.getenv('KVAS_PROXY_TEST') and not old
    stage(old_only or old or 'scripts')
    def service(action,fail=False):
        p=subprocess.run(['sh',str(d/'service.sh'),action,'127.0.0.1'],text=True,input='operator\n',env=dict(os.environ,fixtures=td),timeout=40,capture_output=True)
        print(action,p.returncode,p.stdout[-140:],flush=True)
        if bool(p.returncode)!=fail: raise RuntimeError(p.stderr)
    tls=d/'kvas-webui-tls'
    url='https://127.0.0.1:8787'
    curl=['curl','-q','--noproxy','*','--max-time','5','--cacert',str(tls/'ca.pem'),'-sS']
    jar=str(d/'cookies')
    def login(keep='yes',dest=jar,origin=url,expected=200,password='testpassword1234'):
        res=subprocess.check_output(curl+['-D','-','-w','%{http_code}','-u','operator:'+password,'-H','Origin: '+origin,'-H','X-Kvas-Remember: '+keep,'-c',dest,'--data','',url+'/kvas/login'])
        assert res.endswith(str(expected).encode()),res[-150:]
        if expected==403:
            assert b'www-authenticate:' not in res.lower() and b'set-cookie:' not in res.lower()
            assert (b'x-kvas-login: denied' in res.lower())==(password=='wrong')
    def http(path='/',body=None,code=200,user=True,origin=url):
        args=['curl','-q','--noproxy','*','--max-time','5','--cacert',str(tls/'ca.pem'),'-sS','-w','%{http_code}']
        if user: args+=['-b',jar if user is True else user]
        if body is not None: args+=['-H','Origin: '+origin,'-H','Content-Type: text/plain','-H','X-Kvas-Token: '+token,'--data-binary',body]
        res=subprocess.check_output(args+[url+'/kvas'+path]).decode()
        assert res.endswith(str(code)),res[-200:]
        return res[:-3]
    def base(): return hashlib.sha256(hosts.read_bytes()).hexdigest()
    def job(action,body='',expected='saved'):
        ident=secrets.token_hex(16)
        assert http('/api',ident+' '+action+'\n'+body,202)==ident
        for n in range(100):
            reply=http('/api','status')
            if reply.startswith(ident):
                if expected=='data':
                    import json,base64
                    assert ' data-' in reply,(reply,(d/'run/private/task.log').read_text()[-500:])
                    return json.loads(base64.b64decode(reply.split(' data-')[1]))
                if reply!=ident+" "+expected: print((d/"run/private/log").read_text()[-1200:])
                assert reply==ident+' '+expected,reply
                return
            time.sleep(.1)
        raise RuntimeError('worker timeout')
    try:
        if old:
            hosts.write_text(''.join('*.example%d.test\n'%i for i in range(119)))
        service('install')
        if old:
            login()
            assert any(v in http() for v in ('WebUI 0.9.0','WebUI 1.0.0-rc2','WebUI 1.0.0-rc3','WebUI 1.0.0-rc4'))
            print('Before upgrade',len(http().encode()),flush=True)
            stage('scripts')
            service('update')
            response=http().encode()
            print('After upgrade',len(response),flush=True)
            assert len(response)>65536 and response==(d/'run/panel.html').read_bytes()
            assert b'WebUI 1.0.0 ' in response
            assert (d/'run/token').read_bytes().strip() in response
            print('Upgrade and large response OK')
            sys.exit(0)

        if os.getenv('KVAS_PROXY_TEST'):
            import http.client as client, http.server as web, threading, ssl, socket
            name='kvas.test.keenetic.pro'
            (d/'nslookup').write_text('#!/bin/sh\necho "Name: $1"\necho "Address 1: 127.0.0.1"\n')
            (d/'nslookup').chmod(0o700)
            (d/'hosts').write_text('127.0.0.1 '+name+'\n')
            subprocess.run(['openssl','req','-new','-x509','-newkey','rsa:2048','-nodes','-keyout',str(d/'test.key'),'-out',str(d/'test.pem'),'-subj','/CN='+name,'-addext','subjectAltName=DNS:'+name],check=True,stderr=subprocess.DEVNULL)
            class Proxy(web.BaseHTTPRequestHandler):
                proto='https'
                rewrite=False
                unavailable=False
                def log_message(self,*args): pass
                def do_GET(self):
                    if self.unavailable:
                        self.send_error(503)
                        return
                    body=self.rfile.read(int(self.headers.get('Content-Length','0')))
                    headers=dict(self.headers)
                    if self.rewrite: headers['Origin']='http://127.0.0.1'
                    headers['X-Forwarded-Proto']=self.proto
                    try:
                        conn=client.HTTPConnection('127.0.0.1',8788,timeout=4)
                        conn.request(self.command,self.path,body,headers)
                        res=conn.getresponse()
                        data=res.read()
                    except OSError:
                        self.send_error(502)
                        return
                    self.send_response(res.status)
                    for key,value in res.getheaders():
                        if key.lower() not in ('connection','transfer-encoding','content-length'):
                            self.send_header(key,value)
                    self.send_header('Content-Length',str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                    conn.close()
                do_POST=do_GET
            server=web.ThreadingHTTPServer(('127.0.0.1',0),Proxy)
            ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.load_cert_chain(d/'test.pem',d/'test.key')
            server.socket=ctx.wrap_socket(server.socket,server_side=True)
            threading.Thread(target=server.serve_forever,daemon=True).start()
            class Plain(Proxy):
                proto='http'
                trust=False
                def do_GET(self):
                    self.proto=self.headers.get('X-Forwarded-Proto','http') if self.trust else 'http'
                    super().do_GET()
            plain=web.ThreadingHTTPServer(('127.0.0.1',0),Plain)
            threading.Thread(target=plain.serve_forever,daemon=True).start()
            port=str(server.server_port)
            (d/'curl').write_text((d/'curl').read_text().replace('exec /usr/bin/curl',f'exec /usr/bin/curl --connect-to {name}:80:127.0.0.1:{plain.server_port} --connect-to {name}:443:127.0.0.1:{port} --cacert {d}/test.pem'))
            def kd(*args,fail=False):
                r=subprocess.run([str(d/'bin-kvas-webui'),'keendns',*args],capture_output=True,text=True,env=dict(os.environ,fixtures=td),timeout=65)
                print(args,r.stdout,r.stderr,flush=True)
                assert bool(r.returncode)==fail
            kd('enable','kvas.bad.keenetic.pro/evil',fail=True)
            (d/'dnsmasq.d').mkdir()
            (d/'dnsmasq.conf').write_text('conf-dir='+td+'/dnsmasq.d/,*.dnsmasq\n')
            (d/'dnsmasq').write_text('#!/bin/sh\nexit 0\n')
            (d/'dnsmasq').chmod(0o700)
            dnsfile=d/'dnsmasq.d/kvas-webui.dnsmasq'
            (d/'nslookup').write_text('#!/bin/sh\necho "Name: $1"\necho "Address 1: 127.0.0.1"\nif [ ! -f '+str(dnsfile)+' ]; then echo "Address 2: 2001:db8::1"; fi\n')
            if os.getenv('KVAS_SETUP_TEST'):
                from wizard import run_wizard
                service('remove')
                run_wizard(d, name, service, kd, Plain)
                server.shutdown()
                plain.shutdown()
                sys.exit(0)
            (d/'restartfail').touch()
            kd('setup',name,fail=True)
            assert not dnsfile.exists()
            kd('setup',name)
            assert 'local=/'+name+'/' in dnsfile.read_text()
            kd('setup',name)
            rule=d/'rule'
            conf='ip http proxy kvas\n    domain ndns\n    upstream http 127.0.0.1 8788\n    ssl redirect\n    security-level private\n'
            (d/'ndmc').write_text('''#!/bin/sh
rule="$fixtures/rule"
case "$2" in
    'show running-config') cat "$rule";;
    'ip http proxy kvas no '*) sed -i "/^    ${2##* }$/d" "$rule";;
    'ip http proxy kvas '*) echo "    ${2##* }" >> "$rule";;
    *) exit 1;;
esac
''')
            (d/'ndmc').chmod(0o700)
            rule.write_text(conf.replace('private','public'))
            kd('auto',name,fail=True)
            assert rule.read_text()==conf.replace('private','public')
            rule.write_text(conf+'    x-real-ip\n')
            dnsfile.unlink()
            (d/'kvas-webui/state/dns.sha256').unlink()
            Plain.trust=True
            kd('auto',name,fail=True)
            assert rule.read_text()==conf+'    x-real-ip\n'
            assert not (d/'kvas-webui/state/keendns').exists()
            assert not dnsfile.exists()
            Plain.trust=False
            # Empty header set, no DNS drop-in, no enabled WebUI endpoint.
            rule.write_text(conf)
            kd('auto',name)
            assert rule.read_text()==conf+'    x-real-ip\n    preserve-host\n    preserve-origin\n'
            assert dnsfile.exists()
            Proxy.rewrite=True
            kd('diagnose',fail=True)
            Proxy.rewrite=False
            kd('diagnose')
            service('update')
            kd('diagnose')
            login()
            assert 'data-token=' in http()
            front=['curl','-q','-sS','--noproxy','*','--connect-to',name+':443:127.0.0.1:'+port,'--cacert',str(d/'test.pem'),'-w','%{http_code}']
            def request(*args):
                return subprocess.check_output(front+list(args)).decode()
            baseurl='https://'+name+'/kvas/'
            assert 'id="trust"' in request(baseurl)
            assert request(baseurl+'api').endswith('401')
            assert request('-H','Host: other.test',baseurl).endswith('403')
            def signin(origin):
                return request('-u','operator:testpassword1234','-H','Origin: '+origin,'-H','X-Kvas-Remember: yes','-c',str(d/'new.jar'),'--data','',baseurl+'login')
            assert signin(url).endswith('403')
            assert signin('https://'+name).endswith('200')
            assert 'data-token=' in request('-b',str(d/'new.jar'),baseurl)
            token=re.search('data-token="([0-9a-f]+)"',http())[1]
            def api(body,origin='https://'+name):
                return request('-b',str(d/'new.jar'),'-H','Content-Type: text/plain','-H','Origin: '+origin,'-H','X-Kvas-Token: '+token,'--data-binary',body,baseurl+'api')
            assert api('status',url).endswith('403')
            assert api('status').endswith('200')
            for sign in ['+','-']:
                ident=secrets.token_hex(16)
                assert api(ident+' apply\n'+base()+'\n'+sign+'probe.example')==ident+'202'
                for _ in range(100):
                    if api('status')==ident+' saved200': break
                    time.sleep(.1)
                else: raise RuntimeError('proxy apply timeout')
                assert ('probe.example' in hosts.read_text())==(sign=='+')
            Proxy.proto='http'
            assert request(baseurl).endswith('403')
            Proxy.proto='https'
            kd('only')
            assert 'data-token=' in request('-b',str(d/'new.jar'),baseurl)
            with socket.socket() as sock: assert sock.connect_ex(('127.0.0.1',8787))!=0
            if old_only:
                stage('scripts')
                service('update')
                kd('diagnose')
                assert b'WebUI 1.0.0 ' in (d/'run/panel.html').read_bytes()
                assert 'data-token=' in request('-b',str(d/'new.jar'),baseurl)
                with socket.socket() as sock: assert sock.connect_ex(('127.0.0.1',8787))!=0
                print('Only-mode upgrade OK',flush=True)
            # A rejection by an unsafe proxy is final, even at boot.
            init=d/'init.d/S99kvaswebui'
            def boot(fail=False):
                r=subprocess.run([str(init),'start'],capture_output=True,text=True,
                    env=dict(os.environ,fixtures=td),timeout=35)
                print('boot',r.returncode,r.stdout,r.stderr,flush=True)
                assert bool(r.returncode)==fail
            def pending(): return list(d.glob('run.retry.*'))
            service('stop')
            Proxy.rewrite=True
            boot(fail=True)
            assert not pending() and not (d/'run').exists()
            Proxy.rewrite=False
            Proxy.unavailable=True
            boot()
            assert pending()
            service('stop')
            assert not pending()
            time.sleep(6)
            assert not (d/'run').exists()
            boot()
            assert pending()
            Proxy.unavailable=False
            for _ in range(150):
                if not pending(): break
                time.sleep(.2)
            assert not pending()
            kd('diagnose')
            assert 'data-token=' in request('-b',str(d/'new.jar'),baseurl)
            with socket.socket() as sock: assert sock.connect_ex(('127.0.0.1',8787))!=0
            print('Boot retry, cancellation and fail-closed checks OK',flush=True)
            kd('disable')
            assert 'data-token=' in http()
            Proxy.proto='http'
            kd('enable',fail=True)
            assert 'data-token=' in http()
            assert not (d/'kvas-webui/state/keendns').exists()
            service('remove')
            assert not dnsfile.exists()
            server.shutdown()
            print('KeenDNS tests OK')
            sys.exit(0)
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
        assert 'id="trust"' in http(user=False)
        login(origin='https://example.org',expected=403)
        login(password='wrong',expected=403)
        login()
        # Large authenticated snapshot and status responses must not need a temp file.
        page=d/'run/panel.html'
        original=page.read_bytes()
        page.chmod(0o600)
        page.write_bytes(original+b' '*70000)
        assert http().encode()==page.read_bytes()
        assert 'data-token=' not in http(user=False)
        page.write_bytes(original)
        page.chmod(0o400)
        result=d/'run/result'
        saved=result.read_bytes()
        result.chmod(0o600)
        result.write_bytes(b'0 data-'+b'a'*70000+b'\\n')
        token=(d/'run/token').read_text().strip()
        assert http('/api','status').encode()==result.read_bytes().strip()
        result.write_bytes(saved)
        result.chmod(0o444)
        raw=(d/'cookies').read_text()
        assert '#HttpOnly_' in raw and '__Secure-Kvas06' in raw
        assert raw.strip().split()[-1].split('.')[-1] not in (d/'kvas-webui-devices/1').read_text()
        record=d/'kvas-webui-devices/1'
        fields=record.read_text().split()
        assert int(fields[3])-int(fields[2])==90*86400
        fields[3]='1'
        record.write_text(' '.join(fields)+'\n')
        assert 'id="trust"' in http()
        login()
        assert 'id="trust"' in http(user=False)
        for path in ('/index.html','/panel.html','/../panel.html','/api','/../private/headers'):
            assert b'data-token=' not in subprocess.check_output(curl+[url+path])
        assert (d/'bin-kvas-webui').is_symlink()
        http('/kvas-ca.cer',user=False,code=401)
        der=subprocess.check_output(['curl','-q','--noproxy','*','--cacert',str(tls/'ca.pem'),'-fsS','-b',jar,url+'/kvas/kvas-ca.cer'])
        assert der==subprocess.check_output(['openssl','x509','-in',str(tls/'ca.pem'),'-outform','DER'])
        page=http()
        assert re.search(r'data-metrics="[1-9]\d*,[1-9]\d*,',page)
        service('certificate')
        token=re.search('data-token="([0-9a-f]+)"',page)[1]
        http('/api','status',403,origin='https://other.invalid')
        http('/api','status',401,user=False)
        http('/api','a'*32+' apply\n'+base()+'\n+bad;command',400)
        another=str(d/'another')
        login('no',another)
        rows=http('/api','devices').splitlines()
        assert len(rows)==2 and 'trusted here' in rows[0] and 'session other' in rows[1]
        http('/api','revoke '+rows[1].split()[0])
        http('/api','devices',401,user=another)
        login('no',another)
        def cli(*args):
            return subprocess.check_output([str(d/'bin-kvas-webui'),'devices',*args],text=True)
        assert 'trusted ' in cli('list')
        cli('revoke',http('/api','devices').splitlines()[1].split()[0])
        http('/api','status',401,user=another)
        job('refresh',expected='ok')
        def revision():
            data=re.search('id="control" data-labels="[^"]*">([0-9a-f]+)<',http())[1]
            return bytes.fromhex(data).decode().split()[0]
        def task(a,b=''): return job(a,b,'data')
        def rev(): return task('info')['rev']
        assert task('info')['route']=='active'
        task('pause',rev())
        assert task('info')['route']=='paused'
        task('resume',rev())
        task('routes',rev())
        assert task('internet')['direct']=='192.0.2.1 · TCP 123 мс'
        assert 'Operator' in task('geo')['direct']
        assert task('probe')[0]['code']=='200'
        assert task('lookup','ads.example')['ads']=='yes'
        assert task('lookup','base.example')['addresses'][0]['iface']=='nwg2'
        assert task('checkui')['version']=='1.0.1'
        job('upgrade','0'*64,'failed')
        job('upgrade',task('checkui')['digest'],'restarting')
        time.sleep(4)
        assert http('/api','status').endswith(' taskfailed')
        task('backup',rev())
        def points(): return task('info')['points']
        def select(i=0): return rev()+'\n'+points()[i]['id']
        assert task('info')['expires']
        task('verify',select())
        import tarfile
        legacy=d/'kvas-webui/state/settings'
        legacy.mkdir()
        with tarfile.open(d/'kvas-webui/state/points/1/backup.tgz') as f: f.extractall(legacy,filter='data')
        assert points()[-1]['reason']=='legacy'
        task('verify',select(-1))
        export=task('export',select())
        requestid=http('/api','status').split()[0]
        raw=subprocess.check_output(curl+['-b',jar,'-H','Origin: '+url,'-H','Content-Type: text/plain','-H','X-Kvas-Token: '+token,'--data-binary','download '+requestid,url+'/kvas/api'])
        assert hashlib.sha256(raw).hexdigest()==export['sha'],raw[:50]
        http('/api','download '+requestid,401,user=False)
        time.sleep(.2)
        assert not (d/'run/archive').exists()
        task('info')
        http('/api','download '+requestid,409)

        before=(d/'adblock/ads.hosts.list').read_bytes()
        r=task('filters')['rev']
        job('sourceadd',r+'\nhttps://localhost/a','taskfailed')
        url2='https://raw.githubusercontent.com/test/user/main/broken'
        assert url2 in task('sourceadd',r+'\n'+url2)['sources']
        job('allowadd',r+'\nads.example','changed')
        job('rebuild',rev(),'taskfailed')
        assert (d/'adblock/ads.hosts.list').read_bytes()==before
        task('sourcedel',rev()+'\n'+url2)
        task('allowadd',rev()+'\nads.example')
        task('rebuild',rev())
        assert (d/'adblock/ads.hosts.list').read_text()=='0.0.0.0 second.example\n'
        task('allowdel',rev()+'\nads.example')
        assert len(points())==4
        task('recover',select(-1))
        assert task('journal')[0][1]=='recover'
        corrupted=d/'kvas-webui/state/points/3/backup.tgz'
        corrupted.write_bytes(b'corrupt')
        job('verify',select(2),'taskfailed')
        job('recover',select(2),'taskfailed')
        task('recover',select(0))
        task('recover',select(-1))
        assert (d/'adblock/ads.hosts.list').read_bytes()==before
        old=revision()
        http('/api','a'*32+' vpn\n'+old+'.other',400)
        before_points=points()
        job('vpn',old+'.Wireguard99','changed')
        assert points()==before_points
        (d/'restartfail').touch()
        job('adson',old+'.on','adsrollback')
        assert (d/'dnsmasq.conf').read_text()=='server=1.1.1.1\n'
        job('adson',old+'.on','ok')
        job('adsoff',old+'.off','changed')
        job('adsoff',revision()+'.off','ok')
        job('dnson',revision()+'.on','ok')
        job('dnsoff',revision()+'.off','ok')
        job('vpn',revision()+'.Wireguard1','ok')
        job('vpn',revision()+'.Wireguard2','ok')
        assert hosts.read_text()=='base.example\n'
        lib.write_text(lib.read_text()+'# incompatible')
        job('dnson',revision()+'.on','changed')
        lib.write_text(lib.read_text().removesuffix('# incompatible'))
        job('apply',base()+''.join('\n+x%d.org'%i for i in range(501)),'invalid')
        job('apply',base()+''.join('\n+x%d.org'%i for i in range(500)))
        assert len(hosts.read_text().splitlines())==501
        job('restore',base())
        before_points=points()
        job('apply','0'*64+'\n+test.example','stale')
        assert points()==before_points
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
                tab=browser.new_page(ignore_https_errors=True)
                tab.set_default_timeout(6000)
                errors=[]
                tab.on('pageerror',lambda e:errors.append(str(e)))
                tab.goto(url)
                def browser_login():
                    tab.fill('#user','operator')
                    tab.fill('#pass','testpassword1234')
                    tab.check('#trust')
                    tab.click('button')
                    tab.wait_for_selector('#openList')
                tab.fill('#user','operator')
                tab.fill('#pass','wrong')
                tab.click('button')
                tab.wait_for_selector('output:not(:empty)')
                assert 'Проверь логин' in tab.inner_text('output')
                assert not tab.context.cookies()
                browser_login()
                cookies=tab.context.cookies()
                assert any(c['httpOnly'] and c['secure'] and c['sameSite']=='Lax' and c['path']=='/kvas/' and c['expires']>0 for c in cookies)
                tab.reload()
                tab.wait_for_selector('#openList')
                tab.click('nav button[data-page="5"]')
                for host,hit in [('a.base.example',True),('evilbase.example',False)]:
                    tab.fill('#lookup',host)
                    tab.press('#lookup','Enter')
                    assert ('Подходящие' in tab.inner_text('#details'))==hit
                tab.get_by_text('Проверить на роутере',exact=True).click()
                tab.get_by_text('192.0.2.10',exact=False).wait_for()
                tab.click('nav button[data-page="2"]')
                tab.get_by_text('Проверить правило',exact=True).click()
                tab.get_by_text('Приостановить',exact=True).click()
                assert 'напрямую' in tab.inner_text('dialog')
                tab.click('#cancel')
                tab.click('[data-action=vpn]')
                assert 'AWG0' in tab.inner_text('#caption')
                tab.click('#cancel')
                tab.click('nav button[data-page="3"]')
                before=(d/'run/panel.html').stat().st_mtime_ns
                tab.get_by_text('Показать списки',exact=True).click()
                tab.get_by_text('Пересобрать список',exact=True).wait_for()
                tab.set_viewport_size({'width':320,'height':720})
                assert tab.evaluate('document.documentElement.scrollWidth')<=320
                tab.set_viewport_size({'width':1280,'height':850})
                tab.click('#adcount')
                tab.wait_for_selector('#adtotal:not(:empty)')
                assert tab.inner_text('#adtotal').endswith(' 2')
                assert before==(d/'run/panel.html').stat().st_mtime_ns
                assert tab.get_by_role('switch').get_attribute('aria-checked')=='false'
                tab.click('[data-action=adson]')
                with tab.expect_navigation(): tab.click('#accept')
                tab.wait_for_selector('[data-action=adsoff]')
                assert tab.get_by_role('switch').get_attribute('aria-checked')=='true'
                tab.click('nav button[data-page="4"]')
                tab.get_by_role('switch').click()
                tab.click('#cancel')
                assert tab.get_by_role('switch').get_attribute('aria-checked')=='false'
                tab.click('#options')
                tab.wait_for_selector('#devices .line')
                tab.get_by_text('Показать копии и версию для отката',exact=True).click()
                tab.locator('.point').first.wait_for()
                tab.locator('.point').first.get_by_text('Проверить',exact=True).click()
                tab.get_by_text('✓ Целостность подтверждена',exact=True).wait_for()
                tab.locator('.point').first.get_by_text('Скачать',exact=True).click()
                with tab.expect_download() as dl: tab.click('#accept')
                with tarfile.open(dl.value.path()) as archive: assert './hashes' in archive.getnames()
                tab.get_by_text('Показать журнал',exact=True).click()
                tab.get_by_text('Подготовка архива',exact=False).wait_for()
                tab.get_by_text('Проверить обновления',exact=True).click()
                tab.get_by_text('Установить 1.0.1',exact=True).wait_for()
                tab.on('dialog',lambda dialog:dialog.accept())
                tab.get_by_text('Выйти',exact=True).click()
                tab.wait_for_selector('#user')
                browser_login()
                tab.click('#openList')
                assert tab.input_value('#scope')=='mask'
                tab.fill('#names','https://www.Example.org/path?q=1\n*.example.org\nпример.рф')
                tab.click('#add')
                assert 'Повторов 1' in tab.inner_text('#stats')
                tab.click('#send')
                assert tab.inner_text('#review')=='+*.example.org\n+*.xn--e1afmkfd.xn--p1ai'
                tab.click('#cancel')
                for _ in range(2): tab.locator('#changes button').first.click()
                tab.select_option('#scope','both')
                tab.fill('#names','www.test.example\n*.test.example')
                tab.click('#add')
                tab.click('#send')
                assert tab.inner_text('#review')=='+test.example\n+*.test.example'
                tab.click('#cancel')
                for _ in range(2): tab.locator('#changes button').first.click()
                tab.select_option('#scope','host')
                tab.fill('#names','bad..host\n*.good.example')
                tab.click('#add')
                assert 'Ошибок 1' in tab.inner_text('#stats') and tab.is_disabled('#send')
                tab.fill('#names','*.www.good.example')
                tab.click('#add')
                assert '+ good.example' in tab.inner_text('#changes')
                tab.locator('#changes button').click()
                tab.select_option('#scope','keep')
                tab.set_input_files('#import',dict(name='domains.txt',mimeType='text/plain',buffer=b'# note\nbase.example\ntest.example\ntest.example\n'))
                tab.wait_for_selector('#changes .line')
                assert tab.locator('#changes .line').count()==1
                tab.click('#add')
                tab.click('#send')
                assert tab.inner_text('#review')=='+test.example'
                tab.click('#cancel')
                assert hosts.read_text()=='base.example\n'
                tab.click('#send')
                with tab.expect_navigation(): tab.click('#accept')
                assert hosts.read_text()=='base.example\ntest.example\n'
                assert tab.locator('#list b').count()==2
                assert tab.input_value('#scope')=='keep'
                tab.check('#all')
                tab.fill('input[type=search]','test.example')
                assert tab.is_checked('#all')
                tab.uncheck('#all')
                tab.click('#deleteSelected')
                tab.click('#send')
                assert tab.inner_text('#review')=='-base.example'
                tab.click('#cancel')
                tab.locator('#changes button').click()
                tab.fill('input[type=search]','')
                tab.check('#all')
                tab.click('#deleteSelected')
                tab.click('#send')
                assert 'Нельзя удалить' in tab.text_content('#caption') and tab.is_hidden('#accept')
                tab.click('#cancel')
                tab.fill('#names','new.example')
                tab.click('#add')
                tab.click('#send')
                assert tab.inner_text('#review')=='-base.example\n-test.example\n+new.example'
                with tab.expect_navigation(): tab.click('#accept')
                assert hosts.read_text()=='new.example\n'
                tab.set_viewport_size({'width':320,'height':720})
                for page in (1,2,3,4):
                    tab.evaluate('i=>go(i)',page)
                    assert tab.evaluate('document.documentElement.scrollWidth')<=320,page
                tab.set_viewport_size({'width':1280,'height':850})
                tab.click('nav button[data-page="6"]')
                tab.click('#restore')
                with tab.expect_navigation(): tab.click('#accept')
                assert hosts.read_text()=='base.example\ntest.example\n'
                job('apply',base()+'\n-test.example')
                with tab.expect_navigation(): tab.click('#refresh')
                tab.set_viewport_size({'width':320,'height':720})
                assert tab.evaluate('document.documentElement.scrollWidth')<=320
                assert not errors,errors
                browser.close()
                print('Browser tests OK')
        job('apply',base()+'\n+remove.example')
        job('apply',base()+'\n-remove.example')
        assert hosts.read_text()=='base.example\n'
        login('no',another)
        service('restart')
        assert 'id="trust"' in http(user=another)
        assert 'data-token=' in http()
        service('password')
        assert 'id="trust"' in http()
        login()
        assert 'data-token=' in http()
        service('restart')
        assert 'data-token=' in http()
        service('update')
        service('rollback')
        assert 'data-token=' in http()
        assert (tls/'cert.pem').read_bytes()==cert
        (d/'api.lua').write_text('bad syntax here')
        service('update',True)
        http()
        assert 'enabled=yes' in menu('status')
        token=re.search('data-token="([0-9a-f]+)"',http())[1]
        login('yes',another)
        http('/api','revoke-all')
        http('/api','status',401,user=another)
        http('/api','status',401)
        login()
        cli('revoke-all')
        http('/api','status',401)
        service('remove')
        assert not (d/'kvas-webui-devices').exists()
        assert not (d/'kvas-webui/state/menu.sha256').exists()
        assert not (d/'bin-kvas-webui').is_symlink()
        assert (tls/'cert.pem').read_bytes()==cert and {item.name for item in (d/'init.d').iterdir()}=={'S56dnsmasq','S09dnscrypt-proxy2'}
        print('Service tests OK')
    finally:
        if (d/'run').exists():
            for l in (d/'run/private').glob('*.log'): print(l.name,l.read_text()[-550:])
            service('stop')
