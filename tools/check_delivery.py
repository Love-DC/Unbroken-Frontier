"""Windows two-build acceptance test. Only writes to a fresh disposable directory."""
import argparse
from contextlib import contextmanager
from datetime import datetime, UTC, timedelta
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
from zipfile import ZipFile, ZIP_DEFLATED

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

from uf_delivery import Delivery, GAME, USER, EXE, digest, require
from uf_preview import Preview, pack


@contextmanager
def https(repo, tmp):
    # Process-local trust, never install the ephemeral certificate in Windows.
    key = ec.generate_private_key(ec.SECP256R1())
    now = datetime.now(UTC)
    subject = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "localhost")])
    cert = (x509.CertificateBuilder().subject_name(subject).issuer_name(subject)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(minutes=5)).not_valid_after(now + timedelta(hours=1))
            .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]), critical=False)
            .sign(key, hashes.SHA256()))
    pem = tmp / "localhost.pem"
    private = tmp / "localhost.key"
    pem.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    private.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                         serialization.NoEncryption()))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(pem, private)
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(repo))) as server:
        server.socket = context.wrap_socket(server.socket, server_side=True)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"https://localhost:{server.server_port}", pem
        finally:
            server.shutdown()
            thread.join()


def snapshot(directory):
    return {str(p.relative_to(directory)): digest(p) for p in directory.rglob("*") if p.is_file()}


def check(args, tmp):
    client = Delivery(tmp / "test-home")
    publisher = Preview(tmp / "sources")
    saves = client.data / USER / "saves"
    shutil.copytree(args.saves, saves)
    original = snapshot(saves)
    require(any(k.endswith("world.json") for k in original), "Supply a real test save")
    first = publisher.publish(1, args.a, {})

    def invoke(source, *action, error=None, cert=None):
        cmd = [sys.executable, "-B", Path(__file__).with_name("uf_launcher.py"),
               "--home", client.home, "--source", str(source), "--root", publisher.root, *action]
        env = dict(os.environ, PYTHONUTF8="1")
        if cert:
            env.update(SSL_CERT_FILE=str(cert), NO_PROXY="localhost,127.0.0.1")
        before = client.pointer.read_bytes() if client.pointer.exists() else None
        result = subprocess.run(cmd, capture_output=True, encoding="utf-8", timeout=100, env=env)
        if error:
            require(result.returncode != 0 and error in result.stderr, result.stderr or "Unexpected success")
            require(before == client.pointer.read_bytes(), "rejected update changed active pointer")
        else:
            require(result.returncode == 0, result.stderr)
        require(snapshot(saves) == original, "save tree changed")
        print("PASS", *action, error or result.stdout.strip()[:110], flush=True)

    invoke(first, "install")
    game_a = client.state()["current"]
    exe = client.versions / game_a["game"] / EXE
    sets = {}
    for name in ("community", "delta"):
        sets[name] = tmp / f"{name}.json"
        pack(Path(__file__).resolve().parents[1] / "docs/creators" / name, exe, sets[name])
    second = publisher.publish(2, args.b, sets)
    target = second / "targets" / GAME
    with target.open("r+b") as f:
        f.write(b"NO")
    invoke(second, "install", error="LengthOrHashMismatchError")
    shutil.copyfile(args.b, target)
    # A real Windows non-delete-sharing handle refuses pointer replacement.
    with client.pointer.open("rb"):
        invoke(second, "install", error="PermissionError")
    require(client.state()["current"] == game_a, "locked commit selected B")
    with https(second, tmp) as (url, cert):
        invoke(url, "install", cert=cert)
        game_b = client.state()["current"]
        require(game_a["game"] != game_b["game"] and game_b["version"] == 2, "no upgrade")
        invoke("", "rollback")
        require(client.state()["current"] == game_a, "failed to restore A")
        invoke(second, "install", error="signed release sequence")
        invoke("", "rollback")
        require(client.state()["current"] == game_b, "failed to restore B")
        invoke(url, "install", "community", cert=cert)
    invoke(second, "install", "delta")
    invoke("", "select", "community@2")
    invoke("", "select", "")
    invoke("", "rollback")
    require(client.state()["current"]["pack"] == client.state()["library"]["community@2"], "wrong pack")
    invoke(first, "install", error="BadVersionNumberError")
    revised = json.loads(sets["delta"].read_bytes())
    revised["modules"]["delta.waterwheel"].update(version=2, work_time_factor=0.7)
    sets["delta"].write_text(json.dumps(revised), encoding="utf-8")
    renewed = publisher.publish(3, args.b, sets)
    invoke(renewed, "install", "delta")
    library = client.state()["library"]
    require(library["delta@2"] != library["delta@3"], "old and new packs share an identity")
    invoke("", "select", "delta@2")
    require(client.state()["current"]["pack"] == library["delta@2"], "old MOD unavailable")
    invoke("", "select", "delta@3")
    bad = json.loads(sets["delta"].read_bytes())
    bad["modules"]["delta.press"]["requires"]["delta.bindery"] = 999
    sets["delta"].write_text(json.dumps(bad), encoding="utf-8")
    broken = tmp / "broken.zip"
    with ZipFile(args.b) as src, ZipFile(broken, "w", ZIP_DEFLATED) as dst:
        for name in src.namelist():
            dst.writestr(name, b"no game" if name.endswith(".pck") else src.read(name))
    rejected = publisher.publish(4, broken, sets)
    invoke(rejected, "install", "delta", error="delta.bindery")
    invoke(rejected, "install", error="未收到游戏主菜单确认")
    client._check(client.state()["current"])
    invoke("", "smoke")
    require(digest(exe) == game_a["files"][EXE], "original executable changed")
    print("Verified save files:", len(original))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("a", "b", "saves"):
        parser.add_argument(field, type=Path)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="uf-delivery-") as tmp:
        check(args, Path(tmp))
