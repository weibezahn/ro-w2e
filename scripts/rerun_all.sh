#!/bin/bash
# Reruns experiments 20 to 27 in order, then 30_export_paper.jl (needs the paper/ folder, not in this repository).
# Run (repository root):  bash scripts/rerun_all.sh
set -e
for s in 20_baseline 21_risk_neutral 22_equal_cost 23_channels 24_removal_rules 25_robustness 26_gap_sized 27_archetypes; do
  echo "=== $s $(date +%H:%M:%S)"
  julia --threads auto --project=. scripts/$s.jl
done
echo "=== export $(date +%H:%M:%S)"
julia --threads auto --project=. scripts/30_export_paper.jl
echo "=== done $(date +%H:%M:%S)"
