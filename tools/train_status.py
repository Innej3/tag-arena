"""One-line summary of a training log: progress, ETA, recent averages.

  python3 tools/train_status.py runs/v3.log [--target 30000000]
"""
import argparse
import re
import time
import os

PAT = re.compile(r"\[\s*([\d,]+)\] tag_rate ([\d.]+)\s+mean_tag_time ([\d.]+)s\s+eps (\d+)\s+"
                 r"(?:vsbot tag ([\d.]+) esc ([\d.]+)\s+)?(?:pk/min (.*?)\s+)?sps ([\d,]+)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("--target", type=int, default=30_000_000)
    ap.add_argument("--window", type=int, default=60)
    a = ap.parse_args()
    rows = []
    with open(a.log, "rb") as f:
        for line in f.read().decode("utf-8", "replace").splitlines():
            m = PAT.search(line)
            if m:
                rows.append(m.groups())
    if not rows:
        print("no progress lines yet")
        return
    w = rows[-a.window:]
    steps = int(rows[-1][0].replace(",", ""))
    sps = int(rows[-1][7].replace(",", ""))
    eta_h = (a.target - steps) / max(1, sps) / 3600
    tag = sum(float(r[1]) for r in w) / len(w)
    tt = sum(float(r[2]) for r in w) / len(w)
    vb = [r for r in w if r[4] is not None]
    vbt = sum(float(r[4]) for r in vb) / len(vb) if vb else float("nan")
    vbe = sum(float(r[5]) for r in vb) / len(vb) if vb else float("nan")
    age = time.time() - os.path.getmtime(a.log)
    stale = f"  (log idle {age / 60:.0f} min!)" if age > 300 else ""
    print(f"{time.strftime('%H:%M')} {steps / 1e6:.1f}M/{a.target / 1e6:.0f}M ({100 * steps / a.target:.0f}%) "
          f"ETA {eta_h:.1f}h | self-play tag {tag:.2f}, tag time {tt:.1f}s | "
          f"vs bots: tag {vbt:.2f}, escape {vbe:.2f}"
          + (f" | parkour/min {rows[-1][6]}" if rows[-1][6] else "") + stale, flush=True)


if __name__ == "__main__":
    main()
