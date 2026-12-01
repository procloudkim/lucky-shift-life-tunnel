"""Run G005 validation in WSL without host display, input, network or user saves."""
import json
import os
from pathlib import Path
import subprocess
import sys

NAMESPACES = ("mnt", "pid", "net", "ipc", "user")
DENIED_PATHS = ("/mnt/wslg", "/mnt/c", "/mnt/d", "/tmp/.X11-unix", "/run/user",
                "/dev/input", "/dev/uinput", "/dev/dxg", "/dev/dri", "/proc/sys/fs/binfmt_misc/WSLInterop")
DENIED_ENV = ("DISPLAY", "WAYLAND_DISPLAY", "PULSE_SERVER", "WSL_INTEROP", "DBUS_SESSION_BUS_ADDRESS")


def namespaces():
    return {name: os.readlink("/proc/self/ns/" + name) for name in NAMESPACES}


def verify(parent):
    current = namespaces()
    for name in NAMESPACES:
        if current[name] == parent[name]:
            raise RuntimeError("Shared host namespace: " + name)
    for name in DENIED_ENV:
        if name in os.environ:
            raise RuntimeError("Host desktop environment exposed: " + name)
    for path in DENIED_PATHS:
        if os.path.lexists(path):
            raise RuntimeError("Host input/display path exposed: " + path)
    interfaces = [line.split(":")[0].strip() for line in Path("/proc/net/dev").read_text().splitlines()[2:]]
    if interfaces != ["lo"]:
        raise RuntimeError("Host network interface exposed: " + repr(interfaces))
    return {"boundary": "PASS", "namespaces": current, "host_paths_absent": list(DENIED_PATHS),
            "desktop_environment_absent": list(DENIED_ENV), "network_interfaces": interfaces}


def main():
    if sys.platform != "linux":
        raise RuntimeError("Use the installed WSL Linux environment; never launch native Windows runtimes here")
    if sys.argv[1:2] == ["--inside"]:
        report = verify(json.loads(sys.argv[2]))
        # This marker is issued only after the OS boundary checks, not inherited from the caller.
        os.environ["G005_INPUT_ISOLATED"] = "1"
        os.sched_setaffinity(0, sorted(os.sched_getaffinity(0))[:2])
        os.nice(10)
        # CPU-only EGL avoids the headless SwiftShader/Vulkan synchronous readback path.
        os.environ.update(EGL_PLATFORM="surfaceless", LIBGL_ALWAYS_SOFTWARE="true", LP_NUM_THREADS="2")
        report["software_gl"] = {key: os.environ[key] for key in ("EGL_PLATFORM", "LIBGL_ALWAYS_SOFTWARE", "LP_NUM_THREADS")}
        report["cpu_limit"] = len(os.sched_getaffinity(0))
        print("G005_ISOLATION " + json.dumps(report), flush=True)
        os.execvp(sys.argv[3], sys.argv[3:])
    if len(sys.argv) < 5 or sys.argv[3] != "--":
        raise RuntimeError("Usage: isolated_runtime.py STAGED_PROJECT TOOL_DIR -- COMMAND [ARGS]")
    stage, tools = (Path(value).resolve(strict=True) for value in sys.argv[1:3])
    if not (stage / "project.godot").is_file() or not (tools / "godot").is_file():
        raise RuntimeError("A separate staged project and prepared Linux Godot are required")
    if stage == Path(__file__).resolve().parent.parent:
        raise RuntimeError("Do not bind the working tree or real user saves; create a staged copy")
    args = ["bwrap", "--unshare-all", "--new-session", "--die-with-parent", "--clearenv",
            "--ro-bind", "/usr", "/usr", "--symlink", "usr/bin", "/bin",
            "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib64", "/lib64",
            "--ro-bind", "/etc/ld.so.cache", "/etc/ld.so.cache",
            "--ro-bind", "/etc/fonts", "/etc/fonts",
            "--ro-bind", "/opt/google/chrome", "/opt/google/chrome",
            "--bind", str(stage), "/work", "--ro-bind", str(tools), "/tools",
            "--ro-bind", str(Path(__file__).resolve()), "/isolation.py",
            "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "--tmpfs", "/run",
            "--dir", "/home/test/.local/share/godot/export_templates",
            "--symlink", "/tools/templates", "/home/test/.local/share/godot/export_templates/4.7.stable",
            "--setenv", "HOME", "/home/test", "--setenv", "PATH", "/usr/bin:/bin",
            "--setenv", "LANG", "C.UTF-8", "--chdir", "/work",
            "/usr/bin/python3", "/isolation.py", "--inside", json.dumps(namespaces()), *sys.argv[4:]]
    return subprocess.run(args, stdin=subprocess.DEVNULL, check=False).returncode


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, ValueError, KeyError) as error:
        print("G005 isolation refused: " + str(error), file=sys.stderr)
        sys.exit(2)
