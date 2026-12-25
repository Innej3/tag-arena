#!/bin/sh
# Headless tests: arena/obs invariants + bot-vs-bot match through main.tscn.
cd "$(dirname "$0")/.." || exit 1
G="${GODOT:-$HOME/Downloads/Godot_v4.5.1-stable_linux.x86_64}"
fail=0
out=$(timeout 120 "$G" --headless --path game -s res://tests/test_arena.gd 2>&1)
echo "$out" | grep -E "TEST|SCRIPT ERROR|ERROR" | head -20
echo "$out" | grep -q "TEST OK" || fail=1
out=$(timeout 120 "$G" --headless --path game -s res://tests/test_mechanics.gd 2>&1)
echo "$out" | grep -E "PASS|FAIL|MECHANICS|SCRIPT ERROR" | head -20
echo "$out" | grep -q "MECHANICS OK" || fail=1
out=$(timeout 120 ./tag.x86_64 --headless --arenas=4 --opponent=bots --speedup=40 --quit_after=100 2>&1)
echo "$out" | grep -E "FINAL_STATS|SCRIPT ERROR" | head -5
echo "$out" | grep -q "FINAL_STATS" || fail=1
[ $fail -eq 0 ] && echo "ALL TESTS PASSED" || { echo "TESTS FAILED"; exit 1; }
