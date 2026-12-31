"""Fast cross-client checks. Uses only Python's standard library."""
import hashlib
import ssl
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "Zulip"
server, mobile = root / "web-server", root / "mobile"
for folder in ("zerver", "zproject"):
    for source in (server / folder).rglob("*.py"):
        compile(source.read_bytes(), str(source), "exec")
rtc = server / "web/src/nivasky_rtc.js"
subprocess.run(["node", "--check", str(rtc)], check=True)
if rtc.read_text(encoding="utf-8") != (mobile / "android/app/src/main/assets/nivasky_rtc.js").read_text(encoding="utf-8"):
    raise SystemExit("Android and web call implementations differ")
cert = (root / "NIVASKY-portal.cer").read_bytes()
for path in ("assets/nivasky_portal.pem", "android/app/src/debug/res/raw/nivasky_portal.pem"):
    if (mobile / path).read_text() != ssl.DER_cert_to_PEM_cert(cert):
        raise SystemExit(f"Unexpected certificate content in {path}")
print("Portal Python, WebRTC assets and TLS certificates verified", hashlib.sha256(cert).hexdigest())
