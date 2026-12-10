# Macros for the numbers stated in the results text. Included by 30_export_paper.jl.
# Output: paper/tables/macros_results.tex
println("results macros")
res = Dict{String,String}()
sfx(m) = m == METHODS[1] ? "Cr" : "Rn"
put(k, v) = (res[k] = string(v))
getrow(df, meth, scen) = only(eachrow(df[(df.method .== meth) .& (df.scenario .== scen), :]))
yrs2(x) = fmt(x, 2)                       # acceleration in years: two decimals, as in the tables

# ---- baseline ----------------------------------------------------------------------------------------------------------------
using TOML
arch_in = TOML.parsefile(joinpath(dirname(@__DIR__), "data", "params", "calibration", "archetype_inputs.toml"))
tph_s, tph_l = arch_in["capture_tph_small_datasheet"], arch_in["capture_tph_large_datasheet"]      # typical capture capacity of the two datasheets, t CO2/h
cap_arc = TOML.parsefile(joinpath(dirname(@__DIR__), "data", "params", "calibration", "dea_costs.toml"))["capture_capacity_tCO2_per_h"]
put("ArchDeaSmallTph", fmt(tph_s, 0)); put("ArchDeaLargeTph", fmt(tph_l, 0))
rbprov = TOML.parsefile(joinpath(dirname(@__DIR__), "results", "experiments", "robustness", "provenance.toml"))["extra"]      # path counts of the robustness runs
thousands(n) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ",")
put("RobNTrain", thousands(rbprov["n_paths_train"])); put("RobNEval", thousands(rbprov["n_paths_eval"]))
put("ArchMinKt", fmt(round(tph_s / cap_arc * 560; digits = -1), 0))       # waste volume of a plant with the capture capacity of the small datasheet, kt a year (ARC: 560 kt, 65.4 t/h)
put("ResLossElShare", fmt(100 * PB.plant.loss_el / PB.plant.capacity_el, 0))   # electricity lost to capture and heat pump, share of production (DEA range 15 to 50%)
put("ResNpv", fmt(b26[METHODS[1]].static_npv_eur / 1e6, 1))                                  # immediate-decision NPV (signed)
put("ResGap", fmt(first(gs.gap_eur[gs.method .== METHODS[1]]) / 1e6, 1))                           # investment gap = value of waiting (the target of the sizing)
put("ResGapRnValue", fmt(first(gs.gap_eur[gs.method .== METHODS[2]]) / 1e6, 1))
for m in METHODS
    b = b26[m]; s = sfx(m)
    put("ResOpt$s", m1(b.option_value_eur)); put("ResWait$s", m1(b.value_of_waiting_eur))
    put("ResPinv$s", pct(b.p_invest_total)); put("ResPinvEarly$s", pct(b.p_invest_by_2030))
    put("ResYear$s", fmt(b.expected_year_conditional, 1)); put("ResStoredShort$s", kt(b.stored_total_2035_t))
    put("ResStoredLife$s", fmt(b.stored_total_lifetime_t / 1e6, 1))
end
put("ResWaitDiff", fmt((b26[METHODS[1]].value_of_waiting_eur - b26[METHODS[2]].value_of_waiting_eur) / 1e6, 1))

# ---- components of the value of investing -------------------------------------------------------------------------------------
comp = CSV.read(joinpath(PAPER, "data", "fig_npv_components.csv"), DataFrame)
cv(n) = only(comp.value_m_eur[comp.component .== n])
rev = cv("CO2 tax avoided") + cv("ETS cost avoided") + cv("Removal-unit revenue")
cst = -(cv("CAPEX") + cv("Capture O and M") + cv("Lost electricity and heat") + cv("Storage") + cv("Transport"))
put("ResRevTotal", fmt(rev, 0)); put("ResCostTotal", fmt(cst, 0)); put("ResRemShare", fmt(100cv("Removal-unit revenue") / rev, 0))
put("ResEtsShare", fmt(100cv("ETS cost avoided") / rev, 0)); put("ResCapexShare", fmt(100(-cv("CAPEX")) / cst, 0))
put("ResCapex", fmt(-cv("CAPEX"), 0)); put("ResRemRev", fmt(cv("Removal-unit revenue"), 0)); put("ResEtsAvoid", fmt(cv("ETS cost avoided"), 0))
put("ResTaxAvoid", fmt(cv("CO2 tax avoided"), 0)); put("ResTaxShare", fmt(100cv("CO2 tax avoided") / rev, 0))

# ---- exercise boundary (price-lock rule) --------------------------------------------------------------------------------------
bd = CSV.read(joinpath(PAPER, "data", "fig_boundary_price_lock.csv"), DataFrame; missingstring = ["nan", "NaN"])
bdf = bd[.!ismissing.(bd.critical_ne_price), :]
put("ResBoundFirstYear", string(first(bdf.year))); put("ResBoundFirst", fmt(first(bdf.critical_ne_price), 0))
put("ResBoundMid", fmt(only(bdf.critical_ne_price[bdf.year .== 2030]), 0)); put("ResBoundLast", fmt(last(bdf.critical_ne_price), 0))

