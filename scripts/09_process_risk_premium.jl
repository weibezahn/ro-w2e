# Risk premium of the discount rate from Damodaran's January 2026 data (build-up from sourced inputs).
# Run:    julia --project=. scripts/09_process_risk_premium.jl   (after 00_download_data.jl finance and scripts/extract_damodaran.ps1; 13_process_peer_betas.jl cross-checks the beta)
# Input:  data/raw/finance/cells_ctryprem, cells_betaEurope, cells_histretSP, data/params/calibration/peer_betas.toml
# Output: data/params/calibration/risk_premium.toml
using CSV, DataFrames, TOML, Statistics

root = dirname(@__DIR__)
cells(dir, file) = Dict(r.cell => r.value for r in eachrow(CSV.read(joinpath(root, "data", "raw", "finance", dir, file), DataFrame; types = String, missingstring = nothing)))
num(c, k) = parse(Float64, c[k])

dflt = cells("cells_ctryprem", "Default_Spreads_for_Ratings.csv")
@assert dflt["C1"] == "Updated Default Spread (12/31/25)" && dflt["A13"] == "Ba2"
credit_spread = num(dflt, "C13") / 10_000                       # basis points -> share
erp = cells("cells_ctryprem", "ERPs_by_country.csv")
@assert startswith(erp["A3"], "Enter the current risk premium for a mature equity market")
mrp = num(erp, "E3")
beta = cells("cells_betaEurope", "Industry_Averages.csv")
@assert beta["A42"] == "Environmental & Waste Services" && beta["H10"] == "Unlevered beta corrected for cash"
asset_beta = num(beta, "H42")
beta_capture = TOML.parsefile(joinpath(root, "data", "params", "calibration", "peer_betas.toml"))["asset_beta_capture"]   # mean asset beta of the listed capture technology firms (script 13)

# The base case uses the sourced inputs below; the add-ons of one point for liquidity and construction and the equity ratio of 40% are kept as
# the alternative (risk_premium_addons).
#   equity ratio   from the market debt-to-equity ratio of the industry (betaEurope.xls, column 'D/E Ratio'): equity / (debt + equity) = 1 / (1 + D/E)
#   construction   Moody's, Default and Recovery Rates for Project Finance Bank Loans 1983-2015 (6 March 2017): the marginal annual default rate of
#                  project finance bank loans is about 1.5% in the first two years after financial close (construction phase), and the ultimate
#                  recovery of construction-phase defaults is about 70.2%; expected loss = 1.5% x (1 - 0.702). Added to the debt premium only.
#   liquidity      set to 0 (no public source); 1% is the alternative in risk_premium_addons
default_rate_construction, recovery_construction = 0.015, 0.702
construction_debt = default_rate_construction * (1 - recovery_construction)
liquidity = 0.0
equity_share = 1 / (1 + num(beta, "D42"))
# Base case: the sourced industry beta (Environmental & Waste Services) with the historical premium, mean of stocks minus T-bonds 1983-2025
# (histretSP.xls). A first-of-a-kind capture retrofit may be riskier than an operating waste plant (the DEA uses real investor rates of 8 and
# 10%, catalogue 1.10), which the variants with the capture-firm beta of script 13 and the add-ons cover.
# The industry build-up with the implied premium of January 2026 is the lower variant.
peer_beta = asset_beta     # Damodaran, Environmental & Waste Services, Western Europe, unlevered and corrected for cash (0.80). Cross-check: the monthly returns of 10 listed capture and waste firms give a mean of 0.83 (scripts/13_process_peer_betas.jl), so the sourced industry beta is used; the mean beta of the capture firms (script 13) is a variant
h0 = cells("cells_histretSP", "Returns_by_year.csv")
hist_mrp = mean(parse(Float64, h0["B$r"]) - parse(Float64, h0["E$r"]) for r in 21:140 if haskey(h0, "A$r") && tryparse(Int, h0["A$r"]) !== nothing && 1983 <= parse(Int, h0["A$r"]) <= 2025)
debt_premium = credit_spread + liquidity + construction_debt
equity_premium = peer_beta * hist_mrp + liquidity
premium = (1 - equity_share) * debt_premium + equity_share * equity_premium
premium_industry = (1 - equity_share) * debt_premium + equity_share * (asset_beta * mrp + liquidity)        # variant: implied premium of January 2026 (4.23%)
premium_capture_peers = (1 - equity_share) * debt_premium + equity_share * (beta_capture * hist_mrp + liquidity)     # variant: beta of the listed capture firms
construction = construction_debt
# add-on build-up (liquidity 1%, construction 1% on debt and equity, 40% equity) with the 2026 spread, beta and premium, for the robustness analysis
premium_addons = 0.6 * (credit_spread + 0.02) + 0.4 * (asset_beta * mrp + 0.02)

# constant-rate variant with the 2026 spread: historical premium over T-bonds (1983-2025) and the capture-firm beta
h = cells("cells_histretSP", "Returns_by_year.csv")
yrs = [(parse(Int, h["A$r"]), parse(Float64, h["B$r"]), parse(Float64, h["E$r"])) for r in 21:140 if haskey(h, "A$r") && tryparse(Int, h["A$r"]) !== nothing]
hist = mean(s - b for (y, s, b) in yrs if 1983 <= y <= 2025)
premium_historical_peers = 0.6 * (credit_spread + 0.02) + 0.4 * (beta_capture * hist + 0.02)

out = Dict("credit_spread_Ba2" => credit_spread, "market_risk_premium_implied" => mrp, "market_risk_premium" => hist_mrp, "asset_beta" => asset_beta, "asset_beta_capture_peers" => beta_capture, "risk_premium_capture_peers" => premium_capture_peers, "risk_premium_industry" => premium_industry, "liquidity_premium" => liquidity,
           "construction_premium" => construction, "equity_share" => equity_share, "debt_premium" => debt_premium, "equity_premium" => equity_premium,
           "risk_premium" => premium, "risk_premium_addons" => premium_addons, "default_rate_construction" => default_rate_construction, "recovery_construction" => recovery_construction, "historical_premium_over_tbonds_1983_2025" => hist, "risk_premium_historical_peers" => premium_historical_peers)
open(joinpath(root, "data", "params", "calibration", "risk_premium.toml"), "w") do io
    println(io, "# generated by scripts/09_process_risk_premium.jl from Damodaran's January 2026 data; do not edit")
    TOML.print(io, out; sorted = true)
end
for (k, v) in sort(collect(out)); println(rpad(k, 42), round(v; digits = 5)); end
