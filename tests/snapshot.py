"""Run with Python 3 and Playwright Chromium from the project root."""
import os
import subprocess
import tempfile
from pathlib import Path
from playwright.sync_api import sync_playwright

with tempfile.TemporaryDirectory() as tmp, sync_playwright() as pw:
    work = Path(tmp)
    script = Path('scripts/snapshot.sh').read_text().replace('/opt/etc/hosts.list', str(work/'hosts.list'))
    script = script.replace('/opt/lib/opkg/info/kvas.control', str(work/'kvas.control'))
    (work/'kvas.control').write_text('Version: 1.1.8-release_2\n')
    script=script.replace('/opt/etc/',str(work)+'/').replace('PATH=/opt/bin:',f'PATH={work}:/opt/bin:')
    (work/'kvas.conf').write_text('INFACE_ENT=nwg2\nINFACE_CLI=Wireguard0\nTOKEN=PRIVATE_TEST_VALUE\n')
    (work/'inface_equals').write_text('Wireguard1|nwg20|Other\nWireguard2|nwg2|Demo\n')
    (work/'dnsmasq.conf').write_text('addn-hosts='+str(work)+'/adblock/ads.hosts.list\n')
    (work/'adblock').mkdir()
    (work/'adblock/ads.hosts.list').touch()
    (work/'curl').write_text("""#!/bin/sh
echo '[{"id":"Wireguard2","state":"up","description":"Demo","extra":"PRIVATE_TEST_VALUE"}]'
""")
    (work/'curl').chmod(0o700)
    def snapshot():
        return subprocess.run(['sh'], input=script.encode(),capture_output=True)
    assert snapshot().returncode != 0
    browser = pw.chromium.launch(executable_path=os.getenv('CHROME_BIN') or None, args=['--disable-gpu'])
    page = browser.new_page()
    page.set_default_timeout(2500)
    errors,network=[],[]
    page.on('pageerror',lambda e: errors.append(str(e)))
    page.on('request',lambda r: network.append(r.url) if not r.url.startswith('file:') else None)
    for amount in [0,119]:
        values = ['*.example.org # comment','192.0.2.0/24','пример.рф','</div><script>throw Error()</script>']+[f'host{i}.example.org' for i in range(115)]
        (work/'hosts.list').write_text('\n'.join(values[:amount]))
        result=snapshot()
        assert result.returncode==0,result.stderr
        path=work/'page.html'
        path.write_bytes(result.stdout)
        page.goto(path.as_uri())
        assert page.inner_text('.count')==f'{amount} из {amount}'
        assert '1.1.8-release_2' in page.inner_text('#version')
        assert 'PRIVATE_TEST_VALUE' not in page.content()
        assert page.inner_text('#vpnName')=='Demo'
        assert page.text_content('#iface')=='Wireguard2' and page.text_content('#vpnStatus')=='Подключено'
        assert 'Включена' in page.text_content('.grid')
        if amount:
            page.screenshot(path=str(work/'desktop.png'))
            page.click('#openList')
            with page.expect_download() as dl: page.click('#export')
            assert len(Path(dl.value.path()).read_text().splitlines())==119
            assert page.locator('#list b').count()==40
            page.click('#more')
            page.click('#more')
            assert page.locator('#list b').count()==119
            page.fill('input','ПРИМЕР')
            assert page.inner_text('#list b')=='пример.рф'
            page.fill('input','')
            page.click('#theme')
            for width in [320,390,768,1360]:
                page.set_viewport_size({'width':width,'height':850})
                if width==390: page.click('#menu')
                if width in (390,1360):
                    page.locator('nav button').nth(2).click()
                    assert 'Wireguard2' in page.inner_text('#details')
                    page.click('#theme')
                assert page.evaluate('document.documentElement.scrollWidth')<=width
    # Serve the actual editor template and intercept only its network boundary.
    page.close()
    editor=browser.new_page()
    editor.set_default_timeout(2000)
    editor.on('pageerror',lambda e:errors.append(str(e)))
    token='a'*48
    html=subprocess.check_output(['sh'],input=script.encode(),env=dict(os.environ,KVAS_EDIT_TOKEN=token)).decode()
    plans=[]
    def endpoint(route):
        if route.request.url.endswith('/plan'):
            plans.append((route.request.headers.get('x-kvas-token'),route.request.post_data))
            route.fulfill(status=200,body='QUEUED')
        else:
            route.fulfill(content_type='text/html; charset=utf-8',body=html)
    editor.route('https://example.test/**',endpoint)
    editor.goto('https://example.test/')
    editor.click('#openList')
    editor.fill('#names','https://WWW.Example.com/path\n*.demo.test\n*.demo.test')
    editor.click('#add')
    assert editor.locator('#changes .line').count()==2
    editor.click('[aria-label="Удалить host1.example.org"]')
    editor.click('#send')
    editor.wait_for_selector('text=План передан',timeout=2000)
    assert len(plans)==1 and plans[0][0]==token
    assert plans[0][1].splitlines()[1:]==['+www.example.com','+*.demo.test','-host1.example.org']
    assert len(plans[0][1].splitlines()[0])==64
    (work/'hosts.list').write_bytes(b'x'*262145)
    assert snapshot().returncode != 0
    assert not errors and not network,(errors,network)
    print('Snapshot tests OK')
