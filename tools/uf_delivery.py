"""Windows preview launcher. Trust, installed versions and player data are separate."""
from contextlib import contextmanager
from hashlib import file_digest, sha256
import json
import ntpath
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit
from zipfile import ZipFile

from tuf.ngclient import Updater
from verify_update_tuf import LocalMetadata, _METADATA_URL, signed_sequence

GAME = "preview/windows-x86_64/game.zip"
EXE = "UnbrokenFrontier.exe"
USER = "Unbroken Frontier Playtest"
GAME_FILES = {EXE, "UnbrokenFrontier.pck", "PLAYTEST.txt",
              "vortarisecs.windows.template_release.x86_64.dll"}
PACK_ID = re.compile(r"[a-z][a-z0-9_]{0,23}")
MOD_ID = re.compile(r"[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def atomic(path, value):
    tmp = path.with_name(".next-" + secrets.token_hex(8))
    try:
        with tmp.open("xb") as out:
            out.write(json.dumps(value, ensure_ascii=False).encode())
            out.flush()
            os.fsync(out.fileno())
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


@contextmanager
def exclusive(home):
    import msvcrt  # Windows launcher only. Publishers can also run on Linux.
    home.mkdir(parents=True, exist_ok=True)
    with (home / "launcher.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError as error:
            raise RuntimeError("游戏或启动器正在运行，请关闭后重试") from error
        yield


def unpack_game(archive, directory):
    with ZipFile(archive) as package:
        require(len(package.infolist()) == len(GAME_FILES)
                and set(package.namelist()) == GAME_FILES, "Windows 包文件清单不匹配")
        require(sum(i.file_size for i in package.infolist()) <= 1024**3, "游戏包展开后过大")
        for name in GAME_FILES:
            with package.open(name) as src, (directory / name).open("xb") as out:
                shutil.copyfileobj(src, out)
    return {n: digest(directory / n) for n in GAME_FILES}


def expand_pack(payload, directory):
    require(isinstance(payload, dict) and payload.keys() == {"profile", "modules"}, "MOD 包结构错误")
    profile, modules = payload["profile"], payload["modules"]
    require(isinstance(profile, dict) and isinstance(modules, dict) and 0 < len(modules) <= 32,
            "MOD 包需包含 1 到 32 个清单")
    require(set(profile) - {"uf.fog_of_war"} == set(modules)
            and all(profile[k] is True for k in modules), "请仅打包组合中启用的 MOD")
    for key, row in modules.items():
        require(MOD_ID.fullmatch(key) and len(key) <= 48 and not key.startswith("uf.")
                and not ntpath.isreserved(key) and isinstance(row, dict) and row.get("id") == key,
                f"非法模块名 {key}")
        target = directory / (key + ".json")
        atomic(target, row)
        require(target.stat().st_size <= 65536, f"清单过大 {key}")
    atomic(directory / "profile.json", profile)


def game_env(data, pack):
    env = dict(os.environ, APPDATA=str(data))
    for key in ("UF_PROBE_NONCE", "UF_DATA_PACK", "UF_PACK_OFFERS", "UF_PACK_SESSION"):
        env.pop(key, None)
    if pack:
        env["UF_DATA_PACK"] = pack
    return env


def probe(exe, pack_dir=None):
    with TemporaryDirectory(prefix="uf-start-") as tmp:
        data = Path(tmp)
        profile = data / USER
        nonce = secrets.token_hex(16)
        if pack_dir:
            shutil.copytree(pack_dir, profile / "uf_packs" / pack_dir.name)
        env = game_env(data, pack_dir.name if pack_dir else "")
        env["UF_PROBE_NONCE"] = nonce
        try:
            child = subprocess.run([exe, "--headless", "--quit-after", "300", "--", "--uf-menu-probe"],
                                   cwd=exe.parent, env=env, timeout=45, creationflags=subprocess.CREATE_NO_WINDOW)
        except subprocess.TimeoutExpired as exc:
            raise ValueError("未收到游戏主菜单确认，启动超时，原版本未变") from exc
        marker = profile / "uf-menu-check.json"
        require(marker.is_file(), f"未收到游戏主菜单确认，退出码 {child.returncode}")
        result = json.loads(marker.read_bytes())
        require(result["nonce"] == nonce and result["ok"] is True and not child.returncode,
                result.get("error") or "启动确认不匹配")
        return result["order"]


class Delivery:
    def __init__(self, home):
        self.home = Path(home).resolve()
        self.pointer = self.home / "active.json"
        self.data = self.home / "player"
        self.packs = self.data / USER / "uf_packs"
        self.versions = self.home / "versions"

    def state(self):
        if not self.pointer.exists():
            return {"current": {}, "previous": {}, "highest": {}, "library": {}}
        return json.loads(self.pointer.read_bytes())

    def connect(self, source, root):
        cache = self.home / "trust"
        cache.mkdir(exist_ok=True)
        anchor = cache / "anchor.json"
        if not anchor.exists():
            require(root is not None, "首次检查需指定独立的内测公钥文件")
            require(not self.pointer.exists() and not any(cache.iterdir()), "可信根丢失，请恢复原信任目录")
            with anchor.open("xb") as file:
                file.write(root.read_bytes())
        elif root:
            require(anchor.read_bytes() == root.read_bytes(), "禁止替换已固定的根")
        self.local = None
        require(source, "请选择更新源")
        if source.startswith("https://"):
            url = urlsplit(source)
            require(url.hostname and not url.username and not url.query and not url.fragment, "更新源地址无效")
            base = source.rstrip("/") + "/"
            self.client = Updater(str(cache), base + "metadata/", target_base_url=base + "targets/",
                                  bootstrap=anchor.read_bytes())
        else:
            require("://" not in source, "更新源必须为 HTTPS 或本地目录")
            self.local = Path(source).resolve(strict=True)
            self.client = Updater(str(cache), _METADATA_URL, bootstrap=anchor.read_bytes(),
                                  fetcher=LocalMetadata(self.local / "metadata"))
        self.client.refresh()
        game = self.client.get_targetinfo(GAME)
        require(game is not None, "缺少 Windows 预览版本")
        signed_sequence(game, "preview", "windows-x86_64", 0)
        self.offers = {"game": game}
        require(isinstance(game.custom["packs"], list) and len(game.custom["packs"]) <= 32, "目录过大")
        for name in game.custom["packs"]:
            require(PACK_ID.fullmatch(name) and name != "game", "组合名无效")
            info = self.client.get_targetinfo(f"preview/mods/{name}.json")
            require(info is not None, "缺少组合 " + name)
            signed_sequence(info, "preview", "data", 0)
            self.offers[name] = info
        offers = {k: dict(t.custom, bytes=t.length, sha256=t.hashes["sha256"])
                  for k, t in self.offers.items()}
        atomic(self.home / "catalog.json", offers)
        return offers

    def _download(self, target, dest):
        if self.local:
            src = self.local / "targets" / target.path
            require(src.stat().st_size == target.length, "下载长度错误")
            shutil.copyfile(src, dest)
        else:
            self.client.download_target(target, str(dest))
        with dest.open("rb") as stream:
            target.verify_length_and_hashes(stream)

    def _check(self, active):
        key = active["game"]
        require(re.fullmatch("[0-9a-f]{64}", key), "无效安装记录")
        folder = self.versions / key
        require({p.name for p in folder.iterdir()} == GAME_FILES, "游戏文件缺失或多余")
        for name in GAME_FILES:
            require(digest(folder / name) == active["files"][name], "游戏文件损坏 " + name)
        pack = active.get("pack")
        if pack:
            require(re.fullmatch("[0-9a-f]{64}", pack), "无效 MOD 记录")
            require(pack_digest(self.packs / pack) == pack, "MOD 组合损坏")
        return folder / EXE

    def _activate(self, state, active):
        exe = self._check(active)
        order = probe(exe, self.packs / active["pack"] if active.get("pack") else None)
        state["previous"], state["current"] = state["current"], active
        atomic(self.pointer, state)
        return order

    def install(self, name):
        state = self.state()
        target = self.offers[name]
        game = name == "game"
        seq = signed_sequence(target, "preview", "windows-x86_64" if game else "data",
                              state["highest"].get(name, 0))
        active = state["current"].copy()
        require(game or active, "请先安装游戏")
        require(target.length <= (512 * 1024**2 if game else 3 * 1024**2), "更新包过大")
        with TemporaryDirectory(dir=self.home) as tmp:
            artifact = Path(tmp) / "download"
            self._download(target, artifact)
            stage = Path(tmp) / "payload"
            stage.mkdir()
            if game:
                files = unpack_game(artifact, stage)
                key = digest(artifact)
                active.update(game=key, files=files, version=seq)
                destination = self.versions / key
            else:
                payload = json.loads(artifact.read_bytes())
                expand_pack(payload, stage)
                key = pack_digest(stage)
                active.update(pack=key)
                state["library"][f"{name}@{seq}"] = key
                destination = self.packs / key
            destination.parent.mkdir(exist_ok=True, parents=True)
            if not destination.exists():
                stage.rename(destination)
            state["highest"][name] = seq
            return self._activate(state, active)

    def select(self, label):
        state = self.state()
        require(state["current"], "未安装游戏")
        return self._activate(state, dict(state["current"], pack=state["library"][label] if label else ""))

    def rollback(self):
        state = self.state()
        require(state["previous"], "没有上一个可用版本")
        return self._activate(state, state["previous"])

    def play(self, source, root, smoke=False):
        # An offline launch never waits for the network. Cached offers are
        # display-only. Reauthenticate the exact selection after game exit.
        state = self.state()
        active = state["current"]
        require(active, "请先安装游戏")
        exe = self._check(active)
        self.data.mkdir(exist_ok=True)
        catalog = self.home / "catalog.json"
        offers = json.loads(catalog.read_bytes()) if source and catalog.exists() else {}
        labels = {k: f"{k} v{v['release_sequence']} ({v['bytes']} B)" for k, v in offers.items()
                  if k != "game" and v["release_sequence"] > state["highest"].get(k, 0)}
        env = game_env(self.data, active.get("pack"))
        nonce = secrets.token_hex(16)
        if labels:
            env.update(UF_PACK_OFFERS=json.dumps(labels), UF_PACK_SESSION=nonce)
        args = [exe]
        if smoke:
            args.extend(["--windowed", "--resolution", "1280x720", "--quit-after", "180"])
        result = subprocess.run(args, cwd=exe.parent, env=env)
        request = self.data / USER / "uf-request.json"
        if result.returncode or not labels or not request.exists():
            return result.returncode
        choice = json.loads(request.read_bytes())
        if choice.get("nonce") != nonce:
            return 0
        name = choice["name"]
        require(name in labels, "没有此下载选项")
        fresh = self.connect(source, root)
        require(fresh.get(name) == offers[name], "组合版本已变化，请重新选择")
        self.install(name)
        return self.play(source, root, smoke)


def pack_digest(folder):
    return sha256(json.dumps({p.name: digest(p) for p in folder.iterdir()},
                            sort_keys=True).encode()).hexdigest()
