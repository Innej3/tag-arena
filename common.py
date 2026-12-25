"""Shared helpers: launching the Godot env and reading Godot-side stats."""
import glob
import json
import os
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent
ENV_PATH = str(ROOT / "tag.x86_64")


def make_vec_env(n_parallel=4, arenas=8, speedup=40, seed=0, port=11008,
                 show_window=False, stats_file=None, **game_args):
    """godot_rl SB3 VecEnv. Every --key=value in game_args goes to the game."""
    from godot_rl.wrappers.stable_baselines_wrapper import StableBaselinesGodotEnv
    kw = dict(arenas=arenas, **{k: v for k, v in game_args.items() if v is not None})
    if stats_file:
        kw["stats_file"] = stats_file
    return StableBaselinesGodotEnv(
        env_path=ENV_PATH, n_parallel=n_parallel, seed=seed, port=port,
        show_window=show_window, speedup=speedup, **kw)


def read_stats(pattern):
    """Sum the latest cumulative row of every stats file matching pattern."""
    tot = {}
    for path in glob.glob(pattern):
        last = None
        with open(path) as f:
            for line in f:
                line = line.strip()
                if line:
                    try:
                        last = json.loads(line)
                    except json.JSONDecodeError:
                        pass  # partially written line
        if last:
            for k, v in last.items():
                if k != "t_ms":
                    tot[k] = tot.get(k, 0) + v
    return tot


def diff_stats(new, old):
    return {k: new.get(k, 0) - old.get(k, 0) for k in new}


def summarize(d):
    ep = max(1, d.get("episodes", 0))
    tags = d.get("tags", 0)
    out = {
        "episodes": d.get("episodes", 0),
        "tag_rate": tags / ep,
        "mean_tag_time": d.get("tag_time_sum", 0) / max(1, tags),
    }
    if d.get("p_tagger_eps"):
        out["agent0_tag_rate"] = d["p_tagger_tags"] / d["p_tagger_eps"]
    if d.get("p_runner_eps"):
        out["agent0_escape_rate"] = d["p_runner_escapes"] / d["p_runner_eps"]
    if d.get("b_tagger_eps"):
        out["vsbot_tag_rate"] = d["b_tagger_tags"] / d["b_tagger_eps"]
    if d.get("b_runner_eps"):
        out["vsbot_escape_rate"] = d["b_runner_escapes"] / d["b_runner_eps"]
    # parkour actions per minute of play, policy agents only
    for role, k in (("tagger", "pk_t_"), ("runner", "pk_r_")):
        mins = d.get(k + "secs", 0) / 60.0
        if mins > 0:
            for a in ("jumps", "climbs", "slides"):
                out[f"{role}_{a}_pm"] = d.get(k + a, 0) / mins
    return out


def clear_stats(pattern):
    for p in glob.glob(pattern):
        os.remove(p)
