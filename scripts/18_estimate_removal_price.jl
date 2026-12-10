# Volatility, trend and co-movement of the removal-unit price from the CORCX index observations.
# Run: julia --project=. scripts/18_estimate_removal_price.jl
# Input: data/processed/corcx_observations.csv (hand-transcribed, provenance in data/raw/MANIFEST.csv)
# Output: data/params/calibration/removal_price_fit.toml
using CSV, DataFrames, Statistics, Printf

root = dirname(@__DIR__)
d = CSV.read(joinpath(root, "data", "processed", "corcx_observations.csv"), DataFrame)
t = d.month_index ./ 12; x = log.(d.corcx_eur_per_t)
r = diff(x); dt = diff(t)
n = length(r)
sigma = sqrt(sum(r .^ 2) / sum(dt)); se_sigma = sigma / sqrt(2n)
T = t[end] - t[1]
drift = (x[end] - x[1]) / T; se_drift = sigma / sqrt(T)
# consecutive monthly changes (no gaps): Jul-Aug-Sep-Oct 2026 give three monthly pairs
npairs = count(==(1), diff(d.month_index))
@assert npairs == 3 "the critical value below is for three pairs (1 degree of freedom)"
tcrit = 12.706                                       # 5% two-sided, 1 degree of freedom (n = 3 pairs)
rcrit = tcrit / sqrt(npairs - 2 + tcrit^2)
@printf("n = %d changes, T = %.2f years: sigma = %.3f (se %.3f); drift = %.3f per year (se %.3f, t = %.2f)\n", n, T, sigma, se_sigma, drift, se_drift, drift / se_drift)
@printf("monthly pairs %d: a correlation is detectable only above %.3f in absolute value\n", npairs, rcrit)
open(joinpath(root, "data", "params", "calibration", "removal_price_fit.toml"), "w") do io
    println(io, "# Removal-unit price (CORCX index) from six observations, scripts/18_estimate_removal_price.jl")
    println(io, "sigma = $sigma\nse_sigma = $se_sigma\nn_changes = $n\nyears = $T")
    println(io, "drift = $drift\nse_drift = $se_drift\nt_drift = $(drift / se_drift)")
    println(io, "monthly_pairs = $npairs\ncritical_correlation = $rcrit")
end
