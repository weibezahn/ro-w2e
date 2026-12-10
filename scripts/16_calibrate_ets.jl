# EU ETS price volatility from EEX primary-market auction clearing prices.
# Run: julia --project=. scripts/16_calibrate_ets.jl
# Prerequisites: scripts/00_download_data.jl eex, then scripts/extract_eex.ps1 (cell tables in data/raw/eex/cells); scripts/03_process_af26.jl
# Input: data/raw/eex/cells/*.csv, data/processed/price_ets.csv
# Output: data/processed/eua_daily.csv and data/params/calibration/ets_fit.toml (copied into data/params/base.toml)
using CSV, DataFrames, Dates, Statistics, TOML, Printf, WtECCSTiming

root = dirname(@__DIR__)
cells = joinpath(root, "data", "raw", "eex", "cells")
excel_date(x) = Date(1899, 12, 30) + Day(floor(Int, x))

function read_year(dir)
    f = joinpath(dir, isfile(joinpath(dir, "Primary_Market_Auction.csv")) ? "Primary_Market_Auction.csv" : "EU_ETS1.csv")
    c = CSV.read(f, DataFrame; types = String, missingstring = nothing)
    col(s) = String(match(r"^[A-Z]+", s).match)
    rw(s) = parse(Int, match(r"\d+", s).match)
    d = Dict((col(r.cell), rw(r.cell)) => r.value for r in eachrow(c))
    # the layout changed over the years: find the header row and the columns by their titles
    hdr = only(filter(r -> any(v -> v == "Date", (get(d, (cl, r), "") for cl in ("A", "B", "C"))), 1:12))
    title(cl) = get(d, (cl, hdr), "")
    cols = unique(cl for ((cl, r), _) in d if r == hdr)
    cdate = only(filter(cl -> title(cl) == "Date", cols))
    ccontract = only(filter(cl -> title(cl) == "Contract", cols))
    cprice = only(filter(cl -> startswith(title(cl), "Auction Price"), cols))
    cstatus = filter(cl -> title(cl) == "Status", cols)
    rows = sort(unique(r for (_, r) in keys(d) if r > hdr))
    out = DataFrame(date = Date[], contract = String[], status = String[], price = Float64[])
    for r in rows
        (haskey(d, (cdate, r)) && haskey(d, (cprice, r)) && !isempty(d[(cprice, r)]) && !isempty(d[(cdate, r)])) || continue
        push!(out, (excel_date(parse(Float64, d[(cdate, r)])), get(d, (ccontract, r), ""),
                    isempty(cstatus) ? "successful" : get(d, (only(cstatus), r), ""), parse(Float64, d[(cprice, r)])))
    end
    return out
end
YEARS = 2012:2026
raw = reduce(vcat, [read_year(joinpath(cells, string(y))) for y in YEARS])
# allowances of the second (T2PA, 2012) and third (T3PA) trading period; aviation allowances (EAA*) are excluded
eua = raw[(raw.contract .∈ Ref(("T2PA", "T3PA"))) .& (raw.status .== "successful"), :]
daily = combine(groupby(eua, :date), :price => mean => :price, nrow => :n)
sort!(daily, :date)
CSV.write(joinpath(root, "data", "processed", "eua_daily.csv"), select(daily, :date, :price))
@printf("%d auctions, %d trading days, %s to %s, price %.1f to %.1f (last %.1f)\n", nrow(eua), nrow(daily), first(daily.date), last(daily.date),
        minimum(daily.price), maximum(daily.price), last(daily.price))
println("auction days per year: ", join(["$y:$(count(==(y), year.(daily.date)))" for y in YEARS], " "))
println("yearly mean price: ", join([@sprintf("%d:%.1f", y, mean(daily.price[year.(daily.date) .== y])) for y in YEARS], " "))

# volatility of log returns between consecutive observations (irregular dates): sum(r^2) / sum(dt)
function realised(d)
    r = diff(log.(d.price)); dt = [Dates.value(b - a) / 365 for (a, b) in zip(d.date[1:end-1], d.date[2:end])]
    σ = sqrt(sum(r .^ 2) / sum(dt))
    (σ = σ, se = σ / sqrt(2 * length(r)), n = length(r))             # normal returns: relative standard error 1/sqrt(2n)
end
# month-end prices (last trading day of each month) and monthly means on a calendar grid, and the Brownian fit
bymonth(d) = transform(d, :date => ByRow(x -> Date(year(x), month(x), 1)) => :month)
monthly_end(d) = sort!(combine(groupby(bymonth(d), :month), :price => last => :price), :month)
monthly_mean(d) = sort!(combine(groupby(bymonth(d), :month), :price => mean => :price), :month)
function brown(d; mean_prices = false)
    m = mean_prices ? monthly_mean(d) : monthly_end(d)
    f = fit_brownian(log.(m.price), 1 / 12)
    (σ = f.σ, se = f.se_σ, n = f.n)
end
function varratio(d, k)
    x = log.(monthly_end(d).price)
    var(x[(k + 1):end] .- x[1:(end - k)]) / (k * var(diff(x)))
