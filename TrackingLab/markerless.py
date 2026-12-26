"""Local, short-range relative zoom from a fixed natural-feature reference."""
import json
import math
import struct
import sys
import time

import cv2 as cv
import numpy as np

cv.setNumThreads(2)
WIDTH, HEIGHT = 800, 450
CENTER = np.array([WIDTH/2, HEIGHT/2])
FLOW = dict(winSize=(21, 21), maxLevel=3,
            criteria=(cv.TERM_CRITERIA_COUNT | cv.TERM_CRITERIA_EPS, 18, 0.02))


def expansion(matrix, fov):
    # Compare the solid angle of the same patch before and after the warp.
    # A camera rotation preserves this area even away from the image center.
    f = CENTER[0] / math.tan(math.radians(fov)/2)
    k = np.array([[f, 0, CENTER[0]], [0, f, CENTER[1]], [0, 0, 1.]])
    normalized = np.linalg.solve(k, matrix @ k)
    factor = np.linalg.det(normalized) / np.linalg.norm(normalized[:, 2])**3
    return math.sqrt(max(0., factor))


def coverage(points):
    return cv.contourArea(cv.convexHull(points.astype(np.float32))) / (WIDTH*HEIGHT)


def fit(source, current, fov):
    if len(source) < 30:
        return None
    h, mask = cv.findHomography(source, current, cv.RANSAC, 2.2, maxIters=600)
    if h is None or not np.all(np.isfinite(h)):
        return None
    keep = mask.ravel().astype(bool)
    src = source[keep]
    dst = current[keep]
    if len(src) < 30 or keep.mean() < 0.46 or min(coverage(src), coverage(dst)) < .10:
        return None
    scale = expansion(h, fov)
    if not .55 < scale < 1.8:
        return None
    residual = cv.perspectiveTransform(src[:, None], h)[:, 0] - dst
    error = float(np.median(np.linalg.norm(residual, axis=1)))
    if error > 1.7:
        return None
    return src, dst, scale, error


class Tracker:
    def __init__(self):
        self.orb = cv.ORB_create(nfeatures=1300, fastThreshold=10)
        self.matcher = cv.BFMatcher(cv.NORM_HAMMING)
        self.reference = None
        self.previous = None
        self.count = 0

    def match_reference(self, image):
        keypoints, descriptors = self.orb.detectAndCompute(image, None)
        if descriptors is None or len(keypoints) < 16:
            return None
        pairs = self.matcher.knnMatch(self.descriptors, descriptors, k=2)
        good = [a for a, b in pairs if a.distance < .76*b.distance and a.distance < 60]
        if len(good) < 16:
            return None
        src = np.float32([self.keypoints[m.queryIdx].pt for m in good])
        dst = np.float32([keypoints[m.trainIdx].pt for m in good])
        return src, dst

    def update(self, image, fov=75):
        self.count += 1
        if self.reference is None:
            keys, desc = self.orb.detectAndCompute(image, None)
            if len(keys) < 60 or coverage(np.float32([k.pt for k in keys])) < .12:
                return None
            points = cv.goodFeaturesToTrack(image, 350, .008, 13)
            if points is None or len(points) < 30:
                return None
            self.reference = image.copy()
            self.keypoints, self.descriptors = keys, desc
            self.src = points.reshape(-1, 2)
            self.dst = self.src.copy()
            self.previous = image
        result = None
        if self.previous is not None:
            dst, ok, _ = cv.calcOpticalFlowPyrLK(self.previous, image, self.dst, None, **FLOW)
            back, valid, _ = cv.calcOpticalFlowPyrLK(image, self.previous, dst, None, **FLOW)
            mask = (ok.ravel() > 0) & (valid.ravel() > 0) & (np.linalg.norm(back-self.dst, axis=1)<1.)
            result = fit(self.src[mask], dst[mask], fov)
        if result is None or len(result[0]) < 45 or self.count % 25 == 0:
            pairs = self.match_reference(image)
            if pairs is not None:
                direct = fit(*pairs, fov)
                if direct is not None and (result is None or len(direct[0]) > 60):
                    result = direct
        if result is None:
            self.previous = None
            return None
        self.src, self.dst, scale, error = result
        self.previous = image
        return len(self.src), scale, error


class RoomTracker:
    """Keep the last zoom while initializing an unrelated scene."""
    def __init__(self):
        self.tracker = Tracker()
        self.anchor = 1.
        self.scale = 1.
        self.lost = None
        self.relocks = 0

    def update(self, image, stamp, fov=75):
        result = self.tracker.update(image, fov)
        if result is None:
            if self.lost is None:
                self.lost = stamp
            if self.tracker.reference is not None and stamp-self.lost > 1.0:
                self.tracker = Tracker()
                self.anchor = self.scale
                self.relocks += 1
                self.lost = None
            return None
        self.lost = None
        count, ratio, error = result
        self.scale = min(1.21, max(.875, self.anchor*ratio))
        return count, self.scale, error


def run():
    header = struct.Struct("<IIdddI")
    key = None
    frame = 0
    while packet := sys.stdin.buffer.read(header.size):
        if len(packet) != header.size:
            break
        w, h, stamp, _, fov, reset = header.unpack(packet)
        if (w,h) != (1920,1080):
            raise ValueError("Expected the Beast 1080p feed")
        data = sys.stdin.buffer.read(w*h)
        if len(data) != w*h:
            break
        start = time.monotonic()
        if key != (fov, reset):
            key = (fov, reset)
            tracker = RoomTracker()
        gray = np.frombuffer(data, np.uint8).reshape(h,w)
        small = cv.resize(gray, (WIDTH,HEIGHT), interpolation=cv.INTER_AREA)
        result = tracker.update(small, stamp, fov)
        frame += 1
        info = dict(frame=frame, stamp=stamp, tags=0, zeroed=tracker.tracker.reference is not None, relocks=tracker.relocks,
                    missed=0, reset=reset, ms=round((time.monotonic()-start)*1000,1))
        if result:
            points, scale, error = result
            info.update(features=points, expansion=scale, error=error)
        print(json.dumps(info, allow_nan=False), flush=True)


if __name__ == "__main__":
    run()
