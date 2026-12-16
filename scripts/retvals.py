#!/usr/bin/env python3
"""Debug helper: run the app under lldb and print eax as each named translated function returns.

usage: xcrun python3 scripts/retvals.py F_131f25e0 F_131d31d0 ...   (the lldb module comes with Xcode's python)
Translated functions take the guest CPU (x0); eax is its first field. Stops after 200 returns or when the app exits.
"""
import os
import subprocess
import sys

lldb_path = subprocess.check_output(["xcrun", "lldb", "-P"], text=True).strip()
sys.path.insert(0, lldb_path)
import lldb  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "build/FarCry3.app/Contents/MacOS/FarCry3")
GAME = os.environ.get("FARCRY3_GAME_DIR", os.path.expanduser("~/Library/Application Support/Steam/steamapps/common/Far Cry 3/bin"))

debugger = lldb.SBDebugger.Create()
debugger.SetAsync(False)
target = debugger.CreateTarget(APP)
for name in sys.argv[1:]:
    target.BreakpointCreateByName(name)
launch = lldb.SBLaunchInfo([GAME])
launch.SetWorkingDirectory(ROOT)
error = lldb.SBError()
process = target.Launch(launch, error)
if not error.Success():
    sys.exit("launch failed: %s" % error)
for _ in range(200):
    if process.GetState() != lldb.eStateStopped:
        break
    thread = next((t for t in process if t.GetStopReason() == lldb.eStopReasonBreakpoint), None)
    if thread is None:   # a signal (the runtime's own, or a crash)
        t = process.GetSelectedThread()
        print("stopped: %s" % t.GetStopDescription(200))
        if t.GetStopReason() == lldb.eStopReasonException:   # a crash: where, then stop
            for i in range(min(8, t.GetNumFrames())):
                print("  #%d %s" % (i, t.GetFrameAtIndex(i).GetFunctionName()))
            break
        process.Continue()
        continue
    frame = thread.GetFrameAtIndex(0)
    name = frame.GetFunctionName()
    cpu = frame.FindRegister("x0").GetValueAsUnsigned()
    thread.StepOut()
    eax = process.ReadUnsignedFromMemory(cpu, 4, error)
    print("%s -> eax=0x%x" % (name, eax), flush=True)
    process.Continue()
process.Kill()
