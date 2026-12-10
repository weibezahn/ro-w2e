# Asset beta of the project's peers, 2026 parameter set (cross-check of the industry beta).
# Run: julia --project=. scripts/13_process_peer_betas.jl   (needs curl and internet on the first run)
# Prerequisites: data/raw/finance/cells_betaEurope (scripts/extract_damodaran.ps1)
# Input: Yahoo Finance prices and summaries (data/raw/finance/peer_prices, peer_summary), cells_betaEurope
# Output: data/params/calibration/peer_betas.csv (one row per firm) and peer_betas.toml

using CSV, DataFrames, JSON3, Statistics, TOML, Dates

root = dirname(@__DIR__)
const UA = "Mozilla/5.0"
pdir = joinpath(root, "data", "raw", "finance", "peer_prices"); sdir = joinpath(root, "data", "raw", "finance", "peer_summary")
mkpath(pdir); mkpath(sdir)

# ticker, name, group, home index, Damodaran industry (fallback D/E)
peers = [
    ("CAPSL.OL", "Capsol Technologies", "capture", "OBX.OL", "Environmental & Waste Services"),
    ("CXL.AX", "Calix", "capture", "^AXJO", "Chemical (Specialty)"),
    ("BW", "Babcock & Wilcox", "capture", "^GSPC", "Machinery"),
    ("AKSO.OL", "Aker Solutions", "capture", "OBX.OL", "Engineering/Construction"),
    ("NPWR", "NET Power", "capture", "^GSPC", "Power"),
    ("VIE.PA", "Veolia", "waste", "^FCHI", "Environmental & Waste Services"),
    ("FORTUM.HE", "Fortum", "waste", "^OMXH25", "Power"),
    ("A2A.MI", "A2A", "waste", "FTSEMIB.MI", "Power"),
    ("0257.HK", "China Everbright Environment", "waste", "^HSI", "Environmental & Waste Services"),
    ("6345.T", "Hitachi Zosen", "waste", "^N225", "Engineering/Construction"),
    ("BN4.SI", "Keppel", "waste", "^STI", "Engineering/Construction"),
    ("DRX.L", "Drax", "energy", "^FTSE", "Power"),
    ("ORSTED.CO", "Orsted", "energy", "^OMXC25", "Green & Renewable Energy"),
]
indices = unique(p[4] for p in peers)
safe(t) = replace(t, "^" => "_")

function fetch(url, file; cookie = nothing)
    isfile(file) && return
    cmd = cookie === nothing ? `curl -s -m 60 -A $UA -o $file $url` : `curl -s -m 60 -A $UA -b $(cookie) -o $file $url`
    run(cmd)
    (isfile(file) && filesize(file) > 200) || (rm(file; force = true); error("download failed: $url"))
end
for t in vcat([p[1] for p in peers], indices)
    fetch("https://query1.finance.yahoo.com/v8/finance/chart/$(replace(t, "^" => "%5E"))?range=10y&interval=1mo&events=div", joinpath(pdir, safe(t) * ".json"))
end
# quote summary needs a cookie and a crumb
if !all(isfile(joinpath(sdir, safe(p[1]) * ".json")) for p in peers)
    cj = joinpath(tempdir(), "yahoo_cookie.txt"); rm(cj; force = true)
    run(`curl -s -m 30 -A $UA -c $cj -o $(devnull) https://fc.yahoo.com`)
    crumb = read(`curl -s -m 30 -A $UA -b $cj https://query1.finance.yahoo.com/v1/test/getcrumb`, String)
    for p in peers
        fetch("https://query1.finance.yahoo.com/v10/finance/quoteSummary/$(p[1])?modules=financialData,defaultKeyStatistics,price&crumb=$(crumb)", joinpath(sdir, safe(p[1]) * ".json"); cookie = cj)
    end
    rm(cj; force = true)
end

function monthly(file)                                  # Dict(yyyymm => adjusted close), the last (partial) month dropped
    r = JSON3.read(read(file, String)).chart.result[1]
    ts = collect(r.timestamp); ac = collect(r.indicators.adjclose[1].adjclose)
    d = Dict{Int,Float64}()
    for (t, a) in zip(ts, ac)
        a === nothing && continue
        dt = Date(unix2datetime(t)); d[year(dt) * 100 + month(dt)] = Float64(a)
    end
    delete!(d, maximum(keys(d)))
    d