end

variants = [("2012-2026 (full)", daily), ("2018-2026 (after the MSR reform)", daily[daily.date .>= Date(2018, 1, 1), :]), ("2020-2026", daily[daily.date .>= Date(2020, 1, 1), :]), ("2021-2026", daily[daily.date .>= Date(2021, 1, 1), :]),
            ("2023-2026", daily[daily.date .>= Date(2023, 1, 1), :]),
            ("excl. 2022", daily[year.(daily.date) .!= 2022, :]), ("2020-2025 (complete years)", daily[daily.date .< Date(2026, 1, 1), :])]
println("\nsample                       month-end vol (se)        daily-return vol (se)      monthly-mean vol (se)")
for (nm, d) in variants
    b, a, c = brown(d), realised(d), brown(d; mean_prices = true)
    @printf("%-28s %.3f (%.3f) n=%3d     %.3f (%.3f) n=%4d     %.3f (%.3f)\n", nm, b.σ, b.se, b.n, a.σ, a.se, a.n, c.σ, c.se)
end
# Headline sample: from 2018. The variance of monthly changes before 2018 (prices of 3-8 EUR/t, before the market stability reserve
# reform of 2018-2019) is 2.7 times that of 2018-2026 (variance ratio printed below), a break; all years are used for the test and as variants.
HEAD_FROM = Date(2018, 1, 1)
head = daily[daily.date .>= HEAD_FROM, :]
pre = daily[daily.date .< HEAD_FROM, :]
full, fulld, fullm = brown(head), realised(head), brown(head; mean_prices = true)
allfull, bpre = brown(daily), brown(pre)
vr_break = (bpre.σ / full.σ)^2
println("\nheadline sample ", HEAD_FROM, " to ", last(daily.date), ": sigma ", round(full.σ; digits = 3), " (se ", round(full.se; digits = 3), ")")
@printf("break: pre-2018 sigma %.3f (n=%d) against %.3f (n=%d): variance ratio %.2f\n", bpre.σ, bpre.n, full.σ, full.n, vr_break)
println("\nvariance ratio of month-end log prices, headline sample (1 = random walk): ",
        join([@sprintf("k=%d: %.2f", k, varratio(head, k)) for k in (3, 6, 12)], ", "))
ou = fit_ou(log.(monthly_end(head).price), 1 / 12)
@printf("OU fit of log month-end price, headline sample: kappa %.2f (se %.2f), z = %.1f\n", ou.κ, ou.se_κ, ou.κ / ou.se_κ)
println("by year (daily returns): ", join([@sprintf("%d: %.2f", y, realised(daily[year.(daily.date) .== y, :]).σ) for y in 2012:2026 if count(==(y), year.(daily.date)) > 20], ", "))

mkpath(joinpath(root, "data", "params", "calibration"))
open(joinpath(root, "data", "params", "calibration", "ets_fit.toml"), "w") do io
    println(io, "# Brownian volatility of the log EU ETS price: month-end prices from EEX primary-auction clearing prices, 2018-2026 (scripts/16_calibrate_ets.jl)")
    println(io, "sigma = $(full.σ)\nse_sigma = $(full.se)\nn_returns = $(full.n)\nsample_from = \"$HEAD_FROM\"\nsigma_daily_returns = $(fulld.σ)\nsigma_monthly_mean = $(fullm.σ)")
    println(io, "# other samples: all years 2012-2026, and 2012-2017")
    println(io, "sigma_full_2012_2026 = $(allfull.σ)\nse_sigma_full_2012_2026 = $(allfull.se)\nsigma_2012_2017 = $(bpre.σ)\nvariance_ratio_break = $vr_break")
    println(io, "first_date = \"$(first(daily.date))\"\nlast_date = \"$(last(daily.date))\"\nlast_price = $(last(daily.price))")
    println(io, "kappa_ou_monthly = $(ou.κ)\nse_kappa_ou_monthly = $(ou.se_κ)")
end

# current state: the mean clearing price of the last 20 trading days (about one month; a random walk has no memory, so the latest
# level is what matters, and the average limits the noise of a single auction) against the expected price of the first model year
# (price_ets.csv, 2026 prices; the nominal price of 2026 is taken as 2026 money). The model price in the first year is m(t0) * exp(y0).
ref = CSV.read(joinpath(root, "data", "processed", "price_ets.csv"), DataFrame)
ref_price = ref.value[1]
recent = mean(last(daily.price, 20))
y0 = log(recent / ref_price)
@printf("\ncurrent state: mean of the last 20 auctions (%s to %s) %.2f EUR/t; expected %d price %.2f; y0 = %.3f\n",
        daily.date[end - 19], last(daily.date), recent, ref.year[1], ref_price, y0)
open(joinpath(root, "data", "params", "calibration", "ets_fit.toml"), "a") do io
    println(io, "# current state: log of (mean of the last 20 auction prices / expected price of the first model year)")
    println(io, "y0 = $y0\nrecent_mean_price = $recent\nreference_price = $ref_price\nrecent_window_start = \"$(daily.date[end - 19])\"")
end
