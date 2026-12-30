"""Run one suite with a hard limit; never stop the comparison."""
import os, signal, subprocess, sys
proc = subprocess.Popen(sys.argv[2:], start_new_session=True)
try: print("EXIT", sys.argv[1], proc.wait(timeout=300), flush=True)
except subprocess.TimeoutExpired:
    os.killpg(proc.pid, signal.SIGKILL); print("EXIT", sys.argv[1], "timeout", flush=True)
