"""Start only on a new non-input desktop, in a job that forbids desktop switching."""
import argparse
import ctypes as C
from ctypes import wintypes as W
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid


class Startup(C.Structure):
    _fields_ = [("cb", W.DWORD), ("reserved", W.LPWSTR), ("desktop", W.LPWSTR), ("title", W.LPWSTR),
                ("position_size_chars_flags", W.DWORD * 8), ("show", W.WORD), ("reserved_size", W.WORD),
                ("reserved_data", C.c_void_p), ("stdin", W.HANDLE), ("stdout", W.HANDLE), ("stderr", W.HANDLE)]


class Process(C.Structure):
    _fields_ = [("process", W.HANDLE), ("thread", W.HANDLE), ("pid", W.DWORD), ("tid", W.DWORD)]


def api(dll, name, result, *args):
    fn = getattr(dll, name)
    fn.restype, fn.argtypes = result, args
    return fn


def require(result):
    if not result:
        raise C.WinError(C.get_last_error())
    return result


def info(handle, field, buffer):
    used = W.DWORD()
    require(api(user, "GetUserObjectInformationW", W.BOOL, W.HANDLE, C.c_int, C.c_void_p, W.DWORD, C.c_void_p)(
        handle, field, C.byref(buffer), C.sizeof(buffer), C.byref(used)))
    return buffer.value


def confirm_private(desktop, name):
    if info(desktop, 2, C.create_unicode_buffer(260)) != name or info(desktop, 6, W.BOOL(1)):
        raise RuntimeError("Unexpected desktop or desktop receiving real input")


