# Real risk-free rate and HICP deflator (2026 = 1) from the ECB files.
# Run:    julia --project=. scripts/01_process_rates.jl   (after 00_download_data.jl ecb)
# Input:  data/raw/ecb/yc_spot_latest.csv, yc_forward_latest.csv, spf_hicp_longterm.csv, hicp_index_monthly.csv
# Output: data/processed/real_riskfree.csv, hicp_ea.csv (year,value), rates_notes.txt

using CSV, DataFrames, Dates, Statistics, Printf

const RAW = joinpath(dirname(@__DIR__), "data", "raw", "ecb")
const OUT = joinpath(dirname(@__DIR__), "data", "processed")
mkpath(OUT)
const BASE_YEAR, LAST_YEAR, PROJECT_YEARS = 2026, 2062, 23   # 3 years of construction (DEA 401.b) + 20 years of operation (setting, see data/params/base.toml); series run to 2062 so that the 25-year variant is covered

maturity_dict(df) = Dict(parse(Int, match(r"_(\d+)Y$", r.DATA_TYPE_FM).captures[1]) => r.OBS_VALUE / 100 for r in eachrow(df))
S = maturity_dict(CSV.read(joinpath(RAW, "yc_spot_latest.csv"), DataFrame))          # spot, continuous compounding
F = maturity_dict(CSV.read(joinpath(RAW, "yc_forward_latest.csv"), DataFrame))       # instantaneous forward
curve_date = Date(first(CSV.read(joinpath(RAW, "yc_spot_latest.csv"), DataFrame).TIME_PERIOD))
t0 = year(curve_date) + (dayofyear(curve_date) - 1) / 365

spf = CSV.read(joinpath(RAW, "spf_hicp_longterm.csv"), DataFrame)
π_lt = last(spf.OBS_VALUE) / 100
spf_period = last(spf.TIME_PERIOD)
π_cont = log(1 + π_lt)

spot(m) = m < 1 ? S[1] : m >= 30 ? S[30] : (lo = floor(Int, m); w = m - lo; S[lo] * (1 - w) + S[min(lo + 1, 30)] * w)
cum(m) = m <= 0 ? 0.0 : m <= 30 ? spot(m) * m : S[30] * 30 + F[30] * (m - 30)        # beyond 30 years: constant forward
function avg_forward(τ)
    s = max(τ - t0, 0.0)
    e = τ + PROJECT_YEARS - t0
    return (cum(e) - cum(s)) / (e - s)
end
real_rate(τ) = exp(avg_forward(τ) - π_cont) - 1

years = BASE_YEAR:LAST_YEAR
rf = DataFrame(year = collect(years), value = [real_rate(τ) for τ in years])
CSV.write(joinpath(OUT, "real_riskfree.csv"), rf)

# deflator
h = CSV.read(joinpath(RAW, "hicp_index_monthly.csv"), DataFrame; types = Dict(:TIME_PERIOD => String))
h.year = [parse(Int, first(split(t, "-"))) for t in h.TIME_PERIOD]
ann = combine(groupby(h, :year), :OBS_VALUE => mean => :idx, nrow => :months)
ann = ann[ann.months .== 12, :]                                                      # complete years only
last_obs = maximum(ann.year)
idx = Dict(ann.year .=> ann.idx)
for y in (last_obs + 1):LAST_YEAR
    idx[y] = idx[y - 1] * (1 + π_lt)                                                  # no observations: long-term expectation
end
defl = DataFrame(year = collect(2010:LAST_YEAR), value = [idx[y] / idx[BASE_YEAR] for y in 2010:LAST_YEAR])
CSV.write(joinpath(OUT, "hicp_ea.csv"), defl)

open(joinpath(OUT, "rates_notes.txt"), "w") do io
    println(io, "ECB AAA yield curve of $curve_date (Svensson, continuous compounding); SPF long-term HICP expectation $(round(100π_lt; digits = 3))% ($spf_period).")
    println(io, "Real risk-free rate for investment year t: average forward rate over [t, t+$PROJECT_YEARS] minus inflation, annual compounding.")
    println(io, "Deflator: euro area HICP annual average to $last_obs (2015=100); from $(last_obs + 1) the long-term expectation; rescaled to $BASE_YEAR = 1.")
end

@printf("curve %s | SPF long-term inflation %s: %.3f%% | t0 = %.3f\n", curve_date, spf_period, 100π_lt, t0)
println("real risk-free (investment years): ", join([@sprintf("%d: %.3f%%", r.year, 100r.value) for r in eachrow(rf[rf.year .<= 2036, :])], "  "))
println("deflator (2026 = 1): ", join([@sprintf("%d: %.4f", y, defl.value[findfirst(==(y), defl.year)]) for y in (2022, 2023, 2024, 2025, 2026, 2030, 2062)], "  "))
println("HICP complete years: $(minimum(ann.year))-$last_obs; written to $OUT")
