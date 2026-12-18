"""Verify the spatial mix dump: centered > left-panned > far-away phases."""
import struct, sys

data = open(sys.argv[1], "rb").read()
frames = len(data) // 4
if frames < 90 * 735:
    sys.exit(f"dump too short: {frames} frames")
seg = frames // 3

def peak(block, ch):
    vals = struct.unpack(f"<{len(block) // 2}h", block)
    return max((abs(v) for v in vals[ch::2]), default=0)

phases = [data[i * seg * 4:(i + 1) * seg * 4] for i in range(3)]
p1l, p1r = peak(phases[0], 0), peak(phases[0], 1)
p2l, p2r = peak(phases[1], 0), peak(phases[1], 1)
p3l, p3r = peak(phases[2], 0), peak(phases[2], 1)

assert p1l > 10000 and p1r > 10000, f"phase1 centered level: {p1l},{p1r}"
assert p2l > 1000 and p2r * 2 < p2l, f"phase2 left dominates: {p2l},{p2r}"
assert p3l < p1l * 0.5 and p3r < p1r * 0.5, f"phase3 attenuated: {p3l},{p3r} vs {p1l},{p1r}"
print(f"spatial dump checks ok (center={p1l} left={p2l}/{p2r} far={p3l})")
