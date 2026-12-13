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
    def snapshot():
        return subprocess.run(['sh'], input=script.encode(),capture_output=True)
    assert snapshot().returncode != 0
    browser = pw.chromium.launch(executable_path=os.getenv('CHROME_BIN') or None, args=['--disable-gpu'])
    page = browser.new_page()
    page.set_default_timeout(2500)
    errors,network=[],[]
    page.on('pageerror',lambda e: errors.append(str(e)))
    page.on('request',lambda r: network.append(r.url) if not r.url.startswith('file:') else None)
    for amount in [0,51]:
        values = ['*.example.org # comment','192.0.2.0/24','пример.рф','</div><script>throw Error()</script>']+[f'host{i}.example.org' for i in range(47)]
        (work/'hosts.list').write_text('\n'.join(values[:amount]))
        result=snapshot()
        assert result.returncode==0,result.stderr
        path=work/'page.html'
        path.write_bytes(result.stdout)
        page.goto(path.as_uri())
        assert page.inner_text('.count')==f'{amount} из {amount}'
        assert '1.1.8-release_2' in page.inner_text('#version')
        if amount:
            assert page.locator('#list b').count()==40
            page.click('#more')
            assert page.locator('#list b').count()==51
            page.fill('input','ПРИМЕР')
            assert page.inner_text('#list b')=='пример.рф'
            page.fill('input','')
            page.click('#theme')
            for width in [320,390,768,1360]:
                page.set_viewport_size({'width':width,'height':850})
                assert page.evaluate('document.documentElement.scrollWidth')<=width
    (work/'hosts.list').write_bytes(b'x'*262145)
    assert snapshot().returncode != 0
    assert not errors and not network,(errors,network)
    print('Snapshot tests OK')
