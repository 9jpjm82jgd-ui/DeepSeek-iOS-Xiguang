"""汐光回信电脑插件。Python 3.10+，使用标准库。"""
import argparse
import hmac
import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BODY = 256 * 1024
MAX_TEXT = 128 * 1024
MAX_OUTPUT = 1024 * 1024
command_lock = threading.Lock()


def project_path(root, value="."):
    if not isinstance(value, str):
        raise ValueError("路径必须是文本。")
    path = (root / value).resolve()
    if not path.is_relative_to(root):
        raise ValueError("文件路径超出配置的项目目录。")
    return path


def stop_process(process):
    if process.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(
            ["taskkill", "/PID", str(process.pid), "/T", "/F"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10,
        )
    else:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    try:
        process.kill()
    except ProcessLookupError:
        pass
    process.wait(timeout=10)


def run_command(root, arguments):
    argv = arguments.get("argv")
    timeout = arguments.get("timeout", 60)
    if not isinstance(argv, list) or not argv or not all(isinstance(x, str) and "\0" not in x for x in argv):
        raise ValueError("argv 必须是非空的程序与参数数组。")
    if not isinstance(timeout, int) or isinstance(timeout, bool) or not 1 <= timeout <= 60:
        raise ValueError("timeout 应为 1 到 60 秒。")
    cwd = project_path(root, arguments.get("path", "."))
    if not cwd.is_dir():
        raise ValueError("命令工作目录不存在。")
    if not command_lock.acquire(blocking=False):
        raise ValueError("已有命令运行，请等待后重试。")
    process = None
    try:
        with tempfile.TemporaryFile() as output:
            environment = os.environ.copy()
            environment.pop("XIGUANG_COMPUTER_TOKEN", None)
            environment["PYTHONIOENCODING"] = "utf-8"
            process = subprocess.Popen(
                argv, cwd=cwd, env=environment, stdin=subprocess.DEVNULL,
                stdout=output, stderr=subprocess.STDOUT, shell=False,
                start_new_session=os.name != "nt",
                creationflags=subprocess.CREATE_NEW_PROCESS_GROUP if os.name == "nt" else 0,
            )
            deadline = time.monotonic() + timeout
            timed_out = False
            output_limit = False
            while process.poll() is None:
                timed_out = time.monotonic() >= deadline
                output_limit = os.fstat(output.fileno()).st_size > MAX_OUTPUT
                if timed_out or output_limit:
                    stop_process(process)
                    break
                time.sleep(0.1)
            output.seek(0)
            data = output.read(12_000)
            return {
                "exit_code": process.returncode,
                "timed_out": timed_out,
                "output_limit": output_limit,
                "output": data.decode("utf-8", errors="replace"),
                "truncated": os.fstat(output.fileno()).st_size > len(data),
            }
    finally:
        if process is not None and process.poll() is None:
            stop_process(process)
        command_lock.release()


def execute(root, arguments):
    operation = arguments.get("operation")
    if operation == "run":
        return run_command(root, arguments)
    if not command_lock.acquire(blocking=False):
        raise ValueError("电脑操作正在运行，请等待完成后重试。")
    try:
        return file_operation(root, arguments)
    finally:
        command_lock.release()


def file_operation(root, arguments):
    operation = arguments.get("operation")
    path = project_path(root, arguments.get("path", "."))
    if operation == "list_files":
        if not path.is_dir():
            raise ValueError("目录不存在。")
        items = []
        for folder, directories, files in os.walk(path, followlinks=False):
            directories[:] = [name for name in directories if name not in {".git", ".venv", "node_modules", "__pycache__"}]
            for name in sorted(files):
                item = Path(folder) / name
                if not item.is_symlink():
                    items.append(str(item.relative_to(root)))
                if len(items) >= 500:
                    return {"files": items, "truncated": True}
        return {"files": items, "truncated": False}
    if operation == "read_file":
        with path.open("rb") as handle:
            data = handle.read(MAX_TEXT + 1)
        if len(data) > MAX_TEXT:
            raise ValueError("文件超过 128 KiB，请拆分文件后读取。")
        return {"content": data.decode("utf-8-sig")}
    if operation == "write_file":
        content = arguments.get("content")
        if not isinstance(content, str) or len(content.encode("utf-8")) > MAX_TEXT:
            raise ValueError("文件正文必须为 128 KiB 以内的 UTF-8 文本。")
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary = None
        try:
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as handle:
                temporary = Path(handle.name)
                handle.write(content.encode("utf-8"))
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary, path)
        finally:
            if temporary is not None:
                temporary.unlink(missing_ok=True)
        return {"written": str(path.relative_to(root)), "bytes": len(content.encode("utf-8"))}
    raise ValueError("不支持的工具操作。")


class Server(ThreadingHTTPServer):
    daemon_threads = True


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, body):
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def authorized(self):
        expected = "Bearer " + self.server.token
        supplied = self.headers.get("Authorization", "")
        if not hmac.compare_digest(supplied.encode(), expected.encode()):
            self.reply(401, {"error": "连接密钥不正确。"})
            return False
        return True

    def do_GET(self):
        if not self.authorized():
            return
        if self.path == "/v1/health":
            self.reply(200, {"service": "xiguang-computer", "version": 1, "project": self.server.root.name})
        else:
            self.reply(404, {"error": "接口不存在。"})

    def do_POST(self):
        if not self.authorized():
            return
        if self.path != "/v1/tools":
            self.reply(404, {"error": "接口不存在。"})
            return
        self.connection.settimeout(15)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= MAX_BODY:
                self.reply(413, {"error": "请求体大小不合适。"})
                return
            body = self.rfile.read(size)
            if len(body) != size:
                raise ValueError("请求未完整接收。")
            arguments = json.loads(body)
            if not isinstance(arguments, dict):
                raise ValueError("工具参数应为对象。")
            result = execute(self.server.root, arguments)
            print("已执行", arguments.get("operation"), flush=True)
            self.reply(200, result)
        except (ValueError, OSError, UnicodeError, subprocess.SubprocessError) as error:
            self.reply(200, {"error": str(error)})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", required=True, type=Path, help="允许 AI 处理的项目目录")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    options = parser.parse_args()
    root = options.project.resolve()
    if not root.is_dir():
        parser.error("项目目录不存在。")
    token = os.environ.get("XIGUANG_COMPUTER_TOKEN") or secrets.token_urlsafe(32)
    if len(token) < 24 or any(x.isspace() for x in token):
        parser.error("连接密钥至少 24 个字符，且不能包含空白。")
    server = Server((options.host, options.port), Handler)
    server.root = root
    server.token = token
    print("项目目录", root)
    print("端口", options.port)
    print("连接密钥", token)
    print("在手机工作模式的插件设置中填写电脑地址和密钥。Ctrl+C 停止服务。")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
