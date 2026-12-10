# Robustness: does the ranking of channels survive changes of assumptions?
# Run (repository root):  julia --threads auto --project=. scripts/25_robustness.jl [fast]
# Input:  data/params/base.toml
# Output: results/experiments/robustness/{metrics,variants}.csv and provenance.toml
include(joinpath(@__DIR__, "lib_experiments.jl"))
using TOML

ctx = experiment_context("robustness"; sizes = (20_000, 40_000), fast_sizes = (5_000, 10_000))
p0 = ctx.p
t0 = p0.first_year

# (group, name, modify(p) -> p, options)   options: methods, weights, public_premium, degree, ndates, n_scale
pr(p; kw...) = with(p; processes = with(p.processes; kw...))
fin(p; kw...) = with(p; finance = with(p.finance; kw...))
cst(p; kw...) = with(p; costs = with(p.costs; kw...))
rp = TOML.parsefile(joinpath(pkgdir(WtECCSTiming), "data", "params", "calibration", "risk_premium.toml"))   # premium variants (script 09)
dea = TOML.parsefile(joinpath(pkgdir(WtECCSTiming), "data", "params", "calibration", "dea_costs.toml"))   # storage cost at other hub sizes, EUR of 2020 (script 08)
ship = TOML.parsefile(joinpath(pkgdir(WtECCSTiming), "data", "params", "calibration", "ship_transport.toml"))   # dedicated ship, routes and pipeline (script 11)
variants = [
    ("reference", "reference", identity, (;)),
    ("process", "ETS volatility 0.25", p -> pr(p; ets_sigma = 0.25), (;)),
    ("process", "ETS volatility 0.46 (all EEX years 2012-2026)", p -> pr(p; ets_sigma = 0.46), (;)),
    ("process", "removal-price volatility 0.10", p -> pr(p; ne_sigma = 0.10), (;)),
    ("process", "removal-price volatility 0.50", p -> pr(p; ne_sigma = 0.50), (;)),
    ("process", "removal-price drift +2% a year", p -> pr(p; ne_drift = p.processes.ne_drift + 0.02), (;)),
    ("markets", "removal-unit price -30%", p -> with(p; markets = with(p.markets; ne_price_initial = 0.7 * p.markets.ne_price_initial)), (;)),
    ("markets", "removal-unit price +30%", p -> with(p; markets = with(p.markets; ne_price_initial = 1.3 * p.markets.ne_price_initial)), (;)),
    ("process", "all factors mean-reverting (kappa 0.3)", p -> pr(p; ets_kappa = 0.3, ne_kappa = 0.3, el_kappa = 0.3), (;)),
    ("process", "electricity mean-reverting (kappa 0.94)", p -> pr(p; el_kappa = 0.94), (;)),
    ("correlation", "ETS-removal correlation 0.3", p -> pr(p; corr_ets_ne = 0.3), (;)),
    ("correlation", "ETS-removal correlation 0.6", p -> pr(p; corr_ets_ne = 0.6), (;)),
    ("correlation", "ETS-electricity correlation 0.0", p -> pr(p; corr_ets_el = 0.0), (;)),
    ("correlation", "ETS-electricity correlation 0.22 (without 2021-2023)", p -> pr(p; corr_ets_el = 0.2152), (;)),
    ("removal rule", "price locked for all years: full price for six years, then 50%", p -> with(p; removal = with(p.removal; lock_years = 6, lock_discount = 0.5, after_contract_spot = 0)), (;)),
    ("removal rule", "after the 10-year contract 75% of the spot price (lower quality of later units)", p -> with(p; removal = with(p.removal; lock_discount = 0.75)), (;)),
    ("removal rule", "after the 10-year contract 50% of the spot price", p -> with(p; removal = with(p.removal; lock_discount = 0.5)), (;)),
    ("removal rule", "contract of 15 years at the decision-year price (CCS fund length)", p -> with(p; removal = with(p.removal; lock_years = 15)), (;)),
    ("removal rule", "contract of 5 years at the decision-year price", p -> with(p; removal = with(p.removal; lock_years = 5)), (;)),
    ("plant operation", "operating life 25 years (technical lifetime in the Danish Energy Agency datasheets)", p -> with(p; plant = with(p.plant; lifetime = 25)), (;)),
    ("plant operation", "operating life 15 years (early retirement of the host plant)", p -> with(p; plant = with(p.plant; lifetime = 15)), (;)),
    ("plant operation", "construction 2 years", p -> with(p; plant = with(p.plant; buildtime = 2)), (;)),
    ("discounting", "risk premium 3.2%: implied market premium of January 2026 (4.2%) instead of the historical premium", p -> fin(p; risk_premium = rp["risk_premium_industry"]), (;)),
("discounting", "risk premium: asset beta of the listed capture technology firms ($(round(rp["asset_beta_capture_peers"]; digits = 2))) with the base-case build-up", p -> fin(p; risk_premium = rp["risk_premium_capture_peers"]), (;)),
    ("discounting", "risk premium 4.9%: add-ons of one point each for illiquidity and construction on debt and equity, 60% debt", p -> fin(p; risk_premium = rp["risk_premium_addons"]), (;)),
    ("discounting", "risk premium: historical market premium, capture-firm beta and add-ons, 60% debt", p -> fin(p; risk_premium = rp["risk_premium_historical_peers"]), (;)),
("discounting", "risk premium - 2 points", p -> fin(p; risk_premium = p.finance.risk_premium - 0.02), (;)),
    ("discounting", "risk premium + 2 points", p -> fin(p; risk_premium = p.finance.risk_premium + 0.02), (;)),
    ("discounting", "public discount rate + 2 points", identity, (; methods = (:risk_neutral,), public_premium = 0.02)),
    ("free allowances", "free allowances: Directive 2023/959 phase-out to 2034", p -> with(p; series = with(p.series; free_allowance_share = Series(p.first_year, [get(Dict(2026 => 0.975, 2027 => 0.95, 2028 => 0.9, 2029 => 0.775, 2030 => 0.515, 2031 => 0.39, 2032 => 0.265, 2033 => 0.14), y, y < 2026 ? 1.0 : 0.0) for y in years(p)]))), (;)),
("free allowances", "free allowances: Commission proposal (declining 2030-2040)", p -> with(p; series = with(p.series; free_allowance_share = Series(p.first_year, [clamp(1 - max(y - 2030, 0) / 10, 0.0, 1.0) for y in years(p)]))), (;)),
("free allowances", "no free allowances", p -> with(p; series = with(p.series; free_allowance_share = Series(p.first_year, zeros(length(years(p)))))), (;)),
    ("waste composition", "fossil share of the waste +10 points", p -> with(p; series = with(p.series; fossil_share = Series(p.first_year, [min(fossil_share(p, y) + 0.10, 1.0) for y in years(p)]))), (;)),
    ("waste composition", "fossil share of the waste -10 points", p -> with(p; series = with(p.series; fossil_share = Series(p.first_year, [max(fossil_share(p, y) - 0.10, 0.0) for y in years(p)]))), (;)),
    ("waste composition", "biogenic emission factor 86.18 (energy-balance sheet)", p -> with(p; plant = with(p.plant; emission_factor_biogenic = 86.18)), (;)),
    ("waste composition", "emission factors 94.44 / 107.6 t/TJ", p -> with(p; plant = with(p.plant; emission_factor_fossil = 94.44, emission_factor_biogenic = 107.6)), (;)),
    ("plant operation", "utilisation rising to 99% by 2030", p -> with(p; series = with(p.series; utilization = Series(p.first_year, [y >= 2030 ? 0.99 : 0.90 + 0.018 * (y - 2025) for y in years(p)]))), (;)),
    ("plant operation", "utilisation: 91.3% (8,000 full-load hours)", p -> with(p; series = with(p.series; utilization = Series(p.first_year, fill(8000 / 8760, length(years(p)))))), (;)),
    ("plant operation", "capture rate rising to 95% by 2030", p -> with(p; series = with(p.series; capture_rate = Series(p.first_year, [min(0.90 + 0.05 * (y - 2024) / 6, 0.95) for y in years(p)]))), (;)),
    ("plant operation", "capacity as annual averages of the 2024 sales (34.0 MW el, 157.9 MW th)", p -> with(p; plant = with(p.plant; capacity_el = 34.02, capacity_th = 157.88)), (;)),
    ("plant operation", "larger plant: capacity 10% above the 2024 sales (41.6 MW el, 192.9 MW th)", p -> with(p; plant = with(p.plant; capacity_el = 41.58, capacity_th = 192.94)), (;)),
    ("plant operation", "no heat pump, capture energy 12.2 MW el, 26.3 MW th", p -> with(p; plant = with(p.plant; loss_el = 12.24, loss_th = 26.28), costs = with(p.costs; capex_heatpump = 0.0, opex_heatpump = 0.0)), (;)),
    ("plant operation", "no heat pump: 33.0 MW of heat lost (DEA capture datasheet only)", p -> with(p; plant = with(p.plant; loss_el = CAPTURE_EL_MW, loss_th = CAPTURE_HEAT_MW), costs = with(p.costs; capex_heatpump = 0.0, opex_heatpump = 0.0)), (;)),
    ("plant operation", "capture rate: flat 90%", p -> with(p; series = with(p.series; capture_rate = Series(p.first_year, fill(0.90, length(years(p)))))), (;)),
("plant operation", "capture rate: 85%", p -> with(p; series = with(p.series; capture_rate = Series(p.first_year, fill(0.85, length(years(p)))))), (;)),
("markets", "heat price 50% of the electricity price", p -> with(p; markets = with(p.markets; heat_price_share = 0.5)), (;)),
("markets", "heat price 80% of the electricity price", p -> with(p; markets = with(p.markets; heat_price_share = 0.8)), (;)),
("costs", "contingency 15% (lower end of the NETL range)", p -> cst(p; contingency = 0.15), (;)),
("costs", "contingency 30% (upper end of the NETL range)", p -> cst(p; contingency = 0.30), (;)),
("costs", "contingency 40% (Klemetsrud-type overrun)", p -> cst(p; contingency = 0.40), (;)),
("costs", "storage at a hub of 3 Mt/y (offshore datasheet 451.3b)", p -> cst(p; opex_storage = p.costs.opex_storage * dea["storage_offshore_3mta"] / dea["opex_storage"]), (;)),
("costs", "storage at a hub of 1 Mt/y (offshore datasheet 451.3a, slow ramp-up)", p -> cst(p; opex_storage = p.costs.opex_storage * dea["storage_offshore_1mta"] / dea["opex_storage"]), (;)),
("costs", "route Havnsø: ship 155 km and onshore storage 3 Mt/y (datasheet 451.1b)", p -> cst(p; opex_transport = p.costs.opex_transport * ship["havnsoe_ship_eur_per_t_2020"] / ship["baseline_eur_per_t_2020"], opex_storage = p.costs.opex_storage * dea["storage_onshore_3mta"] / dea["opex_storage"]), (;)),
("costs", "route Havnsø: onshore pipeline 100 km (datasheet 421) and onshore storage 3 Mt/y", p -> cst(p; opex_transport = p.costs.opex_transport * ship["havnsoe_pipeline_eur_per_t_2020"] / ship["baseline_eur_per_t_2020"], opex_storage = p.costs.opex_storage * dea["storage_onshore_3mta"] / dea["opex_storage"]), (;)),
("costs", "route Northern Lights: ship 900 km, storage cost as at Nini West", p -> cst(p; opex_transport = p.costs.opex_transport * ship["northern_lights_eur_per_t_2020"] / ship["baseline_eur_per_t_2020"]), (;)),
("costs", "shared ship: share of a fully used 10,000 t ship (datasheet 423, 14.0 EUR/t in 2020 money)", p -> cst(p; opex_transport = p.costs.opex_transport * ship["shared_ship_eur_per_t_2020"] / ship["baseline_eur_per_t_2020"]), (;)),
# C4 = Copenhagen Carbon Capture Cluster (scenario annex, January 2023), source of the ship tariffs of 300 and 500 DKK/t.
("costs", "ship transport 500 DKK/t (small ship, C4)", p -> cst(p; opex_transport = 500 / p.markets.fx_dkk_per_eur * p.deflator[p.base_year] / p.deflator[2022]), (;)),
("costs", "ship transport 300 DKK/t (12,500 m3 ship, C4; 45 EUR/t)", p -> cst(p; opex_transport = 300 / p.markets.fx_dkk_per_eur * p.deflator[p.base_year] / p.deflator[2022]), (;)),
("costs", "heat pump CAPEX +50%", p -> cst(p; capex_heatpump = 1.5 * p.costs.capex_heatpump), (;)),
("costs", "learning 1% (Stenström) instead of DEA-implied", p -> cst(p; learning_capex = 0.01, learning_opex = 0.01), (;)),
("costs", "no CAPEX learning", p -> cst(p; learning_capex = 0.0), (;)),
    ("costs", "CAPEX +20%", p -> cst(p; capex_capture = 1.2 * p.costs.capex_capture), (;)),
    ("window", "decision window 6 years", identity, (; ndates = 6)),
    ("window", "decision window 8 years", identity, (; ndates = 8)),
    ("market proxy", "market proxy: ETS only", identity, (; methods = (:risk_neutral,), weights = [1.0, 0.0, 0.0])),
    ("market proxy", "market proxy: ETS and removal units", identity, (; methods = (:risk_neutral,), weights = [1.0, 1.0, 0.0])),
    ("numerics", "basis degree 1", identity, (; degree = 1)),
    ("numerics", "basis degree 3", identity, (; degree = 3)),
    ("numerics", "three times as many paths", identity, (; n_scale = 3)),
]
# sample variant of the electricity fit (excl. 2021-2023)
push!(variants, ("process", "electricity fit excl. 2021-2023", p -> pr(p; el_kappa = 0.944, el_sigma = 0.647), (;)))

