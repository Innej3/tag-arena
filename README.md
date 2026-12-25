# Tag Arena: multi-agent reinforcement learning in a parkour tag game

Two agents play tag in a 3D arena built in Godot. The arena has walls you can climb or vault,
bars you slide under, crates you hop and ice. A single neural-network policy controls
**both** the tagger and the runner. It was trained from scratch by self-play: it plays
against itself and learns from the outcomes.

| parkour_v1 | parkour_v2 |
|---|---|
| ![parkour_v1](docs/demo_parkour_v1.gif) | ![parkour_v2](docs/demo_parkour_v2.gif) |

Red is the tagger and blue is the runner. Full clips: [parkour_v1](docs/demo_parkour_v1.mp4),
[parkour_v2](docs/demo_parkour_v2.mp4).

## The game

- **Roles** are assigned at random each round. A tag (within 1.0 m horizontally and 1.5 m
  vertically) wins it for the tagger. Surviving 18 s wins it for the runner.
- **Speeds:** the tagger runs at 5.0 m/s and the runner at 5.15 m/s, so the runner is slightly faster.
- **Moves:**
  - jump
  - climb or vault walls up to 2.3 m (jump while pushing into the wall)
  - slide under 1 m bars (a short slide that slows down)
  - crouch
- Landing from a jump costs 0.25 s of reduced speed.
- **Maps:**
  - **parkour_v1:** a central deck with a ramp, climbable walls, bar gates, pillars and ice.
  - **parkour_v2:** walls split the arena into four quadrants. Each wall mixes a climbable
    section, a slide-under bar and a section too tall to climb, so crossing quadrants means
    taking a parkour shortcut or running around through the doorways.

## How it learns

- **Algorithm:** PPO (Stable-Baselines3) with one shared policy and a role flag in the
  observation. It trained for 40M steps across 56 agents in 4 Godot processes running at 40x
  real time, alternating between the two maps.
- **Observation (75 values):**
  - its own state and the opponent's relative position, velocity and line of sight
  - the time left
  - movement state flags
  - 48 distance rays (16 directions × knee, chest and head height). The pattern of hits
    tells the agent the obstacle type: crate, bar, climbable wall or solid wall.
- **Action (4 continuous values):** move x, move z, jump and slide. Decisions are made at 10 Hz.
- **Reward:** zero-sum. A tag gives +1 to the tagger and −1 to the runner, a timeout the
  reverse, and a small shaping term rewards the tagger for closing the distance.
- **Checks:** 25% of training arenas pit the policy against scripted bots, giving a live
  sanity metric. Headless tests cover the game rules and each parkour move.

## Results (final policy, 400 rounds per map vs scripted bots)

| map | tagger: tag rate | scripted-bot tagger | runner: escape rate | scripted-bot runner |
|---|---:|---:|---:|---:|
| parkour_v1 | **85.5%** | 73% | 25.5% | 27% |
| parkour_v2 | **53.7%** | 18% | 42.4% | 82% |

- **The tagger is clearly stronger than the hand-written chaser,** most of all on the harder
  quadrant map, where it uses climbs (about 6 per minute) to cut through walls.
- **The runner is the weaker role.** Instead of using parkour to flee, it found an emergent
  strategy: get an obstacle between itself and the tagger and mirror its moves until the
  clock runs out. It's the same thing kids do round a table.
- In self-play the tagger wins about 55% of rounds.

### Exploits found and closed along the way

- **Slide spam.** Sliding used to be a speed boost, so the agents held slide on 95–99% of
  decisions. Slides now only carry momentum and are slower than running on open ground.
- **Jump dodge.** The top of a jump (1.225 m) was above the 1.2 m vertical tag range, so
  hopping made an agent briefly untaggable. The tag range is now 1.5 m, and landing lag makes
  hopping slower than running.
- **Map overfitting.** A policy trained only on parkour_v1 collapsed on parkour_v2. Training
  alternates between both maps.

## Run it

Requires Godot 4.5 and Python 3.11.

```
uv venv -p 3.11 .venv && uv pip install -p .venv/bin/python stable-baselines3==2.3.2 godot-rl==0.8.2 torch
export GODOT=/path/to/Godot_v4.5.1-stable_linux.x86_64

.venv/bin/python watch.py models/v5_40M.zip --runner_speed 5.15                         # AI vs AI (V = camera)
.venv/bin/python watch.py models/v5_40M.zip --runner_speed 5.15 --human                 # you vs AI: WASD, Space, Shift
.venv/bin/python eval.py  models/v5_40M.zip --runner_speed 5.15 --layout parkour_v2     # score vs scripted bots
.venv/bin/python train.py --name run1 --steps 40000000 --layout parkour_v1,parkour_v2 --runner_speed 5.15
sh tools/test.sh                                                                         # headless tests
```

The humanoid character and its 8 animations are generated in code with Blender
(`art/make_character.py`). The Godot RL Agents plugin lives in `game/addons/`.