end
function ols_beta(ry, rx)
    n = length(rx); mx, my = mean(rx), mean(ry)
    b = sum((rx .- mx) .* (ry .- my)) / sum((rx .- mx) .^ 2)
    a = my - b * mx; res = ry .- a .- b .* rx
    se = sqrt(sum(res .^ 2) / (n - 2) / sum((rx .- mx) .^ 2))
    b, se, n
end
function beta_of(stock, index; months = 60)
    s, m = monthly(joinpath(pdir, safe(stock) * ".json")), monthly(joinpath(pdir, safe(index) * ".json"))
    ks = sort(collect(intersect(keys(s), keys(m))))
    ks = ks[max(1, end - months):end]                    # months + 1 prices give `months` returns
    ps, pm = [s[k] for k in ks], [m[k] for k in ks]
    ols_beta(ps[2:end] ./ ps[1:end-1] .- 1, pm[2:end] ./ pm[1:end-1] .- 1)
end

bE = Dict(r.cell => r.value for r in eachrow(CSV.read(joinpath(root, "data", "raw", "finance", "cells_betaEurope", "Industry_Averages.csv"), DataFrame; types = String, missingstring = nothing)))
ind_de = Dict(bE["A$r"] => parse(Float64, bE["D$r"]) for r in 11:100 if haskey(bE, "A$r") && haskey(bE, "D$r") && tryparse(Float64, bE["D$r"]) !== nothing)
tax = parse(Float64, bE["F9"])
@assert 0.2 < tax < 0.3

num(x) = x isa Number ? Float64(x) : (x !== nothing && hasproperty(x, :raw) ? Float64(x.raw) : NaN)
rows = NamedTuple[]
for (t, name, grp, idx, ind) in peers
    b5, se5, n5 = beta_of(t, idx; months = 60)
    b10, se10, n10 = beta_of(t, idx; months = 120)
    q = JSON3.read(read(joinpath(sdir, safe(t) * ".json"), String)).quoteSummary.result[1]
    mc, debt, cash = num(q.price.marketCap), num(q.financialData.totalDebt), num(q.financialData.totalCash)
    same = get(q.price, :currency, "") == get(q.financialData, :financialCurrency, "x")
    de = (same && mc > 0 && !isnan(debt)) ? debt / mc : ind_de[ind]
    cc = (same && mc > 0 && !isnan(cash)) ? cash / (mc + (isnan(debt) ? 0.0 : debt)) : 0.0
    unl = b5 / (1 + (1 - tax) * de) / (1 - cc)
    push!(rows, (ticker = t, name = name, group = grp, index = idx, n = n5, beta_equity_5y = b5, se = se5, beta_equity_all = b10, n_all = n10, de = de, de_source = same ? "firm" : "industry",
                 cash_share = cc, beta_asset_5y = unl, beta_asset_all = b10 / (1 + (1 - tax) * de) / (1 - cc)))
end
df = DataFrame(rows)
df.used = df.cash_share .< 0.5          # a firm whose value is mostly cash (NET Power: 92%) has no meaningful cash-corrected beta and is left out of the means
CSV.write(joinpath(root, "data", "params", "calibration", "peer_betas.csv"), df)
println(select(df, :ticker, :group, :n, :beta_equity_5y, :se, :de, :de_source, :cash_share, :beta_asset_5y, :n_all, :beta_asset_all))
df = df[df.used, :]
grp(g) = df[df.group .== g, :]
out = Dict("tax_rate_unlevering" => tax, "n_firms_used" => nrow(df), "asset_beta_mean_all" => mean(df.beta_asset_5y), "asset_beta_median_all" => median(df.beta_asset_5y),
           "asset_beta_mean_all_10y" => mean(df.beta_asset_all),
           "asset_beta_capture" => mean(grp("capture").beta_asset_5y), "asset_beta_waste" => mean(grp("waste").beta_asset_5y), "asset_beta_energy" => mean(grp("energy").beta_asset_5y),
           "asset_beta_capture_waste" => mean(vcat(grp("capture").beta_asset_5y, grp("waste").beta_asset_5y)), "n_capture_waste" => nrow(grp("capture")) + nrow(grp("waste")),
           "asset_beta_sd_all" => std(df.beta_asset_5y), "asset_beta_se_mean_all" => std(df.beta_asset_5y) / sqrt(nrow(df)),
           "retrieved" => string(today()))
open(joinpath(root, "data", "params", "calibration", "peer_betas.toml"), "w") do io
    println(io, "# generated by scripts/13_process_peer_betas.jl from Yahoo Finance monthly prices (data/raw/finance/peer_prices); do not edit")
    TOML.print(io, out; sorted = true)
end
for k in sort(collect(keys(out))); println(rpad(k, 30), out[k]); end
