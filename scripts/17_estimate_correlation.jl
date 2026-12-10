# Correlation of the shocks of the EU ETS price and the electricity price (East Denmark), from monthly data.
# Run: julia --project=. scripts/17_estimate_correlation.jl
# Prerequisites: scripts/02_process_electricity.jl, scripts/16_calibrate_ets.jl
# Input: data/processed/el_monthly.csv, data/processed/eua_daily.csv
# Output: data/params/calibration/correlation_fit.toml
using CSV, DataFrames, Dates, Statistics, Printf, WtECCSTiming

root = dirname(@__DIR__)
el = CSV.read(joinpath(root, "data", "processed", "el_monthly.csv"), DataFrame)
el.month = Date.(el.month)
eua = CSV.read(joinpath(root, "data", "processed", "eua_daily.csv"), DataFrame)
eua.date = Date.(eua.date)

x = deseasonalize(log.(el.real), month.(el.month))
f = fit_ou(x, 1 / 12)
phi = exp(-f.κ / 12)
shock_el = DataFrame(month = el.month[2:end], e = x[2:end] .- phi .* x[1:end-1])

eua.ym = firstdayofmonth.(eua.date)
me = combine(groupby(sort(eua, :date), :ym), :price => last => :price)
sort!(me, :ym)
shock_ets = DataFrame(month = me.ym[2:end], s = diff(log.(me.price)))
# keep only consecutive months
ok = [Dates.value(b - a) <= 31 for (a, b) in zip(me.ym[1:end-1], me.ym[2:end])]
shock_ets = shock_ets[ok, :]

j = innerjoin(shock_el, shock_ets; on = :month)
function corr_in(sub, label)
    r = cor(sub.e, sub.s); n = nrow(sub)
    @printf("%-22s n=%3d  correlation %.3f (se %.3f)\n", label, n, r, (1 - r^2) / sqrt(n - 1))
    (r = r, se = (1 - r^2) / sqrt(n - 1), n = n)
end
head = corr_in(j[year.(j.month) .>= 2018, :], "2018-2026 (headline)")
all12 = corr_in(j, "2012-2026")
ex = corr_in(j[(year.(j.month) .>= 2018) .& ((year.(j.month) .< 2021) .| (year.(j.month) .> 2023)), :], "2018-2026 excl. 2021-23")
early = corr_in(j[year.(j.month) .< 2018, :], "2012-2017")

open(joinpath(root, "data", "params", "calibration", "correlation_fit.toml"), "w") do io
    println(io, "# Correlation of monthly shocks of the ETS price and the electricity price (scripts/17_estimate_correlation.jl)")
    println(io, "corr_ets_el = $(head.r)\nse = $(head.se)\nn = $(head.n)\nsample_from = \"2018-01-01\"")
    println(io, "corr_2012_2026 = $(all12.r)\ncorr_excl_2021_2023 = $(ex.r)\ncorr_2012_2017 = $(early.r)")
end
