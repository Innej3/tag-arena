"""Watch a trained policy play (both sides) in a window, or play against it.

  .venv/bin/python watch.py runs/v1/latest.zip            # AI vs AI
  .venv/bin/python watch.py runs/v1/latest.zip --human    # you = agent 1 (WASD/arrows + space)
  .venv/bin/python watch.py runs/v1/latest.zip --bot      # AI vs scripted bot
"""
import argparse

from stable_baselines3 import PPO

from common import make_vec_env


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("model")
    ap.add_argument("--human", action="store_true")
    ap.add_argument("--bot", action="store_true")
    ap.add_argument("--speedup", type=float, default=1)
    ap.add_argument("--layout", default="parkour_v1")
    ap.add_argument("--stochastic", action="store_true")
    ap.add_argument("--record", help="write an mp4 here instead of playing live (uses $DISPLAY)")
    ap.add_argument("--seconds", type=float, default=30)
    ap.add_argument("--runner_speed", type=float, default=None, help="game default 5.3")
    ap.add_argument("--tagger_speed", type=float, default=None, help="game default 5.0")
    a = ap.parse_args()
    extra = {}
    frames_dir = None
    if a.record:
        import tempfile
        frames_dir = tempfile.mkdtemp(prefix="tagrec_")
        extra["record_dir"] = frames_dir
        extra["record_seconds"] = a.seconds
        a.speedup = min(a.speedup, 0.25)   # slow sim so software rendering keeps up
    if a.human:
        extra["human"] = 1
        extra["opponent"] = "bot"   # agent 1 is not policy-driven; human=1 makes it keyboard
    elif a.bot:
        extra["opponent"] = "bot"
    env = make_vec_env(n_parallel=1, arenas=1, speedup=a.speedup, port=13008,
                       show_window=True, layout=a.layout, runner_speed=a.runner_speed,
                       tagger_speed=a.tagger_speed, **extra)
    model = PPO.load(a.model, device="cpu")
    obs = env.reset()
    max_steps = int(a.seconds * 10) + 10 if a.record else 1 << 60   # 10 decisions / sim s
    try:
        for _ in range(max_steps):
            act, _ = model.predict(obs, deterministic=not a.stochastic)
            obs, _, _, _ = env.step(act)
    except (ConnectionError, BrokenPipeError, OSError, KeyboardInterrupt):
        pass
    finally:
        try:
            env.close()
        except Exception:
            pass
    if frames_dir:
        import shutil
        import subprocess
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", "30", "-i",
                        f"{frames_dir}/f_%05d.png", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                        "-crf", "23", a.record], check=True)
        shutil.rmtree(frames_dir)
        print("wrote", a.record)


if __name__ == "__main__":
    main()
