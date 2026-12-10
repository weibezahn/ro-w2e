# OU calibration of the log real electricity price (DK2, monthly) and its current state y0.
# Run: julia --project=. scripts/15_calibrate_electricity.jl
# Prerequisites: scripts/02_process_electricity.jl, scripts/03_process_af26.jl
# Input: data/processed/el_monthly.csv, data/processed/price_el.csv
# Output: data/params/calibration/electricity_fit.toml (copied into data/params/base.toml)
using CSV, DataFrames, Dates, Statistics, Printf, WtECCSTiming
root = dirname(@__DIR__)
d = CSV.read(joinpath(root, "data", "processed", "el_monthly.csv"), DataFrame)
d.month = Date.(d.month)
function run(sub, label)
    x = deseasonalize(log.(sub.real), month.(sub.month))
    f = fit_ou(x, 1 / 12)
    @printf("%-22s n=%3d  kappa=%.3f (se %.3f)  half-life %.2f y  theta=%.3f (price %.1f)  sigma=%.3f (se %.3f)  stat.sd=%.3f\n",
            label, f.n, f.κ, f.se_κ, half_life(f), f.θ, exp(f.θ), f.σ, f.se_σ, stationary_sd(f))
    f
end
f = run(d, "full 2010-2026")
run(d[year.(d.month) .<= 2020, :], "2010-2020")
run(d[year.(d.month) .>= 2015, :], "2015-2026")
run(d[(year.(d.month) .< 2021) .| (year.(d.month) .> 2023), :], "excl. 2021-2023")

# current state: the mean real price (weighted by the number of price records) of the last 12 months against the expected price of the first model
# year (price_el.csv); the model price in the first year is  m(t0) · exp(y0)
ref = CSV.read(joinpath(root, "data", "processed", "price_el.csv"), DataFrame)
ref_price = ref.value[1]
last12 = d[end-11:end, :]
trailing = sum(last12.real .* last12.n) / sum(last12.n)
y0 = log(trailing / ref_price)
@printf("trailing 12-month mean real price %.1f EUR/MWh (%s to %s); expected price %d: %.1f; y0 = %.3f\n",
        trailing, first(last12.month), last(last12.month), ref.year[1], ref_price, y0)

mkpath(joinpath(root, "data", "params", "calibration"))
open(joinpath(root, "data", "params", "calibration", "electricity_fit.toml"), "w") do io
    println(io, "# OU fit of log real electricity price, monthly, deseasonalised, full sample 2010-2026 (scripts/15_calibrate_electricity.jl)")
    println(io, "kappa = $(f.κ)\ntheta_log = $(f.θ)\nsigma = $(f.σ)\nse_kappa = $(f.se_κ)\nse_sigma = $(f.se_σ)\nn = $(f.n)")
    println(io, "# current state: log of (mean real price (weighted by the number of price records) of the last 12 months / expected price of the first model year)")
    println(io, "y0 = $y0\ntrailing_mean_price = $trailing\nreference_price = $ref_price\nlast_month = \"$(last(last12.month))\"")
end
