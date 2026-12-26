"""Estimate camera movement relative to the four tags on the built-in screen."""
import json
import math
import struct
import sys
import time
from pathlib import Path

import cv2 as cv
import numpy as np

cv.setNumThreads(2)
family = cv.aruco.getPredefinedDictionary(cv.aruco.DICT_APRILTAG_36h11)
params = cv.aruco.DetectorParameters()
params.cornerRefinementMethod = cv.aruco.CORNER_REFINE_SUBPIX
detector = cv.aruco.ArucoDetector(family, params)
centers = [(-0.9, -0.64), (0.9, -0.64), (-0.9, 0.64), (0.9, 0.64)]
corners = np.array([[-.5, -.5], [.5, -.5], [.5, .5], [-.5, .5]])
board = np.array([np.column_stack((corners + p, np.zeros(4))) for p in centers])


def camera(width, height, fov):
    focal = width * 0.5 / math.tan(math.radians(fov * 0.5))
    return np.array([[focal, 0, width/2], [0, focal, height/2], [0, 0, 1.]])


def estimate(gray, side, fov):
    hits, ids, _ = detector.detectMarkers(gray)
    found = {} if ids is None else {int(i): c[0] for c, i in zip(hits, ids.flatten()) if i < 4}
    info = dict(tags=len(found))
    if len(found) < 3:
        return info, None
    xyz = board[list(found)].reshape(-1, 3) * side
    uv = np.array(list(found.values()), dtype=float).reshape(-1, 2)
    k = camera(gray.shape[1], gray.shape[0], fov)
    ok, rv, tv = cv.solvePnP(xyz, uv, k, None, flags=cv.SOLVEPNP_ITERATIVE)
    if not ok or tv[2, 0] < 100:
        return info, None
    projected = cv.projectPoints(xyz, rv, tv, k, None)[0].reshape(-1, 2)
    error = float(np.sqrt(np.mean(np.sum((projected-uv)**2, axis=1))))
    info["error"] = round(error, 2)
    rotation = cv.Rodrigues(rv)[0]
    center = (-rotation.T @ tv).ravel()
    if error > 5 or center[2] >= 0 or center[2] < -3000:
        return info, None
    info["distance"] = round(float(-center[2]))
    return info, (rotation, center)


def relative(ref, current):
    base_r, base_c = ref
    rot, pos = current
    xyz = (base_r @ (pos-base_c)) * [1, -1, 1]
    angles = np.degrees(cv.Rodrigues(base_r @ rot.T)[0].ravel())
    return np.r_[xyz, angles]


def run():
    origin = None
    smooth = None
    samples = []
    key = None
    frame = 0
    previous = 0
    missed = 0
    packet = struct.Struct("<IIdddI")
    while header := sys.stdin.buffer.read(packet.size):
        if len(header) != packet.size:
            break
        w, h, stamp, size, fov, reset = packet.unpack(header)
        if (w,h) not in [(1920,1080), (1280,720)]:
            raise ValueError("Unexpected camera format")
        data = sys.stdin.buffer.read(w*h)
        if len(data) != w*h:
            break
        started = time.monotonic()
        if (reset, size, fov) != key:
            key = (reset, size, fov)
            origin = smooth = None
            samples.clear()
        info, pose = estimate(np.frombuffer(data, np.uint8).reshape(h,w), size, fov)
        if pose is None:
            smooth = None
            samples.clear()
        elif origin is None:
            samples.append(pose)
            if len(samples) >= 15:
                distances = np.array([p[1][2] for p in samples])
                if np.ptp(distances) < 15:
                    origin = samples[int(np.argsort(distances)[7])]
                else:
                    samples.pop(0)
        if origin is not None and pose is not None:
            raw = relative(origin, pose)
            smooth = raw if smooth is None else 0.35*raw + 0.65*smooth
            info["pose"] = smooth.round(2).tolist()
        frame += 1
        if previous:
            missed += max(0, round((stamp-previous)*30)-1)
        previous = stamp
        info.update(frame=frame, stamp=stamp, missed=missed, zeroed=origin is not None,
                    ms=round((time.monotonic()-started)*1000, 1))
        print(json.dumps(info, allow_nan=False), flush=True)


def synthetic():
    k = camera(1920,1080,75)
    def simulate(center, rotation):
        img = np.full((1080,1920), 255, np.uint8)
        r = cv.Rodrigues(rotation)[0]
        for i, points in enumerate(board*60):
            uv = cv.projectPoints(points,rotation, -r @ center,k,None)[0].reshape(4,2)
            tag = cv.aruco.generateImageMarker(family,i,256)
            matrix = cv.getPerspectiveTransform(np.float32((corners+.5)*255),np.float32(uv))
            cv.warpPerspective(tag,matrix,(1920,1080),dst=img,borderMode=cv.BORDER_TRANSPARENT)
        info, pose = estimate(img,60,75)
        assert info["tags"] == 4 and pose is not None, info
        return pose
    base = simulate(np.array([0.,0.,-700.]),np.zeros(3))
    target = simulate(np.array([60.,-40.,-600.]),np.array([.06,.04,.02]))
    result = relative(base,target)
    print("Synthetic relative motion, mm and degrees",result)
    assert np.max(np.abs(result[:3]-[60,40,100])) < 15
    assert np.max(np.abs(result[3:]+np.degrees([.06,.04,.02]))) < 1.5
    assert estimate(np.zeros((1080,1920),np.uint8),60,75)[1] is None

if __name__ == "__main__":
    if "--tags" in sys.argv:
        for i in range(4):
            assert cv.imwrite(str(Path(sys.argv[-1])/f"tag{i}.png"),cv.aruco.generateImageMarker(family,i,512))
    elif "--test" in sys.argv:
        synthetic()
    else:
        run()
