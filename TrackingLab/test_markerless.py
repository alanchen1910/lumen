import cv2 as cv
import numpy as np
from markerless import RoomTracker, Tracker, WIDTH, HEIGHT, CENTER, expansion

rng = np.random.default_rng(5)
base = np.full((HEIGHT,WIDTH), 190, np.uint8)
for x, y, size, gray in rng.integers([0,0,2,0], [WIDTH,HEIGHT,13,255], (450,4)):
    cv.circle(base, (int(x),int(y)),int(size),int(gray),-1)
blank = np.zeros_like(base)
tracker = Tracker()
assert tracker.update(blank) is None
assert abs(tracker.update(base)[1]-1)<0.001
for scale in np.r_[np.linspace(1,1.18,16),np.linspace(1.18,.87,23),np.linspace(.87,1,10)]:
    image = cv.warpAffine(base,cv.getRotationMatrix2D(tuple(CENTER),0,scale),(WIDTH,HEIGHT))
    result = tracker.update(image)
    assert result and abs(result[1]-scale)<.02, (scale,result)
assert tracker.update(blank) is None
assert abs(tracker.update(base)[1]-1)<.01
f = 400/np.tan(np.deg2rad(37.5))
k = np.array([[f,0,400],[0,f,225],[0,0,1.]])
rot = cv.Rodrigues(np.array([.08,.18,0.]))[0]
h = k @ rot @ np.linalg.inv(k)
assert abs(expansion(h,75)-1)<1e-6
turned = cv.warpPerspective(base,h,(WIDTH,HEIGHT))
result = tracker.update(turned)
assert result and abs(result[1]-1)<.025, result
print("Zoom in/out, blank scene, return to reference and simulated camera rotation passed",result)

room = RoomTracker()
assert room.update(base,0)
expanded = cv.warpAffine(base,cv.getRotationMatrix2D(tuple(CENTER),0,1.07),(WIDTH,HEIGHT))
prior = room.update(expanded,.04)[1]
assert room.update(blank,.1) is None
assert room.update(blank,1.2) is None
assert room.relocks == 1
assert abs(room.update(cv.flip(base,0),1.3)[1]-prior)<.005
print("New scene retains the previous relative scale")

from markerless import fit
weak = np.float32(rng.random((17, 2))*[WIDTH,HEIGHT])
assert fit(weak,weak*1.3,75) is None
print("Weak 17-feature match rejected")
