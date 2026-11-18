"""汐光回信电脑插件。Python 3.10+，使用标准库。"""
import argparse
import difflib
import hashlib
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
from uuid import UUID
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BODY = 256 * 1024
MAX_TEXT = 128 * 1024
MAX_OUTPUT = 1024 * 1024
command_lock = threading.RLock()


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


def run_command(root, arguments, report=None):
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
        with tempfile.TemporaryDirectory() as temporary:
            log = Path(temporary) / "output.log"
            with log.open("wb") as output:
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
            next_report = time.monotonic()
            timed_out = False
            output_limit = False
            while process.poll() is None:
                timed_out = time.monotonic() >= deadline
                output_limit = log.stat().st_size > MAX_OUTPUT
                if timed_out or output_limit:
                    stop_process(process)
                    break
                if report and time.monotonic() >= next_report:
                    report(read_log(log, tail=True))
                    next_report = time.monotonic() + 0.75
                time.sleep(0.1)
            data = read_log(log, tail=False)
            if report:
                report(read_log(log, tail=True))
            return {
                "exit_code": process.returncode,
                "timed_out": timed_out,
                "output_limit": output_limit,
                "output": data,
                "truncated": log.stat().st_size > 12_000,
            }
    finally:
        if process is not None and process.poll() is None:
            stop_process(process)
        command_lock.release()


def read_log(path, tail):
    with path.open("rb") as stream:
        if tail:
            stream.seek(max(0, path.stat().st_size - 12_000))
        return stream.read(12_000).decode("utf-8", errors="replace")


def execute(root, arguments, report=None):
    operation = arguments.get("operation")
    if operation == "run":
        return run_command(root, arguments, report)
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


SOURCE_SUFFIXES = {
    ".py", ".js", ".jsx", ".ts", ".tsx", ".swift", ".go", ".rs", ".java", ".kt",
    ".c", ".cpp", ".h", ".hpp", ".cs", ".html", ".css", ".vue", ".json", ".toml",
    ".yaml", ".yml", ".md", ".txt", ".sql", ".sh", ".ps1",
}
IGNORED_DIRS = {".git", ".venv", "venv", "node_modules", "__pycache__", "build", "dist", ".xiguang"}
MAX_CHANGES = 80


def read_text(path):
    if not path.exists():
        return None
    with path.open("rb") as stream:
        data = stream.read(MAX_TEXT + 1)
    if len(data) > MAX_TEXT or b"\0" in data:
        raise ValueError("文件超过预览范围。")
    return data.decode("utf-8")


def replace_text(path, content):
    if content is None:
        path.unlink()
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temporary = Path(stream.name)
        stream.write(content.encode("utf-8"))
    try:
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


