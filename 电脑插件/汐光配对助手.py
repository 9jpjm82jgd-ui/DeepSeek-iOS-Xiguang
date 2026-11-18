"""汐光回信 Windows 配对助手。把本文件放在电脑服务.py 旁边运行。"""

import http.client
import ipaddress
import json
import os
from pathlib import Path
import queue
import runpy
import secrets
import socket
import subprocess
import sys
import threading
import time
import tkinter as tk
from tkinter import filedialog, ttk


SERVICE = Path(__file__).resolve().with_name("电脑服务.py")
DEFAULT_PORT = 8765
TOKEN_VARIABLE = "XIGUANG_COMPUTER_TOKEN"
SERVICE_MODE = "--pairing-service"


def local_ipv4_addresses():
    addresses = []
    # UDP connect chooses a route locally. It sends no datagrams.
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        try:
            probe.connect(("192.0.2.1", 9))
            addresses.append(probe.getsockname()[0])
        except OSError:
            pass
    try:
        addresses.extend(
            item[4][0] for item in socket.getaddrinfo(
                socket.gethostname(), None, socket.AF_INET, socket.SOCK_STREAM
            )
        )
    except OSError:
        pass
    return list(dict.fromkeys(
        address for address in addresses
        if not ipaddress.IPv4Address(address).is_loopback
        and not ipaddress.IPv4Address(address).is_unspecified
        and not ipaddress.IPv4Address(address).is_link_local
    ))


def start_service(service, folder, address, port, token):
    environment = os.environ.copy()
    environment[TOKEN_VARIABLE] = token
    python = Path(sys.executable)
    if python.name.lower() == "pythonw.exe" and python.with_name("python.exe").is_file():
        python = python.with_name("python.exe")
    entry = SERVICE_MODE if getattr(sys, "frozen", False) else str(service)
    return subprocess.Popen(
        [str(python), entry, "--project", str(folder), "--host", address, "--port", str(port)],
        env=environment,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
    )


def wait_for_service(process, address, port, token):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        if process.poll() is not None:
            return "服务启动失败。请确认端口未被占用，所选 IPv4 仍有效。"
        connection = http.client.HTTPConnection(address, port, timeout=0.4)
        try:
            connection.request("GET", "/v1/health", headers={"Authorization": "Bearer " + token})
            response = connection.getresponse()
            if response.status == 200:
                result = json.loads(response.read(4096))
                if isinstance(result, dict) and result.get("service") == "xiguang-computer" and result.get("version") == 1:
                    return None
        except (OSError, http.client.HTTPException, ValueError):
            pass
        finally:
            connection.close()
        time.sleep(0.15)
    return "未收到电脑服务的启动响应。请检查端口和电脑服务版本。"


