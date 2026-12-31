#!/usr/bin/env python3
"""Exercise AppKit quit from a Swift task."""
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BINARY = ROOT / "build/application-termination-regression"
ENV = {**os.environ, "DEVELOPER_DIR": "/Applications/Xcode.app/Contents/Developer"}
BINARY.parent.mkdir(exist_ok=True)
subprocess.run([
    "xcrun", "swiftc", "-parse-as-library", "-swift-version", "6",
    "App/Sources/ApplicationTermination.swift", "App/Tests/ApplicationTerminationRegression.swift",
    "-o", str(BINARY),
], cwd=ROOT, env=ENV, check=True)

# Keep a negative control: the original terminateLater implementation must reproduce the hang.
legacy = subprocess.Popen([str(BINARY), "--legacy"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
try:
    legacy.communicate(timeout=3)
    raise AssertionError("Original termination path did not reproduce the hang")
except subprocess.TimeoutExpired:
    legacy.kill()
    legacy.communicate()
print("Original terminateLater hang reproduced")

subprocess.run([str(BINARY), "--stuck"], timeout=5, check=True)
result = subprocess.run([str(BINARY)], capture_output=True, text=True, timeout=5, check=True)
assert "native regression passed" in result.stdout, result
print(result.stdout.strip())