# ---- channels -------------------------------------------------------------------------------------------------------------------
CHK = Dict("PremFifty" => "premium 50 EUR/t", "PremHundred" => "premium 100 EUR/t", "GrantTwenty" => "grant 20%", "GrantForty" => "grant 40%",
           "EtsContract" => "ets contract, coverage 100%", "Floor" => "removal floor 160", "WinShort" => "grant 30%, open 2026-2028",
           "WinMid" => "grant 30%, open 2026-2030", "WinNone" => "grant 30%, open 2026-2035")
for m in METHODS, (k, scen) in CHK
    r = getrow(ch, m, scen); s = sfx(m)
    put("ResCh$(k)Accel$s", yrs2(r.acceleration_years)); put("ResCh$(k)Cost$s", m1(r.public_cost_eur)); put("ResCh$(k)Pinv$s", pct(r.p_invest_total))
end

# ---- instruments sized to the gap -------------------------------------------------------------------------------------------------
GSK = Dict("Neccs" => "NECCS-type premium (biogenic, 8 y)", "Prem" => "premium on all tonnes, 15 y", "Ccscall" => "CCS-fund-type call (all tonnes, 15 y; 30% chance)",
           "Grant" => "capital grant, permanent", "Igcall" => "Innovation-Fund-type grant call (25% chance)", "Network" => "state T&S network from year 4",
           "Offtake" => "removal-unit offtake guarantee (floor, 10 y)", "Rucfd" => "removal-unit contract for difference (two-sided, 10 y)",
           "Etsone" => "ETS carbon contract, one-sided (15 y)", "Etstwo" => "ETS carbon contract, two-sided (15 y)",
           "Pkgone" => "package: grant call + biogenic premium", "Pkgtwo" => "package: state T&S network + premium")
g1 = gs[gs.gap_share .== 1.0, :]
for m in METHODS, (k, scen) in GSK
    s = sfx(m)
    rows_ = g1[(g1.method .== m) .& (g1.scenario .== scen), :]
    if isempty(rows_)                       # the design cannot reach the whole gap (it is not in the sized experiment)
        for q in ("Cpt", "Cost", "Extra", "Pinv"); put("ResGap$(k)$q$s", "--"); end
        continue
    end
    r = only(eachrow(rows_))
    ok = r.extra_stored_lifetime_t > 1.0 && r.public_cost_eur > 0
    put("ResGap$(k)Cpt$s", ok ? fmt(r.cost_per_extra_tonne_eur, 0) : "--"); put("ResGap$(k)Cost$s", m1(r.public_cost_eur))
    put("ResGap$(k)Extra$s", kt(r.extra_stored_2035_t)); put("ResGap$(k)Pinv$s", pct(r.p_invest_total))
end
for m in METHODS
    sub = g1[g1.method .== m, :]
    cpts = [r.cost_per_extra_tonne_eur for r in eachrow(sub) if r.extra_stored_lifetime_t > 1.0 && r.public_cost_eur > 0]
    put("ResGapCptMin$(sfx(m))", fmt(minimum(cpts), 0)); put("ResGapCptMax$(sfx(m))", fmt(maximum(cpts), 0))
end

# ---- equal public cost ---------------------------------------------------------------------------------------------------------------
EQK = Dict("Grant" => "capex grant 20%", "Prem" => "fixed premium 50 EUR/t", "EtsTwo" => "symmetric ETS CCfD (K=150)", "EtsOne" => "one-sided ETS CCfD (K=150)",
           "Floor" => "removal price floor 160", "Ts" => "T&S cost -15 EUR/t from 2028", "Win" => "capex grant 30%, window 2026-28", "Perm" => "capex grant 30%, permanent")
for m in METHODS, (k, scen) in EQK
    r = getrow(ecx, m, scen); s = sfx(m)
    put("ResEq$(k)Accel$s", yrs2(r.acceleration_years)); put("ResEq$(k)Pinv$s", pct(r.p_invest_total))
    k == "Grant" && put("ResEqCost$s", m1(r.public_cost_eur))
end

# ---- window length with the largest effect (years the 30% grant is open, in words) ----------------------------------------------
NUMWORD = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
for m in METHODS
    d = ch[(ch.method .== m) .& occursin.(r"^grant 30%, open 2026-", ch.scenario), :]
    closes = [parse(Int, match(r"open 2026-(\d+)", s).captures[1]) for s in d.scenario]
    put("ResWinPeakYears$(sfx(m))", NUMWORD[closes[argmax(d.acceleration_years)] - 2026 + 1])
end

