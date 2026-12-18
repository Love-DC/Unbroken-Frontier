"""Creator packer and disposable preview publisher. No production signing keys."""
import argparse
from datetime import datetime, UTC, timedelta
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from securesystemslib.signer import CryptoSigner
from tuf.api.metadata import Metadata, MetaFile, Root, Snapshot, TargetFile, Targets, Timestamp

from uf_delivery import GAME, PACK_ID, atomic, expand_pack, pack_digest, probe, require


def pack(source, exe, destination):
    profile = json.loads((source / "profile.json").read_bytes())
    modules = {}
    for path in source.glob("*.json"):
        if path.name != "profile.json":
            require(not path.is_symlink() and path.stat().st_size <= 65536, path.name)
            modules[path.stem] = json.loads(path.read_bytes())
    payload = {"profile": profile, "modules": modules}
    with TemporaryDirectory() as tmp:
        stage = Path(tmp) / "stage"
        stage.mkdir()
        expand_pack(payload, stage)
        folder = stage.rename(stage.parent / pack_digest(stage))
        order = probe(exe.resolve(), folder)
        require(not destination.exists(), "输出文件已存在")
        atomic(destination, payload)
        print(destination, order)


class Preview:
    def __init__(self, directory):
        directory.mkdir()
        self.base = directory
        self.expiry = datetime.now(UTC) + timedelta(days=7)
        self.keys = {r: CryptoSigner.generate_ed25519()
                     for r in ("root", "timestamp", "snapshot", "targets")}
        root = Root(expires=self.expiry, consistent_snapshot=True)
        for role, signer in self.keys.items():
            root.add_key(signer.public_key, role)
        self.root = directory / "preview-root.json"
        self.root.write_bytes(self.encode(root))

    def encode(self, obj):
        meta = Metadata(obj)
        meta.sign(self.keys[obj.type])
        return meta.to_bytes()

    def publish(self, version, game, packs):
        repo = self.base / str(version)
        metadata = repo / "metadata"
        metadata.mkdir(parents=True)
        targets = {}

        def add(path, platform, src, **extra):
            dest = repo / "targets" / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, dest)
            info = TargetFile.from_file(path, str(dest), ["sha256"])
            info.unrecognized_fields["custom"] = dict(
                schema=1, platform=platform, channel="preview", release_sequence=version,
                published=datetime.now(UTC).isoformat(), **extra)
            targets[path] = info
            # Consistent snapshot naming for the upstream HTTPS downloader.
            dest.with_name(info.hashes["sha256"] + "." + dest.name).hardlink_to(dest)

        add(GAME, "windows-x86_64", game, packs=sorted(packs), title=f"Windows Preview {version}")
        for name, src in packs.items():
            require(PACK_ID.fullmatch(name) and name != "game", "非法组合名")
            add(f"preview/mods/{name}.json", "data", src, title=name)
        common = dict(version=version, expires=self.expiry)
        data = self.encode(Targets(**common, targets=targets))
        (metadata / f"{version}.targets.json").write_bytes(data)
        snapshot = self.encode(Snapshot(**common, meta={
            "targets.json": MetaFile.from_data(version, data, ["sha256"])}))
        (metadata / f"{version}.snapshot.json").write_bytes(snapshot)
        timestamp = Timestamp(**common, snapshot_meta=MetaFile.from_data(version, snapshot, ["sha256"]))
        (metadata / "timestamp.json").write_bytes(self.encode(timestamp))
        return repo


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(required=True, dest="action")
    build = actions.add_parser("pack")
    for arg in ("folder", "exe", "output"):
        build.add_argument(arg, type=Path)
    publish = actions.add_parser("publish")
    publish.add_argument("directory", type=Path)
    publish.add_argument("games", type=Path, nargs="+")
    publish.add_argument("--pack", type=Path, action="append", default=[])
    args = parser.parse_args()
    if args.action == "pack":
        pack(args.folder, args.exe, args.output)
    else:
        publisher = Preview(args.directory)
        for i, game in enumerate(args.games, 1):
            print(publisher.publish(i, game, {p.stem: p for p in args.pack}))
