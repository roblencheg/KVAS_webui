"""Build local IPK fixtures for lighttpd tests."""
import hashlib, tarfile

def packages(d, src):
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
    import subprocess
    with tarfile.open(d/'data.tar.gz','w:gz') as data:
        for lib in ['libssl.so.3','libcrypto.so.3']:
            path=subprocess.check_output(['cc','-print-file-name='+lib],text=True).strip()
            data.dereference=True
            data.add(path,arcname='./opt/lib/'+lib)
    with tarfile.open(d/'libopenssl.ipk','w:gz') as archive:
        archive.add(d/'data.tar.gz',arcname='./data.tar.gz')
    index = ''
    for archive in d.glob('*.ipk'):
        filename = archive.stem + '_1.4.85-1_mipsel-3.4.ipk'
        (d/filename).write_bytes(archive.read_bytes())
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        index += f'Package: {archive.stem}\nFilename: {filename}\nSHA256sum: {digest}\n\n'
    (d/'curl').write_text("""#!/bin/sh
case "$*" in *bin.entware.net/*) [ "$1" != -q ] || shift ;; esac
if [ "$1" = -q ]; then exec /usr/bin/curl "$@"; fi
while [ "$#" -gt 3 ]; do shift; done
[ "$1" = "https://bin.entware.net/mipselsf-k3.4/${1##*/}" ] || exit 1
cp "$fixtures/${1##*/}" "$3"
""")
    (d/'curl').chmod(0o700)
    return index
