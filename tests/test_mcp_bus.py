"""Run with python3 tests/test_mcp_bus.py after building inkpane-mcp.

Requires python-dbus and PyGObject. Uses a private bus and disposable configuration.
"""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import sys

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

SERVICE = "org.vyrnexis.Inkpane"


class Mock(dbus.service.Object):
    calls = []
    guide = None

    @dbus.service.method(SERVICE, out_signature="a(siiii)")
    def Monitors(self):
        return [("test", 0, 0, 800, 600)]

    @dbus.service.method(SERVICE, in_signature="a(isa(dd)sdbs)ss")
    def ApplyBatch(self, shapes, clear, board):
        self.calls.append((float(shapes[0][4]), str(clear), str(board)))
        if shapes[0][4] < 0:
            raise dbus.exceptions.DBusException("invalid width")

    @dbus.service.method(SERVICE, in_signature="isiiiiii", out_signature="s",
                         async_callbacks=("success", "error"))
    def GuideAt(self, monitor, text, step, total, x, y, width, height, success, error):
        self.calls.append(tuple(map(int, (x, y, width, height))))
        self.guide = success

    @dbus.service.method(SERVICE)
    def CancelGuide(self):
        self.guide("stop")
        self.guide = None

    @dbus.service.method(SERVICE, in_signature="iiiiiii", out_signature="s")
    def Capture(self, monitor, x, y, w, h, width, height):
        self.capture.write_bytes(b"synthetic screenshot")
        return str(self.capture)


def check(mock, binary, root):
    mock.capture = root / "inkpane" / "capture-abc.png"
    mock.capture.parent.mkdir()
    env = dict(os.environ, XDG_RUNTIME_DIR=str(root), XDG_CONFIG_HOME=str(root))
    proc = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            text=True, env=env)
    try:
        def send(**request):
            print(json.dumps(dict(jsonrpc="2.0", **request)), file=proc.stdin, flush=True)

        def call(identifier, name, **arguments):
            send(id=identifier, method="tools/call", params=dict(name=name, arguments=arguments))

        def receive(identifier):
            response = json.loads(proc.stdout.readline())
            assert response["id"] == identifier, response
            return response["result"]

        call(1, "batch", clear="all", board="whiteboard",
             items=[dict(kind="line", points=[[1, 2], [3, 4]], width=-1)])
        assert receive(1)["isError"]
        assert mock.calls == [(-1, "all", "whiteboard")]
        call(2, "guide_step", text="Select a file", target=[10, 20, 80, 90])
        send(id=3, method="ping")
        assert receive(3) == {}
        send(method="notifications/cancelled", params={"requestId": 2})
        assert "stop" in receive(2)["content"][0]["text"]
        assert mock.calls[-1] == (10, 20, 70, 70)
        call(4, "screenshot")
        assert receive(4)["content"][0]["type"] == "image"
        assert not mock.capture.exists()
        (root / "inkpane" / "inkpane.conf").write_text("[ai]\nscreenshots=no\n")
        call(5, "screenshot")
        assert receive(5)["isError"]
        proc.stdin.close()
        assert proc.wait(timeout=5) == 0
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()


if __name__ == "__main__":
    if sys.argv[1:] != ["--private-bus"]:
        # Always isolate service registration, even when launched on a live desktop.
        subprocess.run(["dbus-run-session", "--", sys.executable, __file__, "--private-bus"],
                       check=True, timeout=20)
        sys.exit(0)
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    name = dbus.service.BusName(SERVICE, bus=dbus.SessionBus(), do_not_queue=True)
    mock = Mock(name, "/org/vyrnexis/Inkpane")
    loop = GLib.MainLoop()
    thread = threading.Thread(target=loop.run, daemon=True)
    thread.start()
    with tempfile.TemporaryDirectory() as root:
        binary = Path(__file__).resolve().parents[1] / "bin" / "inkpane-mcp"
        check(mock, binary, Path(root))
    loop.quit()