metrics, vtable = DataFrame(), DataFrame()
for (group, name, modify, opt) in variants
    t = @elapsed begin
        p = modify(p0)
        # the last decision year must leave room for construction and the operating life within the model years (construction lag 3 shortens the window)
        nd = min(get(opt, :ndates, p.numerics.ndates), p.last_year - p.plant.buildtime - p.plant.lifetime + 1 - p.first_year + 1)
        nscale = get(opt, :n_scale, 1)
        wanted = get(opt, :methods, (:constant_rate, :risk_neutral))
        methods = try
            valuation_methods(p; methods = wanted, weights = get(opt, :weights, nothing), public_premium = get(opt, :public_premium, 0.0))
        catch e
            # the calibration needs a project whose operating cash flows are positive: when costs are so high that a lower discount rate
            # LOWERS the value, no market price of risk reproduces the constant-rate NPV. Such a variant is reported for the constant-rate only.
            (e isa ArgumentError && occursin("market price of risk", e.msg)) || rethrow(e)
            println("  risk-neutral calibration impossible in this variant (operating cash flows negative): constant-rate only")
            valuation_methods(p; methods = Tuple(filter(!=(:risk_neutral), collect(wanted))), weights = get(opt, :weights, nothing), public_premium = get(opt, :public_premium, 0.0))
        end
        skipped_rn = :risk_neutral in wanted && !any(vm -> vm.name == "calibrated risk-neutral", methods)
        Ztr, Zev = experiment_shocks(p; n_train = nscale * ctx.n_train, n_eval = nscale * ctx.n_eval, ndates = nd)
        base = Scenario("baseline"; channel = "none")
        for vm in methods
            ets_tpl = [CCfD(reference = :ets, strike = 1.0, duration = 10, tonnes = :fossil)]
            mp = match_npv_effect(vm.p, vm.model, ets_tpl)
            designs = [Scenario("grant 20%"; channel = "level", policy = [CapexGrant(share = 0.2)]),
                       Scenario("mean-preserving ETS contract"; channel = "volatility", policy = mp.policy),
                       Scenario("grant 30%, open 3 years"; channel = "window", policy = [SupportWindow(CapexGrant(share = 0.3), t0, t0 + 2)])]
            kw = haskey(opt, :degree) ? (; ndates = nd, degree = opt.degree) : (; ndates = nd)
            out = run_designs([vm], designs, base, Ztr, Zev; kw...)
            append!(metrics, tagged(out.metrics; group, variant = name, lambda = vm.λ, strike = mp.scale); cols = :union)
        end
    end
    @printf("%-14s %-42s %.0fs\n", group, name, t)
    push!(vtable, (group = group, variant = name, options = string(opt), risk_neutral_skipped = skipped_rn))
end

save_experiment(ctx, Dict("metrics" => metrics, "variants" => vtable))
sel = metrics[.!metrics.is_baseline, [:group, :variant, :method, :scenario, :acceleration_years, :p_invest_total]]
show(stdout, "text/plain", sel); println()
