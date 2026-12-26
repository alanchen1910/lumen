"""One supervised stereo test. Run from the Lumen root with the Beast attached."""
from pathlib import Path
import selectors
import sys
import subprocess as sp
import time

root = Path(__file__).resolve().parents[1]
bridge = root / ".build-stack/BeastBridge"
lab = root / "dist/Lumen Tracking Lab.app/Contents/MacOS/TrackingLab"
app = Path.home() / "Applications/Lumen.app"


def request(name):
    return sp.check_output([bridge, name], timeout=6, text=True, stderr=sp.DEVNULL).strip()


def confirm(code):
    for _ in range(9):
        time.sleep(.55)
        try:
            if request("read") == code and "3840×1200 pixels" in next(
                    row for row in sp.check_output([root/".build-stack/DisplayCheck"], text=True).splitlines()
                    if "VITURE Beast" in row):
                return True
        except (StopIteration, sp.SubprocessError):
            pass
    return False


def end(p):
    if p and p.poll() is None:
        p.terminate()
        try:
            p.wait(timeout=3)
        except sp.TimeoutExpired:
            p.kill()
            p.wait()


def test():
    if any(sp.run(["pgrep","-x",name],stdout=sp.DEVNULL).returncode == 0
           for name in ["TrackingLab","Lumen","BeastBridge"]):
        raise RuntimeError("Quit Lumen and Tracking Lab before running the test")
    shield = demo = None
    switched = False
    try:
        if request("read") not in ("52", "64"):
            raise RuntimeError("Expected Single or Ultrawide")
        shield = sp.Popen([root/".build-stack/StereoMask"], stdout=sp.PIPE, text=True)
        with selectors.DefaultSelector() as sel:
            sel.register(shield.stdout, selectors.EVENT_READ)
            if not sel.select(6) or not shield.stdout.readline().startswith("covered"):
                raise RuntimeError("Could not cover the Beast display")
        time.sleep(.5)
        switched = True
        request("sbs1200")
        if not confirm("58") or shield.poll() is not None:
            raise RuntimeError("Full SBS unavailable")
        print("Full SBS 3840x1200 confirmed", flush=True)
        args = ["open","-n","-W",lab.parents[2],"--args","--stereo"]
        if "--switch" in sys.argv:
            args.extend(["--switch", "--sensitivity"])
        elif "--compare" in sys.argv:
            args.append("--compare")
        elif "--sensitivity" in sys.argv:
            args.append("--sensitivity")
        demo = sp.Popen(args)
        start = time.time()
        stats = root/".build-stack/lean-status.txt"
        while demo.poll() is None and time.time()-start < 90:
            time.sleep(1)
            if shield.poll() is not None:
                break
            if stats.exists() and stats.stat().st_mtime > start:
                print(stats.read_text(),flush=True)
            elif time.time()-start > 12:
                print("Camera feed unavailable",flush=True)
                break
    finally:
        if demo and demo.poll() is None:
            sp.run(["swift", "-e", """import AppKit
for app in NSRunningApplication.runningApplications(withBundleIdentifier: "app.lumenxr.TrackingLab") {
    app.terminate()
}"""], check=False)
            time.sleep(.4)
        end(demo)
        if switched:
            try:
                request("wide")
                if not confirm("64"):
                    raise RuntimeError("Ultrawide readback failed")
                print("Ultrawide restored", flush=True)
            except (sp.SubprocessError, RuntimeError):
                request("single")
                if request("read") != "52":
                    raise RuntimeError("Check the glasses and return to Default mode")
        end(shield)
        sp.run(["open","-g",app] + (["--args","--controls"] if "--idle" in sys.argv else []),check=True)


if __name__ == "__main__":
    test()
