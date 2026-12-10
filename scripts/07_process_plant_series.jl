# Utilisation and CO2 capture rate of the plant, 2026-2062 (assumptions bounded by sources; see data/params/base.toml).
# Run:    julia --project=. scripts/07_process_plant_series.jl   (no input files)
# Output: data/processed/utilization.csv, capture_rate.csv (year,value)
using CSV, DataFrames

root = dirname(@__DIR__)
cap = 1 - 21 / 365
util(y) = y >= 2030 ? cap : 0.90 + (cap - 0.90) * (y - 2025) / 5
out = joinpath(root, "data", "processed")
CSV.write(joinpath(out, "utilization.csv"), DataFrame(year = 2026:2062, value = util.(2026:2062)))
cap_rate(y) = y <= 2030 ? 0.90 : y >= 2040 ? 0.95 : 0.90 + 0.05 * (y - 2030) / 10
CSV.write(joinpath(out, "capture_rate.csv"), DataFrame(year = 2026:2062, value = cap_rate.(2026:2062)))
println("utilisation: $(round(util(2026); digits = 4)) in 2026 to $(round(cap; digits = 4)) from 2030; capture rate 0.90 to 2030, 0.95 from 2040")
