"""PPO self-play training: one shared policy plays both tagger and runner.

  .venv/bin/python train.py --name v1 --steps 5000000
  .venv/bin/python train.py --name v1 --steps 5000000 --resume   # continue latest
"""
import argparse
import os
import time

import torch
from stable_baselines3 import PPO
from stable_baselines3.common.callbacks import BaseCallback
from stable_baselines3.common.vec_env import VecMonitor

from common import ROOT, clear_stats, diff_stats, make_vec_env, read_stats, summarize


class TagStats(BaseCallback):
    """Logs Godot-side tag stats each rollout and saves checkpoints."""

    def __init__(self, stats_glob, run_dir, save_every):
        super().__init__()
        self.glob = stats_glob
        self.run_dir = run_dir
        self.save_every = save_every
        self.prev = {}
        self.next_save = save_every
        self.t0 = time.time()

    def _on_step(self):
        return True

    def _on_rollout_end(self):
        cur = read_stats(self.glob)
        d = diff_stats(cur, self.prev)
        if d.get("episodes", 0) > 0:
            s = summarize(d)
            self.prev = cur
            self.logger.record("tag/tag_rate", s["tag_rate"])
            self.logger.record("tag/mean_tag_time", s["mean_tag_time"])
            self.logger.record("tag/episodes", s["episodes"])
            for k in ("vsbot_tag_rate", "vsbot_escape_rate"):
                if k in s:
                    self.logger.record("tag/" + k, s[k])
            sps = self.num_timesteps / max(1e-6, time.time() - self.t0)
            vb = (f"vsbot tag {s['vsbot_tag_rate']:.2f} esc {s['vsbot_escape_rate']:.2f}  "
                  if "vsbot_tag_rate" in s and "vsbot_escape_rate" in s else "")
            if "runner_climbs_pm" in s:
                vb += ("pk/min T j{tagger_jumps_pm:.1f} c{tagger_climbs_pm:.1f} s{tagger_slides_pm:.1f} "
                       "R j{runner_jumps_pm:.1f} c{runner_climbs_pm:.1f} s{runner_slides_pm:.1f}  ").format(**s)
                for k in [k for k in s if k.endswith("_pm")]:
                    self.logger.record("parkour/" + k, s[k])
            print(f"[{self.num_timesteps:>9,}] tag_rate {s['tag_rate']:.3f}  "
                  f"mean_tag_time {s['mean_tag_time']:.2f}s  eps {s['episodes']}  "
                  f"{vb}sps {sps:,.0f}", flush=True)
        if self.num_timesteps >= self.next_save:
            self.next_save += self.save_every
            self.model.save(os.path.join(self.run_dir, f"ckpt_{self.num_timesteps}"))
            self.model.save(os.path.join(self.run_dir, "latest"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="v1")
    ap.add_argument("--steps", type=int, default=5_000_000)
    ap.add_argument("--n_parallel", type=int, default=4)
    ap.add_argument("--arenas", type=int, default=8)
    ap.add_argument("--speedup", type=int, default=40)
    ap.add_argument("--resume", action="store_true")
    ap.add_argument("--save_every", type=int, default=500_000)
    ap.add_argument("--layout", default="parkour_v1")
    ap.add_argument("--bot_frac", type=float, default=0.25)
    ap.add_argument("--flush_every", type=int, default=25)
    ap.add_argument("--runner_speed", type=float, default=None, help="game default 5.3")
    ap.add_argument("--tagger_speed", type=float, default=None, help="game default 5.0")
    ap.add_argument("--ent_coef", type=float, default=0.01)
    args = ap.parse_args()

    run_dir = ROOT / "runs" / args.name
    run_dir.mkdir(parents=True, exist_ok=True)
    stats_glob = str(run_dir / "stats_*.jsonl")
    clear_stats(stats_glob)
    torch.set_num_threads(4)

    env = make_vec_env(n_parallel=args.n_parallel, arenas=args.arenas, speedup=args.speedup,
                       stats_file=str(run_dir / "stats_{seed}.jsonl"), layout=args.layout,
                       opponent="self", flush_every=args.flush_every, bot_frac=args.bot_frac,
                       runner_speed=args.runner_speed, tagger_speed=args.tagger_speed)
    env = VecMonitor(env)
    print(f"agents (vec envs): {env.num_envs}  obs {env.observation_space}  act {env.action_space}")

    latest = run_dir / "latest.zip"
    if args.resume and latest.exists():
        model = PPO.load(latest, env=env, tensorboard_log=str(run_dir / "tb"))
        print("resumed from", latest)
    else:
        model = PPO(
            "MultiInputPolicy", env,
            n_steps=256,            # x num agents (56 with bot_frac .25) samples / rollout
            batch_size=env.num_envs * 256 // 4,
            n_epochs=5,
            learning_rate=3e-4,
            gamma=0.99,
            gae_lambda=0.95,
            clip_range=0.2,
            ent_coef=args.ent_coef,
            vf_coef=0.5,
            max_grad_norm=0.5,
            policy_kwargs=dict(net_arch=dict(pi=[256, 256], vf=[256, 256])),
            tensorboard_log=str(run_dir / "tb"),
            verbose=0,
        )
    cb = TagStats(stats_glob, str(run_dir), args.save_every)
    try:
        model.learn(total_timesteps=args.steps, callback=cb,
                    reset_num_timesteps=not args.resume, tb_log_name="ppo")
    finally:
        model.save(run_dir / "latest")
        print("saved", run_dir / "latest.zip")
        env.close()


if __name__ == "__main__":
    main()