class PairingWindow:
    def __init__(self, window):
        self.window = window
        self.window.title("汐光回信 · 电脑配对")
        self.window.minsize(540, 315)
        self.window.protocol("WM_DELETE_WINDOW", self.close)
        self.process = None
        self.qr_window = None
        self.results = queue.Queue()
        self.folder = tk.StringVar()
        self.address = tk.StringVar()
        self.port = tk.StringVar(value=str(DEFAULT_PORT))
        self.url = tk.StringVar()
        self.code = tk.StringVar()
        self.status = tk.StringVar(value="选择要交给汐光回信的项目文件夹。")
        self.address.trace_add("write", self.refresh_url)
        self.port.trace_add("write", self.refresh_url)

        panel = ttk.Frame(window, padding=22)
        panel.grid(sticky="nsew")
        window.columnconfigure(0, weight=1)
        window.rowconfigure(0, weight=1)
        panel.columnconfigure(1, weight=1)

        ttk.Label(panel, text="汐光回信 · 电脑配对", font=("Microsoft YaHei UI", 16, "bold")).grid(
            row=0, column=0, columnspan=3, sticky="w", pady=(0, 14)
        )
        ttk.Label(panel, text="项目文件夹").grid(row=1, column=0, sticky="w", padx=(0, 12))
        ttk.Entry(panel, textvariable=self.folder, state="readonly").grid(row=1, column=1, sticky="ew", padx=(0, 8))
        self.choose_button = ttk.Button(panel, text="选择文件夹", command=self.choose_folder)
        self.choose_button.grid(row=1, column=2, sticky="ew")

        ttk.Label(panel, text="IPv4 地址").grid(row=2, column=0, sticky="w", pady=8)
        self.address_box = ttk.Combobox(panel, textvariable=self.address, state="readonly")
        self.address_box.grid(row=2, column=1, sticky="ew", padx=(0, 8))
        self.refresh_button = ttk.Button(panel, text="刷新地址", command=self.refresh_addresses)
        self.refresh_button.grid(row=2, column=2, sticky="ew")

        ttk.Label(panel, text="端口").grid(row=3, column=0, sticky="w")
        self.port_entry = ttk.Entry(panel, textvariable=self.port, width=10)
        self.port_entry.grid(row=3, column=1, sticky="w")

        self.copy_buttons = []
        for row, label, variable in ((4, "手机服务地址", self.url), (5, "校验码", self.code)):
            ttk.Label(panel, text=label).grid(row=row, column=0, sticky="w", pady=6, padx=(0, 12))
            ttk.Entry(panel, textvariable=variable, state="readonly").grid(
                row=row, column=1, sticky="ew", padx=(0, 8)
            )
            button = ttk.Button(panel, text="复制", command=lambda value=variable: self.copy(value), state="disabled")
            button.grid(row=row, column=2, sticky="ew")
            self.copy_buttons.append(button)

        self.qr_button = ttk.Button(panel, text="显示二维码", command=self.show_qr, state="disabled")
        self.qr_button.grid(row=6, column=0, sticky="w", padx=(0, 8), pady=(8, 0))
        self.start_button = ttk.Button(panel, text="启动配对", command=self.start)
        self.start_button.grid(row=6, column=1, sticky="w", pady=(8, 0))
        self.stop_button = ttk.Button(panel, text="停止服务", command=self.stop, state="disabled")
        self.stop_button.grid(row=6, column=2, sticky="ew", pady=(8, 0))
        ttk.Label(panel, textvariable=self.status, wraplength=480).grid(
            row=7, column=0, columnspan=3, sticky="w", pady=(10, 0)
        )
        self.refresh_addresses()
        self.window.after(120, self.check_status)

    def refresh_addresses(self):
        candidates = local_ipv4_addresses()
        self.address_box.configure(values=candidates)
        if self.address.get() not in candidates:
            self.address.set(candidates[0] if candidates else "")
        if not candidates:
            self.status.set("未找到可用的 IPv4 地址。接入家庭网络后点击「刷新地址」。")
        elif not self.folder.get():
            self.status.set("选择要交给汐光回信的项目文件夹。")
        else:
            self.status.set("地址已刷新，可以启动配对。")

    def refresh_url(self, *_):
        address = self.address.get()
        port = self.port.get().strip()
        self.url.set(f"http://{address}:{port}" if address and port else "")

    def choose_folder(self):
        folder = filedialog.askdirectory(parent=self.window, title="选择项目文件夹", mustexist=True)
        if folder:
            self.folder.set(folder)
            self.status.set("已选文件夹，可以启动配对。")

    def set_running(self, running):
        editable = "disabled" if running else "normal"
        for control in (self.choose_button, self.refresh_button, self.port_entry, self.start_button):
            control.configure(state=editable)
        self.address_box.configure(state="disabled" if running else "readonly")
        self.stop_button.configure(state="normal" if running else "disabled")
        if not running:
            self.qr_button.configure(state="disabled")
            if self.qr_window is not None and self.qr_window.winfo_exists():
                self.qr_window.destroy()
            self.qr_window = None
            self.code.set("")
            for button in self.copy_buttons:
                button.configure(state="disabled")

    def start(self):
        if not SERVICE.is_file():
            self.status.set("请把配对助手和「电脑服务.py」放在同一个文件夹。")
            return
        if not self.folder.get() or not Path(self.folder.get()).is_dir():
            self.status.set("请先选择一个存在的项目文件夹。")
            return
        if not self.address.get():
            self.status.set("请先连接网络并刷新 IPv4 地址。")
            return
        try:
            port = int(self.port.get())
            if not 1 <= port <= 65535:
                raise ValueError
        except ValueError:
            self.status.set("端口请输入 1–65535 之间的整数。")
            return
        self.port.set(str(port))
        token = secrets.token_urlsafe(32)
        address = self.address.get()
        try:
            process = start_service(SERVICE, self.folder.get(), address, port, token)
        except OSError as error:
            self.status.set(f"无法启动电脑服务。{error}")
            return
        self.process = process
        self.set_running(True)
        self.status.set("正在启动并检查电脑服务…")

        def check():
            self.results.put((process, token, wait_for_service(process, address, port, token)))

        threading.Thread(target=check, daemon=True).start()

    def check_status(self):
        while not self.results.empty():
            process, token, error = self.results.get_nowait()
            if process is self.process:
                if error:
                    self.stop(error)
                elif process.poll() is None:
                    self.code.set(token)
                    for button in self.copy_buttons:
                        button.configure(state="normal")
                    self.qr_button.configure(state="normal")
                    self.status.set("服务已启动。手机可扫码配对，也可手动输入地址和校验码。")
        if self.process is not None and self.process.poll() is not None:
            self.stop("电脑服务已退出。")
        self.window.after(120, self.check_status)

    def show_qr(self):
        if not self.code.get():
            return
        if self.qr_window is not None and self.qr_window.winfo_exists():
            self.qr_window.lift()
            return
        try:
            import qrcode
        except ImportError:
            self.status.set("未安装 qrcode，可手动填写地址和校验码。")
            return

        payload = json.dumps({
            "format": "xiguang-pair-v1", "address": self.url.get(), "token": self.code.get(),
        }, separators=(",", ":"))
        qr = qrcode.QRCode(border=4)
        qr.add_data(payload)
        matrix = qr.get_matrix()
        scale = 6
        size = len(matrix) * scale
        dialog = tk.Toplevel(self.window)
        dialog.title("用汐光回信扫码配对")
        dialog.transient(self.window)
        dialog.resizable(False, False)
        ttk.Label(dialog, text="手机打开「工作插件」，点「扫码配对」。").pack(padx=12, pady=(12, 0))
        canvas = tk.Canvas(dialog, width=size, height=size, background="white", highlightthickness=0)
        canvas.pack(padx=12, pady=12)
        for row, values in enumerate(matrix):
            for column, dark in enumerate(values):
                if dark:
                    x, y = column * scale, row * scale
                    canvas.create_rectangle(x, y, x + scale, y + scale, fill="black", width=0)
        self.qr_window = dialog

    def copy(self, variable):
        if variable.get():
            self.window.clipboard_clear()
            self.window.clipboard_append(variable.get())
            self.status.set("已复制。")

    def stop(self, status="电脑服务已停止。"):
        process = self.process
        if process is not None and process.poll() is None:
            try:
                process.terminate()
                process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=1)
            except OSError as error:
                if process.poll() is None:
                    self.status.set(f"无法停止电脑服务。{error}")
                    return False
        self.process = None
        self.set_running(False)
        self.status.set(status)
        return True

    def close(self):
        if self.stop():
            self.window.destroy()


if __name__ == "__main__":
    if getattr(sys, "frozen", False) and sys.argv[1:2] == [SERVICE_MODE]:
        sys.argv = [str(SERVICE), *sys.argv[2:]]
        with open(os.devnull, "w", encoding="utf-8") as output:
            sys.stdout = sys.stderr = output
            runpy.run_path(str(SERVICE), run_name="__main__")
    else:
        root = tk.Tk()
        PairingWindow(root)
        root.mainloop()
