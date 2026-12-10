# Fossil share of the energy of the waste burnt, from the KF26 national energy balance.
# Run:    julia --project=. scripts/06_process_fossil_share.jl   (after 00_download_data.jl fossil, then
#         powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook data\raw\fossil\kf26_national_energibalance.xlsx -OutDir data\raw\fossil\cells -AllSheets)
# Input:  data/raw/fossil/cells/*.csv
# Output: data/processed/fossil_share.csv (year,value), data/processed/waste_energy_balance.csv
using CSV, DataFrames

root = dirname(@__DIR__)
cells(year) = Dict(r.cell => r.value for r in eachrow(CSV.read(joinpath(root, "data", "raw", "fossil", "cells", "$year.csv"), DataFrame; types = String, missingstring = nothing)))

# Conversion sector row, columns 'Affald, ikke bionedbrydeligt' (fossil) and 'Affald, bionedbrydeligt' (biogenic), TJ; share = fossil / (fossil + biogenic). Held constant after 2050.
rows = DataFrame(year = Int[], fossil_TJ = Float64[], biogenic_TJ = Float64[], fossil_share = Float64[])
for y in 2015:2050
    c = cells(y)
    r = only(filter(k -> startswith(k, "B") && c[k] == "Konverteringssektor", collect(keys(c))))[2:end]
    @assert c["O4"] == "Affald, ikke bionedbrydeligt" && c["P4"] == "Affald, bionedbrydeligt" "unexpected column layout in sheet $y"
    f, b = -parse(Float64, c["O$r"]), -parse(Float64, c["P$r"])        # negative = input to the conversion sector
    push!(rows, (y, f, b, f / (f + b)))
end
CSV.write(joinpath(root, "data", "processed", "waste_energy_balance.csv"), rows)

share = Dict(r.year => r.fossil_share for r in eachrow(rows))
@assert all(abs(share[y] - 0.45) < 1e-3 for y in 2015:2017) && all(abs(share[y] - 0.58) < 1e-3 for y in 2022:2024)   # the note's historical values
out = DataFrame(year = 2026:2062, value = [share[min(y, 2050)] for y in 2026:2062])
CSV.write(joinpath(root, "data", "processed", "fossil_share.csv"), out)
println("fossil share of waste energy: 2026 $(round(share[2026]; digits = 3)), 2030 $(round(share[2030]; digits = 3)), 2035 $(round(share[2035]; digits = 3)), 2050 $(round(share[2050]; digits = 3))")
