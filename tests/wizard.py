"""Called by KVAS_PROXY_TEST=1 KVAS_SETUP_TEST=1 python tests/service.py ../build/src."""
import os, hashlib
import subprocess
from pathlib import Path


def run_wizard(d, name, service, kd, plain):
    # Real 1.0.0 manifest and digests. Install the already sandboxed copies
    # from service.py *after* validation to avoid privileged router paths.
    td = str(d)
    src = Path('setup.sh').read_text()
    src = src.replace('/opt/etc/', td+'/').replace('/opt/bin/kvas-webui', td+'/bin-kvas-webui')
    src = src.replace('/opt/bin/kvas', td+'/kvas').replace('/opt/lib/opkg/info/kvas.control',td+'/kvas.control')
    src = src.replace('PATH=/opt/bin:',f'PATH={td}:/opt/bin:').replace('[ "$(id -u)" = 0 ]','true')
    src = src.replace('[ -t 0 ]','true').replace('/tmp/kvas-webui-setup.lock',td+'/lock')
    src = src.replace('p[1]==10','p[1]==127 || p[1]==10')
    src = src.replace('sh "$work/service.sh" install', 'sh "$fixtures/service.sh" install')
    src=src.replace('sh "$work/service.sh" update','sh "$fixtures/service.sh" update')
    src=src.replace('/opt/apps/kvas',td+'/apps/kvas')
    pkg=d/'fixture.ipk'
    if os.getenv('TEST_KVAS_IPK'):
        pkg.write_bytes(Path(os.environ['TEST_KVAS_IPK']).read_bytes())
    else:
        pkg.write_bytes(b'fixture')
        src=src.replace('6a1e2877153e532643fd5da0966ab57ac7555a849dac84226661b7e9315e4219',hashlib.sha256(pkg.read_bytes()).hexdigest())
    (d/'wizard').write_text(src)
    (d/'opkg').write_text((d/'opkg').read_text().replace('print-architecture)', '''install)
    cmp "$2" "$fixtures/fixture.ipk" || exit 1
    cp "$fixtures/control.good" "$fixtures/kvas.control"
    cp "$fixtures/sources.good" "$fixtures/adblock/sources.list"
    echo 'SETUP_FINISHED=' > "$fixtures/kvas.conf"
    cp "$fixtures/kv.good" "$fixtures/kvas"
    chmod +x "$fixtures/kvas"
    ;;
print-architecture)'''))
    rule=d/'rule'
    rule.write_text('')
    (d/'ndmc').write_text('''#!/bin/sh
set -eu
rule="$fixtures/rule"
case "$2" in
    'opkg dns-override') touch "$fixtures/dns-on";;
    'show ndns') [ ! -f "$fixtures/no-domain" ] || exit 0; echo 'name: test'; echo 'domain: keenetic.pro';;
    'show running-config')
        echo 'ip http ssl redirect'
        cat "$rule"
        if [ -e "$fixtures/omit-lf" ]; then printf '!'; fi
        if [ -e "$fixtures/failed-config" ]; then exit 1; fi
        ;;
    'ip http proxy kvas security-level private')
        test ! -s "$rule"
        echo "ip http proxy kvas" > "$rule"
        echo "    security-level private" >> "$rule";;
    'ip http proxy kvas no '*) sed -i "/^    ${2##* }$/d" "$rule";;
    'ip http proxy kvas '*)
        grep -q 'security-level private' "$rule"
        echo "    ${2#ip http proxy kvas }" >> "$rule";;
    'no ip http proxy kvas') : > "$rule";;
    'system configuration save') touch "$fixtures/saved";;
    *) exit 1;;
esac
''')
    (d/'ndmc').chmod(0o700)
    (d/'ip').write_text('#!/bin/sh\necho "inet 10.9.8.7/24"\necho "inet 127.0.0.1/24"\n')
    with (d/'curl').open() as f:
        real=f.read()
    (d/'curl').write_text('''#!/bin/sh
case "$*" in
    *79/rci/opkg/dns-override*) if [ -f "$fixtures/dns-on" ]; then echo true; else echo false; fi; exit;;
    *qzeleza/kvas/*)
        for file do :; done
        cp "$fixtures/fixture.ipk" "$file"
        if [ "$corrupt" = ipk ]; then echo changed >> "$file"; fi
        exit 0;;
    *kvas.test.keenetic.pro*) if [ -f "$fixtures/no-tls" ]; then exit 60; fi;;
    *raw.githubusercontent.com/*)
        for file do :; done
        case "$file" in
            install.sh) cp "$source/install.sh" "$file" ;;
            *) cp "$source/scripts/$file" "$file" ;;
        esac
        if [ "$file" = "$corrupt" ]; then echo changed >> "$file"; fi
        exit 0;;
esac
'''+real)

    def run(lines, fail=False, corrupt=''):
        result=subprocess.run(['sh',str(d/'wizard')],input=lines,capture_output=True,text=True,
            env=dict(os.environ,fixtures=td,source=str(Path.cwd()),corrupt=corrupt,
                     SSH_CONNECTION='127.0.0.2 52500 127.0.0.1 22'),timeout=100)
        print('Wizard',result.returncode,result.stdout[-180:],result.stderr[-160:],flush=True)
        assert bool(result.returncode)==fail, result
        return result.stdout

    local='\n2\ny\noperator\n'
    ctrl=d/'kvas.control'
    conf=d/'kvas.conf'
    (d/'control.good').write_bytes(ctrl.read_bytes())
    (d/'conf.good').write_bytes(conf.read_bytes())
    ctrl.write_text('Version: 1.1.9-beta\n')
    run('',True)
    assert '1.1.9-beta' in ctrl.read_text()
    ctrl.unlink()
    run('',True)  # Never overwrite leftover configuration.
    conf.unlink()
    (d/"adblock/sources.list").rename(d/"sources.good")
    (d/'kvas').unlink()
    (d/'kv.good').write_text('''#!/bin/sh
[ "$1" = setup ] || exit 1
cp "$fixtures/conf.good" "$fixtures/kvas.conf"
''')
    run('2\n')
    run('\n')
    run('1\n',True,'ipk')
    assert not ctrl.exists()
    run('1\nn\n')
    assert conf.read_text().strip()=='SETUP_FINISHED='
    run('y\nn\n')
    assert not (d/'dns-on').exists()
    run('y\ny\nn\n\n2\nn\n')
    assert (d/'dns-on').exists() and not (d/'saved').exists()
    assert conf.read_bytes()==(d/'conf.good').read_bytes()
    (d/'no-domain').touch()
    run('\n4\n2\nn\n')
    (d/'no-domain').unlink()
    (d/'no-tls').touch()
    run('\n1\n2\nn\n')
    (d/'no-tls').unlink()
    print('KVAS provisioning, version checks, DNS consent and TLS fallback OK',flush=True)
    run('192.168.7.1\n',True)
    cancelled=run('\n2\nn\n')
    assert 'Установить WebUI на 127.0.0.1? [Y/n]' in cancelled
    assert 'Загрузка install.sh' not in cancelled
    run('\n2\n',True)  # EOF must not confirm.
    service_path=d/'service.sh'
    original=service_path.read_text()
    mock='hash=$(echo testpassword1234 | openssl passwd -6 -stdin)'
    assert mock in original
    service_path.write_text(original.replace(mock, 'echo "Verify failure" >&2; exit 1'))
    run('\n2\n\noperator\n',True)
    service_path.write_text(original)
    assert not (d/'kvas-webui/current').exists()
    assert not (d/'kvas-webui/state/users').exists()
    assert not (d/'bin-kvas-webui').is_symlink()
    print('Install default, cancellation, EOF and password failure OK',flush=True)
    for file in ('install.sh','service.sh'):
        run(local,True,file)
        assert not (d/'bin-kvas-webui').is_symlink()
    # Full fresh run in one session, with an invalid KeenDNS certificate.
    for item in (ctrl,conf,d/'kvas',d/'adblock/sources.list'):
        item.unlink()
    (d/'no-tls').touch()
    run('1\ny\n\n\n\noperator\n')
    (d/'no-tls').unlink()
    assert conf.read_bytes()==(d/'conf.good').read_bytes()
    print('One-session KVAS + WebUI install OK',flush=True)
    assert not rule.read_text()
    assert (d/'kvas-webui/state/ip').read_text().strip()=='127.0.0.1'
    foreign='ip http proxy kvas\n    security-level public\n'
    rule.write_text(foreign)
    run('2\n1\ny\n',True)
    assert rule.read_text()==foreign
    rule.write_text('')
    (d/'omit-lf').touch()
    (d/'failed-config').touch()
    run('2\n1\ny\n',True)
    assert not rule.read_text() and not (d/'saved').exists()
    (d/'failed-config').unlink()
    plain.trust=True
    run('2\n1\ny\n',True)
    assert not rule.read_text() and not (d/'dnsmasq.d/kvas-webui.dnsmasq').exists()
    assert not (d/'saved').exists()
    service('status')
    plain.trust=False
    users=(d/'kvas-webui/state/users').read_bytes()
    run('2\n1\ny\ny\n')
    assert users==(d/'kvas-webui/state/users').read_bytes()
    assert (d/'kvas-webui/state/keendns').read_text().strip()=='only '+name
    assert 'security-level private' in rule.read_text()
    kd('diagnose')
    print('KeenDNS resume without final LF OK',flush=True)
    service('remove')
    (d/'omit-lf').unlink()
    (d/'saved').unlink()
    rule.write_text('')
    run('\n\ny\noperator\ny\n')
    assert (d/'saved').exists()
    assert (d/'kvas-webui/state/keendns').read_text().strip()=='only '+name
    for flag in ['security-level private','x-real-ip','preserve-host','preserve-origin']:
        assert flag in rule.read_text()
    users=(d/'kvas-webui/state/users').read_bytes()
    run('\n')
    run('4\nno\n')
    run('3\ny\n')
    assert users==(d/'kvas-webui/state/users').read_bytes()
    kd('diagnose')
    service('remove')
    (d/'saved').unlink()
    run('\n3\ny\noperator\nn\n')
    assert (d/'kvas-webui/state/keendns').read_text().strip()=='dual '+name
    assert not (d/'saved').exists()
    run('4\nREMOVE\n')
    assert not (d/'bin-kvas-webui').exists() and ctrl.exists()
    print('Wizard tests OK')
