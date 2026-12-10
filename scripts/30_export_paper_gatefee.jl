# Gate fee metric: surcharge per tonne of waste that closes the investment gap. Included by 30_export_paper.jl.
# Output: paper/tables/tab_gatefee.tex and paper/tables/macros_gatefee.tex
println("gate fee")
# Surcharge s (EUR per tonne of waste, base-year euros, constant over the operating years) closes the gap when its present value equals it:  s = max(0, V* - V0) / PV(waste tonnes).
# PV is taken at the decision date with the rate of the valuation; the waste volume and the tonnes stay unchanged. The metric is a benchmark, not a rule on pass-on of costs.
wv = TOML.parsefile(joinpath(ROOT, "data", "params", "calibration", "waste_volume.toml"))
wpt = wv["waste_tonnes_per_TJ"]
τ0 = PB.first_year; Lb = PB.plant.buildtime; Nl = PB.plant.lifetime
rate = Dict(METHODS[1] => discount_rate(PB, τ0), METHODS[2] => PB.series.real_riskfree[τ0])
pv_waste(r) = sum(wpt * energy_output(PB, τ0 + k) / (1 + r)^k for k in Lb:(Lb + Nl - 1))
pvw = Dict(m => pv_waste(rate[m]) for m in METHODS)
gapof(r) = r.option_value_eur - r.static_npv_eur             # investment gap: value of waiting (option value minus immediate NPV)
fee(gap, m) = max(0.0, gap) / pvw[m]                        # EUR per tonne of waste
wfirst = wpt * energy_output(PB, τ0 + Lb)                   # tonnes in the first operating year (kt below)

macg = Dict{String,String}()
for m in METHODS
    s = m == METHODS[1] ? "Cr" : "Rn"
    macg["ResFee$s"] = fmt(fee(gapof(b26[m]), m), 1)
    macg["ResFeeHalf$s"] = fmt(fee(gapof(b26[m]) / 2, m), 1)
    macg["ResWastePv$s"] = fmt(pvw[m] / 1e6, 1)
end
macg["ResWasteFirstKt"] = fmt(wfirst / 1e3, 0)
macg["ResWasteLatestKt"] = fmt(wv["waste_tonnes_2024"] / 1e3, 0)
macg["ResElLatest"] = fmt(wv["electricity_sales_GWh_2024"], 0)
macg["ResHeatLatest"] = fmt(wv["heat_sales_GWh_2024"], 0)
macg["ResTariffDkk"] = fmt(wv["tariff_B_DKK_per_tonne_2024"], 0)
tariff_eur = wv["tariff_B_DKK_per_tonne_2024"] / PB.markets.fx_dkk_per_eur
macg["ResTariffEur"] = fmt(tariff_eur, 0)
macg["ResFeeShareCr"] = fmt(100 * fee(gapof(b26[METHODS[1]]), METHODS[1]) / tariff_eur, 0)
macg["ResFeeShareRn"] = fmt(100 * fee(gapof(b26[METHODS[2]]), METHODS[2]) / tariff_eur, 0)
macg["ResWastePerTj"] = fmt(wpt, 0)
macg["ResWasteBaseKt"] = fmt(wv["waste_tonnes_2022"] / 1e3, 0)
macg["ResWasteImportShare"] = fmt(100 * wv["imported_waste_tonnes_2022"] / wv["waste_tonnes_2022"], 0)
macg["ResWasteLifeMt"] = fmt(sum(wpt * energy_output(PB, τ0 + k) for k in Lb:(Lb + Nl - 1)) / 1e6, 1)
for m in METHODS, (k, key) in (("Grant", "capex grant 20%"), ("Prem", "fixed premium 50 EUR/t"), ("Floor", "removal price floor 160"), ("Ts", "T&S cost -15 EUR/t from 2028"))
    r = only(eachrow(ecx[(ecx.method .== m) .& (ecx.scenario .== key), :]))
    macg["ResFee$(k)$(m == METHODS[1] ? "Cr" : "Rn")"] = fmt(fee(gapof(r), m), 1)
end
write_tex("tables/macros_gatefee.tex", ["\\newcommand{\\$k}{$v}" for (k, v) in sort(collect(macg))])

# table: surcharge after support, for the instruments at equal public cost (the same designs as in the equal-cost table)
lines = String[]
push!(lines, row("", "Constant-rate valuation", "", "Risk-neutral valuation", ""))
push!(lines, "\\cmidrule(lr){2-3}\\cmidrule(lr){4-5}")
push!(lines, row("Instrument", "Public cost", "Surcharge", "Public cost", "Surcharge"))
push!(lines, "& (m EUR) & (EUR/t) & (m EUR) & (EUR/t) \\\\")
push!(lines, "\\midrule")
bl = [only(eachrow(ecx[ecx.is_baseline .& (ecx.method .== m), :])) for m in METHODS]
push!(lines, row("No support", "--", fmt(fee(gapof(bl[1]), METHODS[1]), 1), "--", fmt(fee(gapof(bl[2]), METHODS[2]), 1)))
for (k, lab) in EQLAB
    r1 = ecx[(ecx.method .== METHODS[1]) .& (ecx.scenario .== k), :]; r2 = ecx[(ecx.method .== METHODS[2]) .& (ecx.scenario .== k), :]
    (isempty(r1) || isempty(r2)) && continue
    a, b = only(eachrow(r1)), only(eachrow(r2))
    push!(lines, row(lab, m1(a.public_cost_eur), fmt(fee(gapof(a), METHODS[1]), 1), m1(b.public_cost_eur), fmt(fee(gapof(b), METHODS[2]), 1)))
end
write_tex("tables/tab_gatefee.tex", tabular("lrrrr", lines))
