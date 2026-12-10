# Danish CO2e emissions tax for quota-covered plants, in real 2026 EUR per tonne CO2.
# Run:    julia --project=. scripts/04_process_co2_tax.jl   (after 00_download_data.jl ecb tax)
# Input:  data/raw/ecb/fx_dkk_per_eur.csv, data/raw/tax/svmn_co2_afgiftsloven_rates.html; act rates typed in below (data/raw/tax/co2e_emissions_tax_act_244001.pdf)
# Output: data/processed/tax_co2.csv (year,value)
using CSV, DataFrames, Printf

root = dirname(@__DIR__)
const RATES_2015 = Dict(2025 => 71.2, 2026 => 128.1, 2027 => 185.0, 2028 => 241.9, 2029 => 298.9)    # DKK/t, 2015 level
const RATE_2030_ON = 355.8
const WASTE_2015, WASTE_2026 = 711.6, 860.3                                                       # DKK/t, non-biodegradable waste

html = read(joinpath(root, "data", "raw", "tax", "svmn_co2_afgiftsloven_rates.html"), String)
occursin("Ikke bionedbrydeligt affald", html) && occursin("711,6", html) && occursin("860,3", html) ||
    error("the saved rate table does not contain the waste rates used for the indexation")
index = WASTE_2026 / WASTE_2015

fx_df = CSV.read(joinpath(root, "data", "raw", "ecb", "fx_dkk_per_eur.csv"), DataFrame; types = Dict(:TIME_PERIOD => String))
fx = last(fx_df.OBS_VALUE)

rate_2015(y) = y < 2025 ? 0.0 : y >= 2030 ? RATE_2030_ON : RATES_2015[y]
out = DataFrame(year = 2026:2062, value = [rate_2015(y) * index / fx for y in 2026:2062])
CSV.write(joinpath(root, "data", "processed", "tax_co2.csv"), out)
@printf("index factor %.4f, fx %.4f DKK/EUR; tax 2026 %.2f DKK = %.2f EUR, 2027 %.2f EUR, 2030 onwards %.2f EUR/t (2026 prices)\n",
        index, fx, 128.1 * index, out.value[1], out.value[2], out.value[5])
