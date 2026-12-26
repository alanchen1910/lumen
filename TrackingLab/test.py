"""Run offline from the project's vision environment."""
import json
import struct
import subprocess
import sys
from pathlib import Path

import cv2 as cv
import numpy as np

import pose

pose.synthetic()
image = np.full((1080, 1920), 255, np.uint8)
for index, (x, y) in enumerate(pose.centers):
    col, row = round(960 + x * 120 - 60), round(540 + y * 120 - 60)
    image[row:row+120, col:col+120] = cv.aruco.generateImageMarker(pose.family, index, 120)

worker = subprocess.Popen([sys.executable, "-I", str(Path(pose.__file__))],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE)
try:
    def feed(frame, count, reset=0):
        worker.stdin.write(struct.pack("<IIdddI", 1920, 1080, count / 25, 60., 75., reset))
        worker.stdin.write(frame.tobytes())
        worker.stdin.flush()
        return json.loads(worker.stdout.readline())

    for i in range(16):
        sample = feed(image, i)
    assert sample["tags"] == 4 and np.allclose(sample["pose"], 0, atol=.01)
    lost = feed(np.zeros_like(image), 16)
    assert lost["tags"] == 0 and "pose" not in lost
    assert "pose" in feed(image, 17)
    assert "pose" not in feed(image, 18, reset=1)
    print("Frame transport, origin, loss of tracking, reacquisition and reset passed.")
finally:
    worker.stdin.close()
    worker.wait(timeout=5)
