import ctypes
from ctypes import wintypes
import http.client
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time

EXE = Path("dist/XiguangPairing.exe").resolve()
user32 = ctypes.windll.user32
enum_callback = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
user32.EnumWindows.argtypes = [enum_callback, wintypes.LPARAM]
user32.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
user32.PostMessageW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]

def main_window():
    found = []

    @enum_callback
    def inspect(handle, _):
        title = ctypes.create_unicode_buffer(512)
        user32.GetWindowTextW(handle, title, len(title))
        if title.value == "汐光回信 · 电脑配对":
            found.append(handle)
        return True

    user32.EnumWindows(inspect, 0)
    return found[0] if found else None

def cleanup(process):
    if process.poll() is None:
        subprocess.run(
            ["taskkill", "/PID", str(process.pid), "/T", "/F"],
            check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        process.wait(timeout=10)

def health(port, token):
    with_socket = http.client.HTTPConnection("127.0.0.1", port, timeout=0.5)
    try:
        with_socket.request("GET", "/v1/health", headers={"Authorization": "Bearer " + token})
        response = with_socket.getresponse()
        return response.status, json.loads(response.read())
    finally:
        with_socket.close()

gui = subprocess.Popen([str(EXE)])
try:
    for _ in range(120):
        window = main_window()
        if window:
            break
        assert gui.poll() is None, f"GUI exited with {gui.returncode}"
        time.sleep(0.25)
    else:
        raise AssertionError("Packaged Tk window did not appear")
    assert user32.PostMessageW(window, 0x0010, 0, 0)
    assert gui.wait(timeout=20) == 0
finally:
    cleanup(gui)

with tempfile.TemporaryDirectory() as test_root:
    folder = Path(test_root) / "有空格的 项目"
    folder.mkdir()
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        port = reserved.getsockname()[1]
    token = secrets.token_urlsafe(32)
    worker = subprocess.Popen(
        [str(EXE), "--pairing-service", "--project", str(folder), "--host", "127.0.0.1", "--port", str(port)],
        env={**os.environ, "XIGUANG_COMPUTER_TOKEN": token},
    )
    try:
        for _ in range(120):
            assert worker.poll() is None, f"Worker exited with {worker.returncode}"
            try:
                status, response = health(port, token)
            except OSError:
                time.sleep(0.25)
                continue
            assert (status, response.get("service"), response.get("project")) == (200, "xiguang-computer", folder.name)
            break
        else:
            raise AssertionError("Embedded service did not start")
        assert health(port, "invalid")[0] == 401
    finally:
        cleanup(worker)
    with socket.socket() as probe:
        assert probe.connect_ex(("127.0.0.1", port)) != 0
print("Packaged Windows GUI, built-in service, Chinese project path, pairing authentication and shutdown passed.")
