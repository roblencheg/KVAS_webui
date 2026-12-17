"""Called by KVAS_PROXY_TEST=1 KVAS_SETUP_TEST=1 python tests/service.py ../build/src."""
import os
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
    (d/'wizard').write_text(src)
    rule=d/'rule'
    rule.write_text('')
    (d/'ndmc').write_text('''#!/bin/sh
set -eu
rule="$fixtures/rule"
case "$2" in
    'show ndns') echo 'name: test'; echo 'domain: keenetic.pro';;
    'show running-config') echo 'ip http ssl redirect'; cat "$rule";;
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

    local='\n2\ny\noperator\n'
    run('192.168.7.1\n',True)
    run('\n2\nn\n')
    for file in ('install.sh','service.sh'):
        run(local,True,file)
        assert not (d/'bin-kvas-webui').is_symlink()
    run(local)
    assert not rule.read_text()
    assert (d/'kvas-webui/state/ip').read_text().strip()=='127.0.0.1'
    foreign='ip http proxy kvas\n    security-level public\n'
    rule.write_text(foreign)
    run('1\ny\n',True)
    assert rule.read_text()==foreign
    rule.write_text('')
    plain.trust=True
    run('1\ny\n',True)
    assert not rule.read_text() and not (d/'dnsmasq.d/kvas-webui.dnsmasq').exists()
    assert not (d/'saved').exists()
    service('status')
    service('remove')
    plain.trust=False
    run('\n\ny\noperator\ny\n')
    assert (d/'saved').exists()
    assert (d/'kvas-webui/state/keendns').read_text().strip()=='only '+name
    for flag in ['security-level private','x-real-ip','preserve-host','preserve-origin']:
        assert flag in rule.read_text()
    users=(d/'kvas-webui/state/users').read_bytes()
    run('')
    assert users==(d/'kvas-webui/state/users').read_bytes()
    kd('diagnose')
    service('remove')
    (d/'saved').unlink()
    run('\n3\ny\noperator\nn\n')
    assert (d/'kvas-webui/state/keendns').read_text().strip()=='dual '+name
    assert not (d/'saved').exists()
    service('remove')
    print('Wizard tests OK')
