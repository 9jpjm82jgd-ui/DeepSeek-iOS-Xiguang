import importlib.util
import json
from pathlib import Path
import secrets
import sys
import tempfile
import threading
import urllib.error
import urllib.request

source=Path(__file__).resolve().parents[1]/"电脑插件"/"电脑服务.py"
spec=importlib.util.spec_from_file_location("computer_service",source)
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

with tempfile.TemporaryDirectory() as folder:
    root=Path(folder).resolve()
    module.execute(root,{"operation":"write_file","path":"src/test.py","content":"print('verified')\n"})
    assert module.execute(root,{"operation":"read_file","path":"src/test.py"})["content"]=="print('verified')\n"
    assert "src/test.py" in [x.replace("\\","/") for x in module.execute(root,{"operation":"list_files"})["files"]]
    for path in ("../outside.txt",str(root.parent/"outside.txt")):
        try:
            module.execute(root,{"operation":"read_file","path":path})
        except ValueError:
            pass
        else:
            raise AssertionError("path escape accepted")
    result=module.execute(root,{"operation":"run","argv":[sys.executable,"src/test.py"]})
    assert result["exit_code"]==0 and "verified" in result["output"]
    result=module.execute(root,{"operation":"run","argv":[sys.executable,"-c","import sys;sys.exit(3)"]})
    assert result["exit_code"]==3
    result=module.execute(root,{"operation":"run","timeout":1,"argv":[sys.executable,"-c","import time;time.sleep(20)"]})
    assert result["timed_out"]
    server=module.Server(("127.0.0.1",0),module.Handler)
    server.root=root
    server.token=secrets.token_urlsafe(32)
    thread=threading.Thread(target=server.serve_forever,daemon=True)
    thread.start()
    address=f"http://127.0.0.1:{server.server_address[1]}/v1/"
    try:
        try:
            urllib.request.urlopen(address+"health")
        except urllib.error.HTTPError as error:
            assert error.code==401
        else:
            raise AssertionError("unauthenticated health accepted")
        request=urllib.request.Request(address+"health",headers={"Authorization":"Bearer "+server.token})
        with urllib.request.urlopen(request) as response:
            assert json.load(response)["service"]=="xiguang-computer"
        request=urllib.request.Request(address+"tools",headers={"Authorization":"Bearer "+server.token,"Content-Type":"application/json"},data=json.dumps({"operation":"list_files"}).encode())
        with urllib.request.urlopen(request) as response:
            assert "files" in json.load(response)
    finally:
        server.shutdown()
        server.server_close()
print("Computer service tests passed: authorization, file IO, path bounds, exit codes and timeout.")
