# Expected paths of the electricity price and the EU ETS price from the Danish Energy Agency's AF26, in real 2026 EUR.
# Run:    julia --project=. scripts/03_process_af26.jl   (after 00_download_data.jl ens ecb and extract_excel_cells.ps1 on the two AF26 workbooks)
# Input:  data/raw/ens/af26_elpriser/Elpriser_-_Danmark.csv, data/raw/ens/af26_public/CO2-kvotepris.csv, data/raw/ecb/fx_dkk_per_eur.csv
# Output: data/processed/price_el.csv, price_ets.csv (year,value; EUR/MWh and EUR/tCO2), price_paths_notes.txt

using CSV, DataFrames, Printf

const ROOT = dirname(@__DIR__)
const OUT = joinpath(ROOT, "data", "processed")
const LAST_YEAR = 2062

cells(path) = Dict(r.cell => r.value for r in eachrow(CSV.read(path, DataFrame; types = String, missingstring = nothing)))
num(d, c) = parse(Float64, d[c])

fx_df = CSV.read(joinpath(ROOT, "data", "raw", "ecb", "fx_dkk_per_eur.csv"), DataFrame; types = Dict(:TIME_PERIOD => String))
fx = last(fx_df.OBS_VALUE)
fx_date = last(fx_df.TIME_PERIOD)

# ---- electricity
el = cells(joinpath(ROOT, "data", "raw", "ens", "af26_elpriser", "Elpriser_-_Danmark.csv"))
@assert startswith(el["B6"], "2026-DKK/MWh") "unit of the electricity sheet changed: $(el["B6"])"
@assert el["B9"] == "Spot" && startswith(el["B11"], "Østdanmark") "row layout of the electricity sheet changed"
years_el = [Int(num(el, c * "6")) for c in ("C", "D", "E")]
@assert years_el == [2030, 2035, 2050] "years of the electricity sheet changed: $years_el"
dkk_el = [num(el, c * "11") for c in ("C", "D", "E")]
function el_path(y)
    y <= 2030 && return dkk_el[1]
    y <= 2035 && return dkk_el[1] + (dkk_el[2] - dkk_el[1]) * (y - 2030) / 5
    y <= 2050 && return dkk_el[2] + (dkk_el[3] - dkk_el[2]) * (y - 2035) / 15
    return dkk_el[3]
end
price_el = DataFrame(year = 2026:LAST_YEAR, value = [el_path(y) / fx for y in 2026:LAST_YEAR])
CSV.write(joinpath(OUT, "price_el.csv"), price_el)

# ---- ETS
co2 = cells(joinpath(ROOT, "data", "raw", "ens", "af26_public", "CO2-kvotepris.csv"))
@assert occursin("2026-priser", co2["B3"]) && co2["B4"] == "ETS1" "layout of the CO2 sheet changed: $(co2["B3"]) / $(co2["B4"])"
cols = [c for c in ("C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "AA")]
yrs = [Int(num(co2, c * "3")) for c in cols]
@assert yrs == collect(2026:2050) "years of the CO2 sheet changed"
ets_dkk = Dict(y => num(co2, c * "4") for (y, c) in zip(yrs, cols))
g = (ets_dkk[2050] / ets_dkk[2040])^(1 / 10) - 1                                       # 2040-2050 average growth
for y in 2051:LAST_YEAR
    ets_dkk[y] = ets_dkk[y - 1] * (1 + g)
end
price_ets = DataFrame(year = 2026:LAST_YEAR, value = [ets_dkk[y] / fx for y in 2026:LAST_YEAR])
CSV.write(joinpath(OUT, "price_ets.csv"), price_ets)

open(joinpath(OUT, "price_paths_notes.txt"), "w") do io
    println(io, "Electricity: AF26 spot DK2 $(dkk_el) DKK/MWh (2030, 2035, 2050; 2026 prices), linear between, flat before 2030 and after 2050.")
    println(io, "ETS: Finansministeriet ETS1 via AF26, DKK/t 2026 prices 2026-2050; 2051-2062 at the 2040-2050 growth rate of $(round(100g; digits = 2))% a year.")
    println(io, "DKK per EUR $fx ($fx_date, ECB reference rate).")
end
@printf("fx %.4f (%s)\n", fx, fx_date)
println("electricity EUR/MWh 2026-2030: ", round(price_el.value[1], digits = 1), "  2035: ", round(price_el.value[price_el.year .== 2035][1], digits = 1), "  2050: ", round(price_el.value[price_el.year .== 2050][1], digits = 1))
@printf("ETS EUR/t 2026: %.1f  2030: %.1f  2040: %.1f  2050: %.1f  2062: %.1f  (growth beyond 2050: %.2f%%/yr)\n", [price_ets.value[price_ets.year .== y][1] for y in (2026, 2030, 2040, 2050, 2062)]..., 100g)
