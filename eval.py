"""Evaluate a policy against the scripted bots (agent 1 in every arena is a bot).

  .venv/bin/python eval.py runs/v1/latest.zip --episodes 400
  .venv/bin/python eval.py random                # untrained baseline

Reports:
  tag_rate as tagger    policy chasing a bot runner   (bot tagger vs bot runner: ~0.92)
  escape_rate as runner policy fleeing a bot tagger   (bot runner vs bot tagger: ~0.08)
"""
import argparse
import json
import time

import numpy as np

from common import ROOT, clear_stats, make_vec_env, read_stats, summarize


def evaluate(model_path, episodes=400, arenas=16, port=12008, layout="parkour_v1", seed=7,
             deterministic=True, speedup=40, runner_speed=None, tagger_speed=None):
    from stable_baselines3 import PPO
    tag = f"eval_{port}"
    pat = str(ROOT / "runs" / f"{tag}_*.jsonl")
    clear_stats(pat)
    env = make_vec_env(n_parallel=1, arenas=arenas, speedup=speedup, port=port, seed=seed,
                       stats_file=str(ROOT / "runs" / (tag + "_{seed}.jsonl")),
                       opponent="bot", flush_every=10, layout=layout,
                       runner_speed=runner_speed, tagger_speed=tagger_speed)
    model = None if model_path == "random" else PPO.load(model_path, device="cpu")
    obs = env.reset()
    t0 = time.time()
    steps = 0
    try:
        while True:
            if model is None:
                act = np.random.uniform(-1, 1, size=(env.num_envs,) + env.action_space.shape).astype(np.float32)
            else:
                act, _ = model.predict(obs, deterministic=deterministic)
            obs, _, _, _ = env.step(act)
            steps += 1
            if steps % 50 == 0:
                s = read_stats(pat)
                if s.get("episodes", 0) >= episodes:
                    break
            if time.time() - t0 > 900:
                print("eval timeout")
                break
    finally:
        env.close()
    s = summarize(read_stats(pat))
    return {
        "model": str(model_path),
        "episodes": s["episodes"],
        "tag_rate_as_tagger": round(s.get("agent0_tag_rate", float("nan")), 3),
        "escape_rate_as_runner": round(s.get("agent0_escape_rate", float("nan")), 3),
        "mean_tag_time": round(s["mean_tag_time"], 2),
    }


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("models", nargs="+")
    ap.add_argument("--episodes", type=int, default=400)
    ap.add_argument("--layout", default="parkour_v1")
    ap.add_argument("--stochastic", action="store_true")
    ap.add_argument("--runner_speed", type=float, default=None, help="game default 5.3")
    ap.add_argument("--tagger_speed", type=float, default=None, help="game default 5.0")
    a = ap.parse_args()
    for m in a.models:
        r = evaluate(m, a.episodes, layout=a.layout, deterministic=not a.stochastic,
                     runner_speed=a.runner_speed, tagger_speed=a.tagger_speed)
        print("EVAL", json.dumps(r), flush=True)
