"""Check both byte encoders, including an od limited to BusyBox short options."""
import subprocess
import tempfile
from pathlib import Path

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    script = Path("scripts/snapshot.sh").read_text()
    script = script[script.index("hex(){"):script.index("data=$(")] + "hex\n"
    sample = bytes(range(256)) + b"A"*128 + "пример.рф</script>".encode()
    for encoder in ["octal", "dump"]:
        stubs = """
od(){
    [ "$*" = "-b -v" ] || exit 1
    command od -b -v
}
hexdump(){ return 1; }
"""
        if encoder == "dump":
            stubs = """
od(){ return 1; }
hexdump(){
    [ "$3" = '1/1 "%02x"' ] || exit 1
    python3 -c 'import sys; print(sys.stdin.buffer.read().hex(),end="")'
}
"""
        for data in [b"",sample,sample+b"x"]:
            out = subprocess.check_output(["sh","-c","set -eu\n"+stubs+script],input=data)
            assert out.decode() == data.hex(), encoder
        print(encoder, "OK")
