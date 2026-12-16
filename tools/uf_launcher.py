"""Standalone Windows test-channel interface. No production install mode."""
import argparse
import json
import os
from pathlib import Path
import sys
from concurrent.futures import ThreadPoolExecutor
import tkinter as tk
from tkinter import filedialog, ttk

from uf_delivery import Delivery, exclusive, require


def run(client, root, source, action, item):
    with exclusive(client.home):
        if action in ("play", "smoke"):
            return client.play(source, root, action == "smoke")
        if action == "status":
            return client.state()
        if action == "rollback":
            return client.rollback()
        if action == "select":
            return client.select(item)
        offers = client.connect(source, root)
        if action == "check":
            return offers
        return client.install(item)


def window(client, root, source):
    app = tk.Tk()
    app.title("Unbroken Frontier · Windows 内测")
    app.geometry("720x475")
    app.minsize(650, 440)
    frame = ttk.Frame(app, padding=18)
    frame.pack(fill="both", expand=True)
    title = tk.StringVar()
    status = tk.StringVar(value="可离线启动已安装版本。首次使用请选择测试源。")
    url = tk.StringVar(value=source)
    actions = []
    offers = []
    executor = ThreadPoolExecutor(max_workers=1)

    def refresh():
        state = client.state()
        active = state["current"]
        label = next((k for k, v in state["library"].items() if v == active.get("pack")), "原版")
        version = active.get("version", "未安装")
        title.set(f"Unbroken Frontier    ·    {version}    /    {label}")
        local["values"] = ["原版", *state["library"]]
        local.set(label)

    def execute(action, item=""):
        for control in actions:
            control.state(["disabled"])
        status.set("游戏运行中，退出后可以切换版本。" if action == "play" else "正在校验，请稍候…")
        if action == "check":
            offers.clear()
            listing.delete(0, "end")
        future = executor.submit(run, client, root, url.get().strip(), action, item)

        def finish():
            if not future.done():
                app.after(150, finish)
                return
            try:
                result = future.result()
                if action == "check":
                    for key, info in result.items():
                        offers.append(key)
                        kind = "游戏" if key == "game" else "MOD"
                        listing.insert("end", f"  {kind}    {info['title']}    ·    v{info['release_sequence']}    ·    {info['bytes']/1024:,.1f} KB")
                    listing.selection_set(0)
                    status.set("已验证签名。选择游戏或 MOD 组合后安装。")
                elif action == "play":
                    status.set("游戏已退出" if result == 0 else f"游戏退出码 {result}，可尝试回滚。")
                else:
                    status.set("启动检查通过    " + " → ".join(result))
                refresh()
            except Exception as error:
                status.set("操作失败    " + str(error))
            finally:
                for control in actions:
                    control.state(["!disabled"])
        finish()

    def button(parent, text, command):
        control = ttk.Button(parent, text=text, command=command)
        control.pack(side="left", padx=(0, 8))
        actions.append(control)

    def row():
        container = ttk.Frame(frame)
        container.pack(fill="x", pady=5)
        return container

    def choose():
        folder = filedialog.askdirectory()
        if folder:
            url.set(folder)
            execute("check")

    def install():
        if listing.curselection():
            execute("install", offers[listing.curselection()[0]])
        else:
            status.set("请先检查更新并选择一项。")

    ttk.Label(frame, textvariable=title, font=("Segoe UI", 15)).pack(anchor="w", pady=5)
    first = row()
    button(first, "启动游戏", lambda: execute("play"))
    button(first, "回到上次配置", lambda: execute("rollback"))
    local = ttk.Combobox(first, state="readonly")
    local.pack(side="left", padx=5)
    button(first, "切换组合", lambda: execute("select", "" if local.get() == "原版" else local.get()))
    ttk.Separator(frame).pack(fill="x", pady=10)
    ttk.Label(frame, text="已签名的内测源    ·    HTTPS 地址或本地目录").pack(anchor="w")
    line = row()
    ttk.Entry(line, textvariable=url).pack(side="left", expand=True, fill="x", padx=(0, 8))
    button(line, "浏览", choose)
    button(line, "检查更新", lambda: execute("check"))
    listing = tk.Listbox(frame, font=("Segoe UI", 11), exportselection=False, height=6)
    listing.pack(fill="both", expand=True, pady=6)
    button(row(), "安装或更新所选项", install)
    ttk.Label(frame, textvariable=status, wraplength=600).pack(anchor="w", pady=6)
    refresh()
    app.mainloop()
    executor.shutdown()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--home", type=Path, default=Path(os.environ["LOCALAPPDATA"]) / "UF-Preview")
    parser.add_argument("--source", default="")
    parser.add_argument("--root", type=Path)
    parser.add_argument("action", nargs="?", default="gui",
                        choices=["gui", "check", "status", "install", "play", "smoke", "select", "rollback"])
    parser.add_argument("item", nargs="?", default="game")
    args = parser.parse_args()
    if getattr(sys, "frozen", False):
        require(args.root is None, "封装版只使用内置内测根")
        args.root = Path(__file__).with_name("preview-root.json")
        bundled = Path(sys.executable).parent / "feed"
        if not args.source and bundled.is_dir():
            args.source = str(bundled)
    client = Delivery(args.home)
    if args.action == "gui":
        window(client, args.root, args.source)
        return 0
    result = run(client, args.root, args.source, args.action, args.item)
    if args.action in ("play", "smoke"):
        return result
    if sys.stdout:
        print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
