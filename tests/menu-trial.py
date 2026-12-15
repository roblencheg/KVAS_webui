"""Simulate two bind mounts in a disposable directory, without privileges."""
import os, subprocess, tempfile
from pathlib import Path
from playwright.sync_api import sync_playwright
script=Path('scripts/menu-trial.sh').read_text()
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
    page.write_text(orig)
    mock=script.replace('PATH=/opt/bin:',f'PATH={tmp}:/opt/bin:').replace('$(id -u)','0').replace('/usr/share/htdocs_',str(web)).replace('/proc/self/mountinfo',tmp+'/mountinfo').replace('lock=/tmp/',f'lock={tmp}/').replace('$(cat /opt/etc/kvas-webui/state/ip)','192.168.1.1').replace('/opt/etc/init.d/S99kvaswebui','true').replace('sleep 120 &','sleep 0.1 &')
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
    for mode in ('success','failure','conflict'):
        (d/'events').write_text('')
        initial='1 0 0:1 / /tmp rw - tmpfs tmpfs rw\n'
        if mode=='conflict': initial+=f'2 1 0:1 /foreign {page} rw - tmpfs tmpfs rw\n'
        (d/'mountinfo').write_text(initial)
        p=subprocess.run(['sh'],input=mock,text=True,cwd=d,env=dict(os.environ,FAIL=str(int(mode=='failure'))),capture_output=True)
        assert (p.returncode==0)==(mode=='success'),p.stderr
        assert len((d/'events').read_text().splitlines())==dict(success=4,failure=2,conflict=0)[mode],p.stderr
        assert (d/'mountinfo').read_text()==initial and page.read_text()==orig
        assert not (icons/'kvas-trial.js').exists() and not (d/'kvas-menu-trial').exists()
        print(mode,'OK')
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=os.getenv('CHROME_BIN') or None,args=['--disable-gpu'])
    t=b.new_page()
    t.set_default_timeout(2000)
    t.route('**/*',lambda r:r.fulfill(content_type='text/html; charset=utf-8',body='<ndw-root><input type=password></ndw-root>'))
    t.goto('https://192.168.1.1/')
    t.add_script_tag(content=js)
    assert not t.locator('#kvas-menu-link').count()
    for name in ('Интернет-фильтры','Firewall','Межсетевой экран'):
        t.evaluate("""name=>document.querySelector('ndw-root').innerHTML='<nav style="width:265px"><a style="display:block;height:40px;padding-left:26px" href="/filters"><span>'+name+'</span></a></nav>'""",name)
        link=t.locator('nav > a + #kvas-menu-link')
        link.wait_for()
        assert link.count()==1 and link.get_attribute('href')=='https://192.168.1.1:8787/'
        assert link.get_attribute('rel')=='noopener noreferrer'
    b.close()
    print('Browser OK')