class TaskJournal:
    def __init__(self, root, directory=None):
        self.root = root
        key = hashlib.sha256(os.fsencode(root)).hexdigest()[:20]
        self.directory = directory or Path(os.environ.get("LOCALAPPDATA") or Path.home()) / ".xiguang" / "tasks" / key
        self.directory.mkdir(parents=True, exist_ok=True)
        self.lock = threading.RLock()
        # A running step from a previous service process is no longer observable.
        for item in self.list():
            if item["status"] in {"waiting", "running"}:
                task = self.load(item["id"])
                task["status"] = "interrupted"
                for step in task["steps"]:
                    if step["finished"] is None:
                        step["finished"] = time.time()
                        task["limited"] = True
                self.save(task)

    def path(self, task_id):
        return self.directory / (str(UUID(task_id)) + ".json")

    def save(self, task):
        task["updated"] = time.time()
        replace_text(self.path(task["id"]), json.dumps(task, ensure_ascii=False))

    def load(self, task_id):
        return json.loads(self.path(task_id).read_text(encoding="utf-8"))

    @staticmethod
    def summary(task):
        return {field: task[field] for field in ("id", "status", "updated", "started")}

    def list(self):
        result = []
        for path in sorted(self.directory.glob("*.json"), key=lambda entry: entry.stat().st_mtime, reverse=True)[:40]:
            try:
                result.append(self.summary(self.load(path.stem)))
            except (OSError, ValueError, KeyError):
                continue
        return result

    def create(self, task_id):
        with self.lock:
            if not self.path(task_id).exists():
                self.save({"id": task_id, "status": "waiting", "started": time.time(),
                           "steps": [], "changes": [], "limited": False})
        return {"ok": True}

    def finish(self, task_id, status):
        if status not in {"completed", "interrupted"}:
            raise ValueError("任务状态无效。")
        with self.lock:
            task = self.load(task_id)
            if task["status"] != "completed":
                task["status"] = status
                self.save(task)
        return {"ok": True}

    def details(self, task):
        return dict(self.summary(task), steps=task["steps"][-12:], limited=task["limited"],
                    changes=[{"index": index, "path": change["path"], "undone": change["undone"]}
                             for index, change in enumerate(task["changes"])])

    def diff(self, task, index):
        if not isinstance(index, int) or not 0 <= index < len(task["changes"]):
            raise ValueError("改动编号无效。")
        change = task["changes"][index]
        lines = difflib.unified_diff(
            (change["before"] or "").splitlines(), (change["after"] or "").splitlines(),
            fromfile=change["path"] if change["before"] is not None else "/dev/null",
            tofile=change["path"] if change["after"] is not None else "/dev/null", lineterm="",
        )
        result = "\n".join(lines)
        if not result and change["before"] != change["after"]:
            result = "文件行尾或编码格式有变化。"
        return {"text": result[:32_000], "truncated": len(result) > 32_000}

    def undo(self, task_id, index):
        with command_lock, self.lock:
            task = self.load(task_id)
            if task["status"] not in {"completed", "interrupted"} or any(
                step["finished"] is None for step in task["steps"]
            ):
                raise ValueError("请等待电脑操作结束后再撤销。")
            if not isinstance(index, int) or not 0 <= index < len(task["changes"]):
                raise ValueError("改动编号无效。")
            change = task["changes"][index]
            if change["undone"]:
                return {"ok": True}
            path = project_path(self.root, change["path"])
            if read_text(path) != change["after"]:
                raise ValueError("文件在任务后又被修改，已保留当前版本。")
            path.parent.mkdir(parents=True, exist_ok=True)
            replace_text(path, change["before"])
            change["undone"] = True
            self.save(task)
        return {"ok": True}

    def snapshot(self):
        values = {}
        size = 0
        incomplete = False
        visited = 0
        for folder, directories, files in os.walk(self.root):
            directories[:] = sorted(name for name in directories if name not in IGNORED_DIRS
                                    and not (Path(folder) / name).is_symlink())
            for name in sorted(files):
                visited += 1
                path = Path(folder) / name
                if path.suffix.lower() not in SOURCE_SUFFIXES or path.is_symlink():
                    if visited >= 3000:
                        return values, True
                    continue
                try:
                    body = read_text(project_path(self.root, str(path)))
                except (OSError, ValueError):
                    incomplete = True
                    continue
                if body is None:
                    continue
                size += len(body.encode("utf-8"))
                if len(values) >= 300 or size > 4 * 1024 * 1024 or visited >= 3000:
                    return values, True
                values[str(path.relative_to(self.root))] = body
        return values, incomplete

    def execute(self, args):
        task_id = args["task_id"]
        operation = args.get("operation")
        with command_lock:
            with self.lock:
                task = self.load(task_id)
                if task["status"] not in {"waiting", "running"}:
                    raise ValueError("工作任务已经结束。")
                task["status"] = "running"
                argv = args.get("argv")
                label = " ".join(argv)[:400] if isinstance(argv, list) and all(isinstance(x, str) for x in argv) else str(operation)
                if operation in {"read_file", "write_file", "list_files"} and isinstance(args.get("path"), str):
                    label += " " + args["path"][:400]
                step = {"label": label, "started": time.time(), "finished": None, "log": "", "exit_code": None}
                task["steps"].append(step)
                self.save(task)

            def report(log):
                with self.lock:
                    current = self.load(task_id)
                    current["steps"][-1]["log"] = log[-3000:]
                    self.save(current)

            before, after, limited = {}, {}, False
            result = {}
            try:
                if operation == "run":
                    before, limited = self.snapshot()
                elif operation == "write_file":
                    path = project_path(self.root, args.get("path", "."))
                    name = str(path.relative_to(self.root))
                    try:
                        before[name] = read_text(path)
                    except (OSError, ValueError):
                        limited = True
                        raise ValueError("现有文件无法建立文本备份，未写入。")
                result = execute(self.root, args, report)
            except (ValueError, OSError, TypeError, subprocess.SubprocessError) as error:
                result = {"error": str(error)}
            finally:
                if operation == "run":
                    after, after_limited = self.snapshot()
                    if limited or after_limited:
                        # Unobserved paths cannot safely be classified as created or deleted.
                        shared = before.keys() & after.keys()
                        before = {key: before[key] for key in shared}
                        after = {key: after[key] for key in shared}
                        limited = True
                elif operation == "write_file" and before:
                    try:
                        after[name] = read_text(path)
                    except (OSError, ValueError):
                        before.clear()
                        limited = True
                with self.lock:
                    task = self.load(task_id)
                    step = task["steps"][-1]
                    step["finished"] = time.time()
                    step["exit_code"] = result.get("exit_code")
                    step["log"] = (result.get("error") or step["log"] or result.get("output", ""))[-3000:]
                    if task["status"] == "running":
                        task["status"] = "waiting"
                    task["limited"] |= limited
                    tracked = {change["path"]: change for change in task["changes"]}
                    for key in sorted(before.keys() | after.keys()):
                        if before.get(key) == after.get(key):
                            continue
                        if key in tracked:
                            tracked[key]["after"] = after.get(key)
                        elif len(task["changes"]) < MAX_CHANGES:
                            task["changes"].append({"path": key, "before": before.get(key),
                                                    "after": after.get(key), "undone": False})
                        else:
                            task["limited"] = True
                    self.save(task)
            return result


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
            self.reply(200, {"service": "xiguang-computer", "version": 1, "tasks": True, "project": self.server.root.name})
        elif self.path == "/v1/tasks":
            self.reply(200, self.server.journal.list())
        elif self.path.startswith("/v1/tasks/"):
            self.journal_request()
        else:
            self.reply(404, {"error": "接口不存在。"})

    def journal_request(self):
        parts = self.path.strip("/").split("/")
        try:
            task = self.server.journal.load(parts[2])
            if len(parts) == 3:
                result = self.server.journal.details(task)
            elif len(parts) == 5 and parts[3] == "diff":
                result = self.server.journal.diff(task, int(parts[4]))
            else:
                raise ValueError("接口不存在。")
            self.reply(200, result)
        except (ValueError, OSError, IndexError) as error:
            self.reply(404, {"error": str(error)})

    def do_POST(self):
        if not self.authorized():
            return
        if self.path not in {"/v1/tools", "/v1/tasks", "/v1/task-finish", "/v1/task-undo"}:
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
            journal = self.server.journal
            if self.path == "/v1/tasks":
                result = journal.create(arguments["id"])
            elif self.path == "/v1/task-finish":
                result = journal.finish(arguments["id"], arguments["status"])
            elif self.path == "/v1/task-undo":
                result = journal.undo(arguments["id"], arguments["index"])
            elif "task_id" in arguments:
                result = journal.execute(arguments)
            else:
                result = execute(self.server.root, arguments)
            self.reply(200, result)
        except (ValueError, OSError, TypeError, KeyError, IndexError, subprocess.SubprocessError) as error:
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
    server.journal = TaskJournal(root)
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
