from __future__ import annotations

import os
import shutil
import signal
import subprocess
import time
from pathlib import Path

from .api import ApiClient, ApiError
from .paths import Paths, core_environment

UNIT = "whale-girl.service"


class ServiceController:
    def __init__(self, paths: Paths, api: ApiClient | None = None):
        self.paths = paths
        self.api = api or ApiClient()
        self.process: subprocess.Popen | None = None

    def _systemd_available(self) -> bool:
        if not shutil.which("systemctl"):
            return False
        configured = os.environ.get("WHALE_USE_SYSTEMD")
        if configured is not None:
            return configured == "1"
        return self.paths.app_root.resolve() == Path("/opt/whale-girl")

    def systemctl(self, *args: str, check=False):
        return subprocess.run(["systemctl", "--user", *args], check=check, text=True,
                              capture_output=True, timeout=20)

    def online(self) -> bool:
        try:
            self.api.get("/api/status")
            return True
        except ApiError:
            return False

    def start(self) -> str:
        if self.online():
            return "内核已在运行"
        self.paths.data_home.mkdir(parents=True, exist_ok=True)
        self.paths.config_home.mkdir(parents=True, exist_ok=True)
        if self._systemd_available():
            result = self.systemctl("start", UNIT)
            if result.returncode != 0:
                raise RuntimeError(result.stderr.strip() or "systemctl start 失败")
            return "已通过 systemd 启动"
        node = Path(os.environ.get("WHALE_NODE", "")) if os.environ.get("WHALE_NODE") else None
        if not node or not node.exists():
            bundled = self.paths.app_root / "runtime" / "node"
            node = bundled if bundled.exists() else Path(shutil.which("node") or "")
        server = self.paths.app_root / "server.js"
        if not node.exists() or not server.exists():
            raise RuntimeError("找不到 Node 或 server.js；请使用安装包或设置 WHALE_APP_ROOT")
        log = self.paths.launcher_log.open("ab")
        env = core_environment(self.paths)
        env["WHALE_CONTROL_STDIN"] = "1"
        self.process = subprocess.Popen(
            [str(node), str(server)],
            cwd=self.paths.app_root,
            env=env,
            stdin=subprocess.PIPE,
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        for _ in range(80):
            if self.online():
                return "已启动内嵌内核"
            if self.process.poll() is not None:
                break
            time.sleep(0.1)
        raise RuntimeError("内核启动超时，请查看 Linux 启动器日志")

    def stop(self) -> str:
        if self._systemd_available():
            result = self.systemctl("stop", UNIT)
            return result.stderr.strip() or "已停止 systemd 服务"
        if self.process and self.process.poll() is None:
            try:
                self.process.stdin.write(b"shutdown\n")
                self.process.stdin.flush()
                self.process.wait(timeout=8)
            except Exception:
                try:
                    os.killpg(self.process.pid, signal.SIGTERM)
                except Exception:
                    pass
            return "已停止内嵌内核"
        return "内核未由本控制台启动"

    def restart(self) -> str:
        if self._systemd_available():
            result = self.systemctl("restart", UNIT)
            if result.returncode != 0:
                raise RuntimeError(result.stderr.strip() or "systemctl restart 失败")
            return "已重启 systemd 服务"
        self.stop()
        return self.start()

    def set_autostart(self, enabled: bool) -> str:
        if not self._systemd_available():
            raise RuntimeError("AppImage/源码模式不提供 systemd 开机自启")
        action = "enable" if enabled else "disable"
        result = self.systemctl(action, UNIT)
        if result.returncode != 0:
            raise RuntimeError(result.stderr.strip() or f"systemctl {action} 失败")
        return "已开启开机自启" if enabled else "已关闭开机自启"


class BridgeController:
    def __init__(self, paths: Paths):
        self.paths = paths
        self.process = None

    def running(self) -> bool:
        return bool(self.process and self.process.poll() is None)

    def start(self) -> str:
        if self.running():
            return "微信桥已在运行"
        python = self.paths.app_root / "runtime" / "python" / "python"
        if not python.exists():
            python = Path(shutil.which("python3") or "")
        if not python.exists():
            raise RuntimeError("找不到 Python 3")
        self.paths.data_home.mkdir(parents=True, exist_ok=True)
        log = (self.paths.data_home / "linux-bridge.log").open("ab")
        env = core_environment(self.paths)
        env["PYTHONPATH"] = f"{self.paths.app_root}:{self.paths.app_root / 'linux'}"
        try:
            self.process = subprocess.Popen(
                [str(python), "-B", "-m", "bridge_linux", "--daemon", "--manage-wechat"],
                cwd=self.paths.app_root,
                env=env,
                stdin=subprocess.DEVNULL,
                stdout=log,
                stderr=subprocess.STDOUT,
                start_new_session=True,
            )
        finally:
            log.close()
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise RuntimeError("微信桥启动失败，请查看 linux-bridge.log")
            time.sleep(0.1)
        return "微信桥已启动"

    def stop(self) -> str:
        if not self.running():
            self.process = None
            return "微信桥未运行"
        try:
            self.process.send_signal(signal.SIGTERM)
            self.process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(self.process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                try:
                    self.process.wait(timeout=3)
                except subprocess.TimeoutExpired as exc:
                    raise RuntimeError("微信桥未能退出，请检查 linux-bridge.log") from exc
        self.process = None
        return "微信桥已停止"
