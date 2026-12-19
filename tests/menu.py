"""Simulate two bind mounts in a disposable directory, without privileges."""
import os, subprocess, tempfile, hashlib
from pathlib import Path
from playwright.sync_api import sync_playwright
script=Path('scripts/menu.sh').read_text()
assert os.getuid()!=0
js=script.split("<<'JS'\n")[1].split('\nJS\n')[0]
with tempfile.TemporaryDirectory() as tmp:
    d=Path(tmp)
    web=d/'web'
    icons=web/'assets/images/favicon'
    icons.mkdir(parents=True)
    (icons/'favicon.ico').write_bytes(b'icon')
    page=web/'index.html'
    orig='<body><ndw-root></ndw-root><script src="main-738F99F.js"></script></body>'.ljust(4756)
    newer='<body><ndw-root></ndw-root><link href="styles-266A497.css"><script src="polyfills-266A497.js"></script><script src="main-266A497.js"></script></body>'.ljust(4756)
    digest=lambda html: hashlib.sha256(html.encode()).hexdigest()
    script=script.replace('1b281443e47f5fdb07c18903433472e8d5c1dab8e9e94b34f1b04f795b7906a8',digest(orig)).replace('cbf3d7fba1a30522462d25a56b044a5c601c212b187851f219a74e72139e173b',digest(newer))
    page.write_text(orig)
    mock=script.replace('PATH=/opt/bin:',f'PATH={tmp}:/opt/bin:').replace('$(id -u)','0').replace('/usr/share/htdocs_',str(web)).replace('/proc/self/mountinfo',tmp+'/mountinfo').replace('lock=/tmp/',f'lock={tmp}/').replace('$(cat /opt/etc/kvas-webui/state/ip)','192.168.1.1').replace('/opt/etc/init.d/S99kvaswebui','true').replace('sleep 120 &','sleep 0.1 &')
    mock=mock.replace('guard=/tmp/',f'guard={tmp}/').replace('pref=/opt/etc/kvas-webui/state/menu.sha256',f'pref={tmp}/pref')
    mock=mock.replace('sh /opt/etc/kvas-webui/current/service.sh status','true').replace('$3=="0"',f'$3=="{os.getuid()}"')
    mock=mock.replace('/opt/etc/kvas-webui/state/keendns',tmp+'/keendns')
    (d/'menu.sh').write_text(mock)
    (d/'mount').write_text('''#!/bin/sh
set -e
if [ "$FAIL" = 1 ] && [ "$4" = "$PWD/web/index.html" ]; then exit 2; fi
mv "$4" "$4.old"
cp -R "$3" "$4"
echo "45 1 0:1 ${3#$PWD} $4 rw - tmpfs tmpfs rw" >>mountinfo
echo "on $4" >>events
''')
    (d/'umount').write_text('''#!/bin/sh
set -e
rm -rf "$1"
mv "$1.old" "$1"
awk -v dst="$1" '$5!=dst' mountinfo >copy
mv copy mountinfo
echo "off $1" >>events
''')
    for name in ('mount','umount'): (d/name).chmod(0o700)
    initial='1 0 0:1 / /tmp rw - tmpfs tmpfs rw\n'
    mi=d/'mountinfo'
    mi.write_text(initial)
    def run(action,ok=True,fail=False):
        p=subprocess.run(['sh','menu.sh',action],text=True,cwd=d,env=dict(os.environ,FAIL=str(int(fail))),capture_output=True)
        assert (p.returncode==0)==ok,(action,p.stderr,p.stdout)
        return p.stdout
    run('enable',False,True)
    assert not (d/'pref').exists() and mi.read_text()==initial
    mi.write_text(initial+f'2 1 0:1 /foreign {page} rw - tmpfs tmpfs rw\n')
    run('enable',False)
    assert 'foreign' in mi.read_text()
    mi.write_text(initial)
    run('enable')
    assert 'enabled=yes index=ours assets=ours' in run('status')
    assert 'kvas-menu-050.js' in page.read_text()
    run('enable')
    assert len(mi.read_text().splitlines())==3
    run('stop')
    assert page.read_text()==orig and mi.read_text()==initial
    page.write_text(newer)
    run('start',False,True)
    assert (d/'pref').read_text().strip()==digest(orig) and mi.read_text()==initial
    run('start')
    assert (d/'pref').read_text().strip()==digest(newer)
    run('stop')
    page.write_text(orig)
    run('start')
    run('stop')
    assert (d/'pref').read_text().strip()==digest(orig)
    future=newer.replace('266A497','ABCD123')
    for bad in (future.replace('ndw-root','bad-root'),future.replace('main-ABCD123','main-0000000')):
        page.write_text(bad)
        run('enable',False)
        assert mi.read_text()==initial
    page.write_text(future)
    run('start',False)
    run('enable')
    run('stop')
    run('start')
    run('stop')
    page.write_text(orig)
    run('enable')
    run('stop')
    page.write_text(orig.replace('body','Body'))
    run('start',False)
    assert mi.read_text()==initial
    page.write_text(orig)
    (d/'keendns').write_text('dual kvas.test.keenetic.pro\n')
    run('start')
    assert 'https://kvas.test.keenetic.pro/kvas/' in (icons/'kvas-menu-050.js').read_text()
    assert 'index=ours' in run('status')
    run('disable')
    run('start')
    assert not (d/'pref').exists() and page.read_text()==orig and mi.read_text()==initial
    assert not (d/'kvas-menu').exists()
    print('Menu lifecycle OK')
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=os.getenv('CHROME_BIN') or None,args=['--disable-gpu'])
    t=b.new_page()
    t.set_default_timeout(2000)
    t.route('**/*',lambda r:r.fulfill(content_type='text/html; charset=utf-8',body='<ndw-root><input type=password></ndw-root>'))
    t.goto('https://192.168.1.1/')
    t.add_script_tag(content=js)
    assert not t.locator('#kvas-menu-link').count()
    for name in ('Маршрутизация','Routing','Маршрутизация'):
        t.evaluate("""name=>document.querySelector('ndw-root').innerHTML='<nav style="width:265px"><a>Интернет-фильтры</a><a id="routing" style="display:block;height:40px;padding-left:26px" href="/filters"><span>'+name+'</span></a></nav>'""",name)
        link=t.locator('nav > #routing + #kvas-menu-link')
        link.wait_for()
        assert link.text_content()=='КВАС' and link.get_attribute('target')=='_blank'
        assert link.count()==1 and link.get_attribute('href')=='https://192.168.1.1:8787/'
        assert link.get_attribute('rel')=='noopener noreferrer'
    b.close()
    print('Browser OK')