# ---- removal-unit rules ------------------------------------------------------------------------------------------------------------
for m in METHODS
    s = sfx(m); b = only(eachrow(rr[(rr.method .== m) .& rr.is_baseline, :]))
    put("ResSpotNpv$s", m1(b.static_npv_eur)); put("ResSpotPinv$s", pct(b.p_invest_total))
    for (k, scen) in (("FullZero", "offtake share 100%, premium 0%"), ("FullHalf", "offtake share 100%, premium 50%"), ("QuarterHalf", "offtake share 25%, premium 50%"),
                      ("FullTen", "offtake share 100%, premium 10%"))
        put("ResOff$(k)$s", yrs2(getrow(rr, m, scen).acceleration_years))
    end
    for (k, scen) in (("GrantFull", "grant 20% / full stacking / mandatory"), ("GrantProp", "grant 20% / proportional / mandatory"),
                      ("GrantPropVol", "grant 20% / proportional / voluntary"), ("GrantClaw", "grant 20% / clawback 90% / mandatory"),
                      ("GrantClawVol", "grant 20% / clawback 90% / voluntary"), ("GrantExcl", "grant 20% / exclusion / mandatory"),
                      ("PremFull", "premium 50 EUR/t / full stacking / mandatory"), ("PremClaw", "premium 50 EUR/t / clawback 90% / mandatory"))
        r = getrow(rr, m, scen)
        put("ResStk$(k)Npv$s", m1(r.static_npv_eur)); put("ResStk$(k)Accel$s", yrs2(r.acceleration_years)); put("ResStk$(k)Cost$s", m1(r.public_cost_eur))
        put("ResStk$(k)Pinv$s", pct(r.p_invest_total)); put("ResStk$(k)Delay$s", yrs2(-r.acceleration_years))
    end
end

# ---- robustness -----------------------------------------------------------------------------------------------------------------------
for m in METHODS
    s = sfx(m); sub = rb[rb.method .== m, :]; vars = unique(sub.variant)
    base = Dict(v => only(eachrow(sub[(sub.variant .== v) .& sub.is_baseline, :])) for v in vars)
    acc(v, key) = (r = sub[(sub.variant .== v) .& .!sub.is_baseline .& (sub.scenario .== key), :]; isempty(r) ? NaN : only(r.acceleration_years))
    grant = Dict(v => acc(v, "grant 20%") for v in vars); call = Dict(v => acc(v, "grant 30%, open 3 years") for v in vars); ets = Dict(v => acc(v, "mean-preserving ETS contract") for v in vars)
    ok = [v for v in vars if isfinite(call[v]) && isfinite(grant[v])]
    put("ResRobN$s", string(length(ok))); put("ResRobCallWins$s", string(count(v -> call[v] > grant[v], ok)))
    put("ResRobCallBeatsEts$s", string(count(v -> call[v] > ets[v], ok)))
    both = [v for v in vars if isfinite(ets[v]) && isfinite(grant[v])]
    put("ResRobEtsN$s", string(length(both))); put("ResRobEtsBelowGrant$s", string(count(v -> ets[v] < grant[v], both)))
    e = [ets[v] for v in vars if isfinite(ets[v])]; put("ResRobEtsMin$s", yrs2(minimum(e))); put("ResRobEtsMax$s", yrs2(maximum(e)))
    npv = [base[v].static_npv_eur for v in vars]; put("ResRobNpvMin$s", m1(minimum(npv))); put("ResRobNpvMax$s", m1(maximum(npv)))
    put("ResRobNpvPositive$s", string(count(>(0), npv)))
    pi = [base[v].p_invest_total for v in vars]; put("ResRobPinvMin$s", pct(minimum(pi))); put("ResRobPinvMax$s", pct(maximum(pi)))
    for (k, v) in (("Ship", "ship transport 500 DKK/t (small ship, C4)"), ("ShipMid", "ship transport 300 DKK/t (12,500 m3 ship, C4; 45 EUR/t)"),
                   ("RemDown", "removal-unit price -30%"), ("RemUp", "removal-unit price +30%"), ("Capex", "CAPEX +20%"),
                   ("PremLow", "risk premium - 2 points"), ("PremHigh", "risk premium + 2 points"), ("MeanRev", "all factors mean-reverting (kappa 0.3)"),
                   ("Large", "larger plant: capacity 10% above the 2024 sales (41.6 MW el, 192.9 MW th)"), ("Small", "capacity as annual averages of the 2024 sales (34.0 MW el, 157.9 MW th)"))
        put("ResRob$(k)Npv$s", m1(base[v].static_npv_eur)); put("ResRob$(k)Pinv$s", pct(base[v].p_invest_total)); put("ResRob$(k)Opt$s", m1(base[v].option_value_eur))
        put("ResRob$(k)Call$s", yrs2(call[v])); put("ResRob$(k)Grant$s", yrs2(grant[v]))
    end
    cap = match(r"\(([\d.]+) MW el, ([\d.]+) MW th\)", only(v for v in vars if occursin("annual averages of the 2024 sales", v)))   # capacities are read from the variant label of scripts/25_robustness.jl
    put("ResRobSmallEl$s", cap.captures[1]); put("ResRobSmallTh$s", cap.captures[2])
end

write_tex("tables/macros_results.tex", ["\\newcommand{\\$k}{$v}" for (k, v) in sort(collect(res))])
