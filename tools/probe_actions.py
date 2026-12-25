"""Diagnose jump/slide usage: how often does the policy press them, and is it
in response to geometry (crate/bar ahead) or just spam?

  .venv/bin/python tools/probe_actions.py runs/v2/latest.zip [--steps 600] [--stochastic]
"""
import argparse
import sys
import pathlib

import numpy as np
from stable_baselines3 import PPO

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from common import make_vec_env  # noqa: E402

N = 16
RAY0 = 27


def ahead_idx(vx, vz):
    """ray index closest to the velocity direction (rays: (sin a, -cos a))."""
    a = np.arctan2(vx, -vz) % (2 * np.pi)
    return np.round(a / (2 * np.pi) * N).astype(int) % N


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("model")
    ap.add_argument("--steps", type=int, default=600)
    ap.add_argument("--stochastic", action="store_true")
    ap.add_argument("--port", type=int, default=14008)
    ap.add_argument("--layout", default="parkour_v1")
    a = ap.parse_args()
    env = make_vec_env(n_parallel=1, arenas=8, speedup=40, port=a.port, layout=a.layout)
    model = PPO.load(a.model, device="cpu")
    obs = env.reset()
    rec = []
    for _ in range(a.steps):
        act, _ = model.predict(obs, deterministic=not a.stochastic)
        o = obs["obs"]
        rec.append((o.copy(), act.copy()))
        obs, _, _, _ = env.step(act)
    env.close()
    O = np.stack([r[0] for r in rec])   # T, A, 75
    A = np.stack([r[1] for r in rec])   # T, A, 4
    role = O[..., 0]                    # +1 tagger, -1 runner
    floor = O[..., 7] > 0.5
    jump = A[..., 2] > 0
    slide = A[..., 3] > 0
    vx, vz = O[..., 4], O[..., 5]
    idx = ahead_idx(vx, vz)
    knee = np.take_along_axis(O[..., RAY0:RAY0 + N], idx[..., None], -1)[..., 0]
    chest = np.take_along_axis(O[..., RAY0 + N:RAY0 + 2 * N], idx[..., None], -1)[..., 0]
    # ray value = 1 - d/10 ; "close" = within 2 m
    crate_ahead = (knee > 0.8) & (chest < 0.5)
    bar_ahead = (knee < 0.4) & (chest > 0.8)
    open_ahead = (knee < 0.5) & (chest < 0.5)
    print(f"mode: {'stochastic' if a.stochastic else 'deterministic'}  steps {a.steps} agents {O.shape[1]}")
    for name, m in (("tagger", role > 0), ("runner", role < 0)):
        f = m & floor
        print(f"\n{name}: on-floor decisions {f.sum()}")
        print(f"  jump pressed   {jump[f].mean():.2f}   slide pressed {slide[f].mean():.2f}")
        for cname, c in (("crate ahead", crate_ahead), ("bar ahead", bar_ahead), ("open ground", open_ahead)):
            g = f & c
            if g.sum():
                print(f"  {cname:12s} n={g.sum():5d}  jump {jump[g].mean():.2f}  slide {slide[g].mean():.2f}")
    # synchrony: agents 2k / 2k+1 share an arena
    j = jump & floor
    s = slide & floor
    sync_j = np.mean(j[:, 0::2] == j[:, 1::2])
    sync_s = np.mean(s[:, 0::2] == s[:, 1::2])
    print(f"\nsame-arena agreement: jump {sync_j:.2f}  slide {sync_s:.2f}")
    print("raw action means (jump, slide):", A[..., 2].mean().round(2), A[..., 3].mean().round(2))


if __name__ == "__main__":
    main()
