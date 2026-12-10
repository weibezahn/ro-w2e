# Free CO2 allowances of the plant: share of the 2025 allocation received in each year.
# Run:    julia --project=. scripts/05_process_free_allowances.jl   (no input files; rules typed in from data/raw/tax/kefm_klimastatus2024_affaldsforbraending.pdf)
# Output: data/processed/free_allowance_share.csv (year,value)
using CSV, DataFrames

root = dirname(@__DIR__)
share(y) = y <= 2030 ? 1.0 : 0.0
CSV.write(joinpath(root, "data", "processed", "free_allowance_share.csv"), DataFrame(year = 2026:2062, value = share.(2026:2062)))
println("free allowance share: 1.0 in 2026-2030, 0 from 2031")