def child_probe(name, out):
    own = api(user, "GetThreadDesktop", W.HANDLE, W.DWORD)(kernel.GetCurrentThreadId())
    confirm_private(own, name)
    # A child can already belong to a parent job. Check this specific restricted job.
    job = require(api(kernel,"OpenJobObjectW",W.HANDLE,W.DWORD,W.BOOL,W.LPCWSTR)(4,False,name+"_job"))
    member = W.BOOL()
    mask = W.DWORD()
    try:
        require(api(kernel,"IsProcessInJob",W.BOOL,W.HANDLE,W.HANDLE,C.c_void_p)(W.HANDLE(-1),job,C.byref(member)))
        require(api(kernel,"QueryInformationJobObject",W.BOOL,W.HANDLE,C.c_int,C.c_void_p,W.DWORD,C.c_void_p)(
            job,4,C.byref(mask),4,None))
    finally:
        api(kernel,"CloseHandle",W.BOOL,W.HANDLE)(job)
    if not member.value: raise RuntimeError("Child was outside the restricted job")
    if mask.value != 255:
        raise RuntimeError("Job did not inherit every UI restriction")
    Path(out).write_text(json.dumps({"desktop":name,"receives_input":False,"job_ui_limits":mask.value}))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--exe", type=Path)
    parser.add_argument("--fixture", type=Path)
    parser.add_argument("--capture", action="store_true")
    parser.add_argument("--late-perf", choices=["before", "after"])
    parser.add_argument("--warm-repeat", action="store_true", help="Repeat the timing run with the same private shader cache")
    parser.add_argument("--bake-lobby-shaders", action="store_true",
                        help="Prepare an optional Windows ANGLE cache sidecar in the evidence directory")
    opts = parser.parse_args()
    if opts.bake_lobby_shaders and (not opts.exe or opts.capture or opts.late_perf or opts.warm_repeat or opts.fixture):
        parser.error("--bake-lobby-shaders takes a release --exe only")
    if opts.warm_repeat and not opts.late_perf:
        parser.error("--warm-repeat requires --late-perf")
    out = opts.evidence.resolve()
    out.mkdir(parents=True, exist_ok=True)
    name = "G005_CE08_"+uuid.uuid4().hex
    # Only this new desktop handle is queried. Never activate it or inspect the user's desktop.
    desktop = require(api(user, "CreateDesktopW", W.HANDLE, W.LPCWSTR, W.LPCWSTR, C.c_void_p, W.DWORD, W.DWORD, C.c_void_p)(
        name, None, None, 0, 0x83, None))
    job = require(api(kernel, "CreateJobObjectW", W.HANDLE, C.c_void_p, W.LPCWSTR)(None, name+"_job"))
    close = api(kernel, "CloseHandle", W.BOOL, W.HANDLE)
    try:
        mask = W.DWORD(255)
        require(api(kernel, "SetInformationJobObject", W.BOOL, W.HANDLE, C.c_int, C.c_void_p, W.DWORD)(
            job, 4, C.byref(mask), C.sizeof(mask)))
        def start(args, cwd, timeout=90):
            confirm_private(desktop, name)
            si, pi = Startup(), Process()
            si.cb, si.desktop = C.sizeof(si), name
            require(api(kernel, "CreateProcessW", W.BOOL, W.LPCWSTR, W.LPWSTR, C.c_void_p, C.c_void_p, W.BOOL,
                        W.DWORD, C.c_void_p, W.LPCWSTR, C.POINTER(Startup), C.POINTER(Process))(
                str(args[0]), C.create_unicode_buffer(subprocess.list2cmdline(list(map(str,args)))), None, None,
                False, 0x08000004, None, str(cwd), C.byref(si), C.byref(pi)))  # suspended, no console
            finished = False
            try:
                require(api(kernel, "AssignProcessToJobObject", W.BOOL, W.HANDLE, W.HANDLE)(job, pi.process))
                if api(kernel,"ResumeThread",W.DWORD,W.HANDLE)(pi.thread)==0xffffffff: raise C.WinError(C.get_last_error())
                if api(kernel,"WaitForSingleObject",W.DWORD,W.HANDLE,W.DWORD)(pi.process,timeout*1000)!=0:
                    raise TimeoutError("Private process exceeded its deadline")
                finished = True
                code = W.DWORD()
                require(api(kernel,"GetExitCodeProcess",W.BOOL,W.HANDLE,C.c_void_p)(pi.process,C.byref(code)))
                if code.value: raise RuntimeError(f"Private process exited {code.value}")
            finally:
                if not finished:
                    api(kernel,"TerminateProcess",W.BOOL,W.HANDLE,W.UINT)(pi.process,3)
                    api(kernel,"WaitForSingleObject",W.DWORD,W.HANDLE,W.DWORD)(pi.process,3000)
                close(pi.thread)
                close(pi.process)
            confirm_private(desktop, name)

        proof = out / (name+".json")
        start([sys.executable,"-B",Path(__file__).resolve(),"--child",name,proof],out,15)
        result = json.loads(proof.read_text())
        print("CE08 PRIVATE DESKTOP",result,flush=True)
        if not opts.exe: return
        source = opts.exe.resolve(strict=True)
        with tempfile.TemporaryDirectory(prefix="g005-ce08-win-") as temp:
            folder = Path(temp)/"app"
            folder.mkdir()
            private_home = Path(temp)/"profile"
            private_home.mkdir()
            for key in ("APPDATA","LOCALAPPDATA","USERPROFILE","TMP","TEMP"):
                os.environ[key] = str(private_home)
            exe = folder/source.name
            # Copy a packaged cache with the game, never into a player's profile.
            seed = source.parent / "lobby_shaders"
            if not opts.bake_lobby_shaders and seed.is_dir():
                shutil.copytree(seed, folder / "lobby_shaders")
            fixture = source.with_suffix(".pck") if opts.bake_lobby_shaders else opts.fixture.resolve(strict=True)
            shutil.copyfile(source,exe)
            product_pack = source.with_suffix(".pck")
            if not opts.bake_lobby_shaders:
                shutil.copyfile(product_pack,folder/"candidate.pck")
            shutil.copyfile(fixture,exe.with_suffix(".pck"))
            def engine(tag, args, marker="", timeout=45):
                log = out/(tag+".log")
                if log.exists(): raise FileExistsError(log)
                start([exe,"--verbose","--audio-driver","Dummy","--log-file",log.as_posix(),*args,"--","--no-desktop-input"],folder,timeout)
                lines=log.read_text(encoding="utf-8-sig").splitlines()
                issues=[l for l in lines if any(t in l for t in ("SCRIPT ERROR","ERROR:","WARNING:"))]
                if issues or not any(marker in l for l in lines): raise RuntimeError(f"{tag}: {issues or 'missing marker'}")
                print(tag,"exit 0; warnings/errors 0",flush=True)
                return lines
            if opts.bake_lobby_shaders:
                lines = engine("bake-lobby", ["--resolution", "1280x720", "--fixed-fps", "60", "--quit-after", "8"],
                               "G005_LOBBY_SHADER_DEVICE ", 180)
                keys = {line.split()[-1] for line in lines if line.startswith("G005_LOBBY_SHADER_DEVICE ")}
                if len(keys) != 1:
                    raise RuntimeError("Expected exactly one ANGLE device signature")
                key = keys.pop()
                if len(key) != 64 or any(c not in "0123456789abcdef" for c in key):
                    raise RuntimeError("Invalid device signature")
                cache = private_home / "Godot/app_userdata/LUCKY SHIFT/shader_cache/EGL"
                blobs = sorted(cache.glob("*.cache"))
                if not blobs:
                    raise RuntimeError("The isolated lobby produced no shader cache")
                destination = out / "lobby_shaders" / key
                destination.parent.mkdir(exist_ok=True)
                with tempfile.TemporaryDirectory(prefix="bake-", dir=destination.parent) as tempdir:
                    pending = Path(tempdir) / key
                    pending.mkdir()
                    for blob in blobs:
                        shutil.copyfile(blob, pending / blob.name)
                    pending.rename(destination)
                print(f"Packaged {len(blobs)} lobby shaders in {destination}", flush=True)
                return
            if opts.late_perf:
                os.environ["G005_PRIVATE_PERF"] = "1"
                os.environ["G005_PERF_VARIANT"] = opts.late_perf
                runs = [("late-perf", "timings.json")]
                if opts.warm_repeat:
                    runs.append(("late-perf-warm", "timings-warm.json"))
                for tag, filename in runs:
                    lines = engine(tag, ["--resolution", "1280x720", "--fixed-fps", "60", "--disable-vsync"], "LATE PERF ", 300)
                    result = json.loads(next(line.removeprefix("LATE PERF ") for line in lines if line.startswith("LATE PERF ")))
                    if result["failures"] or len(result["cases"]) != 8:
                        raise RuntimeError("Incomplete late-cluster action measurements")
                    (out/filename).write_text(json.dumps(result, indent=2))
                return
            if opts.capture:
                os.environ["G005_CAPTURE_DIR"] = out.as_posix()
                lines = engine("native-render",["--resolution","960x540","--fixed-fps","60"],"CE08 INTEGRATION ",420)
                result = json.loads(next(l.partition("CE08 INTEGRATION ")[2] for l in lines if l.startswith("CE08 INTEGRATION ")))
                if result["failures"] or len(result["cases"])!=15 or len(list(out.glob("*.png")))!=120:
                    raise RuntimeError("Incomplete native render collection")
                (out/"integration.json").write_text(json.dumps(result,indent=2))
                return
            start([exe,"--version"],folder,15)
            print("Windows release executable answered --version",flush=True)
            engine("native-headless-input",["--headless","--fixed-fps","60"],"CE08 PACKAGED INPUT PASS")
            gl=["--rendering-method","gl_compatibility","--resolution","960x540"]
            # Ordinary boots have only the exact release pack next to the executable.
            shutil.copyfile(product_pack,exe.with_suffix(".pck"))
            engine("native-headless-boot",["--headless","--quit-after","20"],"res://scenes/main.tscn")
            engine("native-window-boot",[*gl,"--quit-after","20"],"OpenGL")
            shutil.copyfile(fixture,exe.with_suffix(".pck"))
            engine("native-window-input",gl,"CE08 PACKAGED INPUT PASS")
    finally:
        close(job)
        api(user,"CloseDesktop",W.BOOL,W.HANDLE)(desktop)


if __name__ == "__main__":
    if sys.platform!="win32": raise SystemExit("Windows only")
    user, kernel = C.WinDLL("user32",use_last_error=True), C.WinDLL("kernel32",use_last_error=True)
    if sys.argv[1:2]==["--child"]:
        try: child_probe(*sys.argv[2:])
        except Exception as error:
            Path(sys.argv[3]).write_text(json.dumps({"error":repr(error)}))
            raise
    else: main()
