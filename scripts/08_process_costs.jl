# Capture, transport and storage costs from the Danish Energy Agency datasheets (EUR of 2020).
# Run:    julia --project=. scripts/08_process_costs.jl   (after 00_download_data.jl plant, then
#         powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook data\raw\plant\dea_ccts_datasheets.xlsx -OutDir data\raw\plant\cells -AllSheets)
# Input:  data/raw/plant/cells/*.csv, data/params/base.toml
# Output: data/params/calibration/dea_costs.toml
using CSV, DataFrames, TOML, WtECCSTiming

root = dirname(@__DIR__)
cells(name) = Dict(r.cell => r.value for r in eachrow(CSV.read(joinpath(root, "data", "raw", "plant", "cells", name), DataFrame; types = String, missingstring = nothing)))
num(c, k) = parse(Float64, c[k])
function column_years(c, row, cols)                 # {year => column letter} of the year header row (central-estimate columns only)
    d = Dict{Int,String}()
    for col in cols; (v = tryparse(Float64, get(c, "$col$row", ""))) === nothing || (d[round(Int, v)] = col); end
    d
end
function at(c, row, hdr, year; cols = ("C", "D", "E", "F", "G"))   # linear interpolation between datasheet columns (header row `hdr`)
    ys = column_years(c, hdr, cols); known = sort(collect(keys(ys)))
    y0 = last(filter(<=(year), known)); y1 = first(filter(>=(year), known))
    v0, v1 = num(c, "$(ys[y0])$row"), num(c, "$(ys[y1])$row")
    y0 == y1 ? v0 : v0 + (v1 - v0) * (year - y0) / (y1 - y0)
end

small, large = cells("401.a_Post_comb_-_small_CHP.csv"), cells("401.b_Post_comb_-_Large_biomass.csv")
@assert startswith(small["B28"], "Specific investment") && startswith(large["B28"], "Specific investment") && startswith(small["B29"], "Fixed O&M") && startswith(small["B30"], "Variable O&M")
@assert startswith(small["B18"], "A3] CO2 capture rate") && num(small, "D18") == 90 && num(small, "E18") == 90 && num(small, "F18") == 95 && num(small, "G18") == 95
# Costs are interpolated linearly in time to 2026 between datasheet columns. Capture plant: mean per-unit cost of the small (401.a) and large (401.b) plant
# times capacity (90% of full-load emissions, t/h). Capture O&M: fixed O&M x capacity + variable O&M x mean captured tonnes 2030-2050.
# Terminal: 14,000 t (sheet 'co2 terminals'). Storage: offshore 5 Mt/y depleted field (451.3c), seven per-tonne items summed.
# Learning: constant rate reproducing the datasheet decline 2026 to 2050.
p = load_params(base_params_path())
t0 = p.first_year
spec(c, row) = at(c, row, 2, t0)
spec_inv = (spec(small, 28) + spec(large, 28)) / 2                # mill EUR per (tCO2/h)
spec_fix = (spec(small, 29) + spec(large, 29)) / 2
spec_var = (spec(small, 30) + spec(large, 30)) / 2                # EUR/t
em_per_h = (p.plant.capacity_el + p.plant.capacity_th) * WtECCSTiming.TJ_PER_MWH * (fossil_share(p, t0) * p.plant.emission_factor_fossil + (1 - fossil_share(p, t0)) * p.plant.emission_factor_biogenic)
capacity = 0.90 * em_per_h                                        # tCO2/h captured at full load, design capture rate 90%
tonnes = sum(co2_captured(p, y).total for y in 2030:2050) / 21
capex_capture = spec_inv * 1e6 * capacity
opex_capture = spec_fix * 1e6 * capacity + spec_var * tonnes

term = cells("co2_terminals.csv"); @assert startswith(term["B11"], "Investments, 14,000")
capex_transport = at(term, 11, 2, t0; cols = ("C", "D", "E")) * 14_000                    # columns 2020, 2030, 2050 (header row 2)

st = cells("451.3c_5_MTA_Offshore.csv")
rows = (13, 15, 16, 17, 18, 21, 22); @assert startswith(st["B13"], "Nominal investment") && startswith(st["B22"], "Post closure")
storage(year) = sum(at(st, r, 2, year) for r in rows)
opex_storage = storage(t0)

sp(c, row, y) = at(c, row, 2, y)
inv(y) = (sp(small, 28, y) + sp(large, 28, y)) / 2
learning_capex = -((inv(2050) / inv(t0))^(1 / (2050 - t0)) - 1)
learning_opex = -((storage(2050) / storage(t0))^(1 / (2050 - t0)) - 1)
# storage at other hub sizes (robustness variants): the same seven cost items for the 1 and 3 Mt/y offshore and the 3 Mt/y onshore datasheets
storage_of(file) = (c = cells(file); sum(at(c, r, 2, t0) for r in rows))
storage_offshore_1 = storage_of("451.3a_1_MTA_Offshore.csv")
storage_offshore_3 = storage_of("451.3b_3_MTA_Offshore_.csv")
storage_onshore_3 = storage_of("451.1b_3_MTA_Onshore.csv")

out = Dict("price_year" => 2020, "first_year" => t0, "capture_capacity_tCO2_per_h" => capacity, "full_load_emissions_tCO2_per_h" => em_per_h,
           "specific_investment_Meur_per_tph" => spec_inv, "specific_fixed_om_Meur_per_tph" => spec_fix, "variable_om_eur_per_t" => spec_var,
           "mean_captured_tonnes_2030_2050" => tonnes, "capex_capture" => capex_capture, "opex_capture" => opex_capture,
           "capex_transport" => capex_transport, "opex_storage" => opex_storage, "learning_capex" => learning_capex, "learning_opex" => learning_opex,
           "storage_offshore_1mta" => storage_offshore_1, "storage_offshore_3mta" => storage_offshore_3, "storage_onshore_3mta" => storage_onshore_3,
           "storage_2020_column_check" => sum(at(st, r, 2, 2020) for r in rows),
           "capture_rate_2030" => 0.90, "capture_rate_2040" => 0.95)
open(joinpath(root, "data", "params", "calibration", "dea_costs.toml"), "w") do io
    println(io, "# generated by scripts/08_process_costs.jl from the DEA datasheets (EUR of 2020); do not edit")
    TOML.print(io, out; sorted = true)
end
for (k, v) in sort(collect(out)); println(rpad(k, 36), v); end
