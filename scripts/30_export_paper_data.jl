# Macros and tables of the data section. Included by 30_export_paper.jl.
# Output: paper/tables/macros_data.tex
cal(f) = TOML.parsefile(joinpath(ROOT, "data", "params", "calibration", f))
let
    el, ets = cal("electricity_fit.toml"), cal("ets_fit.toml")
    rp, hp, hs, dea = cal("risk_premium.toml"), cal("heat_pump.toml"), cal("heat_price.toml"), cal("dea_costs.toml")
    pr, S = PB.processes, PB.series
    d = PB.deflator
    f(x, k = 0) = (s = @sprintf("%.*f", k, x); startswith(s, "-") && !all(c -> c in "-0.", s) ? "\$-\$" * s[2:end] : (all(c -> c in "-0.", s) ? s[(startswith(s, "-") ? 2 : 1):end] : s))
    thousands(n) = replace(string(round(Int, n)), r"(?<=\d)(?=(\d{3})+$)" => ",")
    mac = Dict(
        # expected paths
        "DataEtsPriceFirst" => f(S.price_ets[2026]), "DataEtsPriceMid" => f(S.price_ets[2035]), "DataEtsPriceLate" => f(S.price_ets[2050]),
        "DataElecPriceFirst" => f(S.price_el[2026]), "DataElecPriceMid" => f(S.price_el[2035]), "DataElecPriceLate" => f(S.price_el[2050]),
        "DataFx" => f(PB.markets.fx_dkk_per_eur, 2),
        # price processes
        "DataEtsSigma" => f(pr.ets_sigma, 2), "DataEtsSeSigma" => f(ets["se_sigma"], 2), "DataEtsFrom" => ets["sample_from"][1:4], "DataEtsReturns" => string(ets["n_returns"]),
        "DataEtsVarRatio" => f(ets["variance_ratio_break"], 1), "DataEtsRecent" => f(ets["recent_mean_price"]), "DataEtsRef" => f(ets["reference_price"]),
        "DataElSigma" => f(pr.el_sigma, 2), "DataElKappa" => f(pr.el_kappa, 2), "DataElMonths" => string(el["n"]), "DataElTrailing" => f(el["trailing_mean_price"]), "DataElRef" => f(el["reference_price"]),
        "DataElStart" => f(pr.y0_el, 2), "DataNeLevel" => f(PB.markets.ne_price_initial), "DataNeSigma" => f(pr.ne_sigma, 2),
        # discount rate
        "DataCreditSpread" => f(100rp["credit_spread_Ba2"], 2), "DataAssetBeta" => f(rp["asset_beta"], 2), "DataBetaCapture" => f(rp["asset_beta_capture_peers"], 2), "DataPeerBeta" => f(cal("peer_betas.toml")["asset_beta_capture_waste"], 2), "DataPeerN" => string(cal("peer_betas.toml")["n_capture_waste"]), "DataMrp" => f(100rp["market_risk_premium"], 1),
        "DataDebtPremium" => f(100rp["debt_premium"], 1), "DataEquityPremium" => f(100rp["equity_premium"], 1), "DataEquityShare" => f(100rp["equity_share"]),
        "DataConstructionPremium" => f(100rp["construction_premium"], 2), "DataDebtShare" => f(100(1 - rp["equity_share"])),
        # plant
        "DataCapEl" => f(PB.plant.capacity_el), "DataCapTh" => f(PB.plant.capacity_th, 1), "DataUtilFirst" => f(100S.utilization[2026]), "DataUtilCap" => f(100S.utilization[2030], 1),
        "DataCaptureFirst" => f(100S.capture_rate[2026]), "DataCaptureLate" => f(100S.capture_rate[2040]), "DataFossilFirst" => f(100S.fossil_share[2026]), "DataFossilLate" => f(100S.fossil_share[2034]),
        "DataEfFossil" => f(PB.plant.emission_factor_fossil, 1), "DataEfBio" => f(PB.plant.emission_factor_biogenic, 1),
        "DataLossEl" => f(PB.plant.loss_el, 1), "DataHeatPumpEl" => f(hp["electricity_MW"], 1), "DataCop" => f(hp["cop"], 1), "DataHeatPumpCapex" => f(PB.costs.capex_heatpump * 1e-6),
        "DataCaptureTph" => f(dea["capture_capacity_tCO2_per_h"]), "DataHeatCap" => f(hs["price_cap_dkk_per_gj_2026"]), "DataHeatEur" => f(hs["price_cap_eur_per_mwh"]),
        # costs
        "DataCostFactor" => f(d[PB.base_year] / d[2020], 2), "DataCapexCapture" => f(PB.costs.capex_capture * 1e-6), "DataTerminal" => f(PB.costs.capex_transport * 1e-6),
        "DataOpexCapture" => f(PB.costs.opex_capture * 1e-6, 1), "DataStorage" => f(PB.costs.opex_storage, 1), "DataShip" => f(PB.costs.opex_transport, 1),
        "DataLearningCapex" => f(100PB.costs.learning_capex, 1), "DataLearningOpex" => f(100PB.costs.learning_opex, 1),
        # policy inputs
        "DataTaxFirst" => f(S.tax_co2[2026], 1), "DataTaxLate" => f(S.tax_co2[2030], 1), "DataFreeAllowances" => thousands(PB.markets.free_allowances_2025))
    write_tex("tables/macros_data.tex", ["\\newcommand{\\$k}{$v}" for (k, v) in sort(collect(mac))])

    # ---- Table: the three price processes
    lines = String["& & & & & \\multicolumn{3}{c}{Expected price} \\\\", "\\cmidrule(lr){6-8}",
                   row("Price", "Process", "Volatility", "Reversion", "Start state", "2026", "2035", "2050"), "\\midrule"]
    push!(lines, row("ETS allowance (EUR/t)", "Brownian", f(pr.ets_sigma, 2), "--", f(pr.y0_ets, 2), f(S.price_ets[2026]), f(S.price_ets[2035]), f(S.price_ets[2050])))
    push!(lines, row("Removal unit (EUR/t)", "Brownian", f(pr.ne_sigma, 2), "--", f(pr.y0_ne, 2), f(PB.markets.ne_price_initial), f(PB.markets.ne_price_initial), f(PB.markets.ne_price_initial)))
    push!(lines, row("Electricity, DK2 (EUR/MWh)", "Ornstein--Uhlenbeck", f(pr.el_sigma, 2), f(pr.el_kappa, 2), f(pr.y0_el, 2), f(S.price_el[2026]), f(S.price_el[2035]), f(S.price_el[2050])))
    write_tex("tables/tab_processes.tex", tabular("llrrrrrr", lines))

    # ---- Table: discount rate build-up
    rfv = S.real_riskfree[PB.first_year]
    lines = String[row("Component", "Value (\\%)"), "\\midrule"]
    push!(lines, row("Real risk-free rate, " * string(PB.first_year), f(100rfv, 2)))
    push!(lines, row("Debt: credit spread, rating Ba2", f(100rp["credit_spread_Ba2"], 2)))
    push!(lines, row("Debt: construction premium (no liquidity premium)", f(100(rp["liquidity_premium"] + rp["construction_premium"]), 2)))
    push!(lines, row("Debt premium", f(100rp["debt_premium"], 2)))
    push!(lines, row("Equity: asset beta $(f(rp["asset_beta"], 2)) times market risk premium $(f(100rp["market_risk_premium"], 2))", f(100rp["asset_beta"] * rp["market_risk_premium"], 2)))
    push!(lines, row("Equity premium", f(100rp["equity_premium"], 2)))
    push!(lines, row("Risk premium ($(f(100(1 - rp["equity_share"])))\\% debt, $(f(100rp["equity_share"]))\\% equity)", f(100rp["risk_premium"], 2)))
    push!(lines, row("Discount rate of the constant-rate valuation", f(100(rfv + rp["risk_premium"]), 2)))
    write_tex("tables/tab_discount.tex", tabular("lr", lines))
end
