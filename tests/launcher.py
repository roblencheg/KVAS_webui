"""Exercise the content script against a synthetic SPA. No router access."""
import os, zipfile
from pathlib import Path
from playwright.sync_api import sync_playwright

js=Path('extension/launcher.js').read_text()
with zipfile.ZipFile('dist/KVAS-Launcher.zip') as z:
    assert set(z.namelist())=={'launcher.js','manifest.json'}
    for name in z.namelist(): assert z.read(name)==Path('extension',name).read_bytes()
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=os.getenv('CHROME_BIN') or None,args=['--disable-gpu'])
    page=browser.new_page()
    page.set_default_timeout(2500)
    errors=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    page.route('**/*',lambda r:r.fulfill(content_type='text/html; charset=utf-8',body='<title>Keenetic Giga</title><form><input type=password></form>'))
    for origin in ['https://192.168.1.1:8787','https://example.org','http://my.keenetic.net','https://192.168.1.1']:
        page.goto(origin)
        page.add_script_tag(content=js)
        host=page.locator('#kvas-launcher')
        assert not host.count()
        page.evaluate('document.querySelector("form").remove()')
        if origin.endswith(('8787','org')):
            page.wait_for_timeout(100)
            assert not host.count()
            continue
        page.wait_for_selector('#kvas-launcher[floating]')
        for i in range(2):
            page.evaluate("""document.body.innerHTML='<nav style="width:240px"><a style="display:block;height:42px">Монитор Wi-Fi</a></nav>'""")
            page.wait_for_selector('nav > a + #kvas-launcher')
            link=host.locator('a')
            assert link.get_attribute('href')=='https://192.168.1.1:8787/'
            assert link.get_attribute('target')=='_blank'
            assert host.count()==1
    assert not errors,errors
    browser.close()
print('Launcher tests OK')
