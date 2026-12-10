# Generalisation: the findings of the paper tested for other plants (archetypes of lib_archetypes.jl).
# Run (repository root):  julia --threads auto --project=. scripts/27_archetypes.jl [fast] [exponent] [only=A0,EU50,...]
# Input:  data/params/base.toml
# Output: results/experiments/archetypes/{archetypes,baseline,sizing,sized,channels,stacking,findings}.csv
include(joinpath(@__DIR__, "lib_archetypes.jl"))
using Statistics

ctx = experiment_context("archetypes")
p0 = ctx.p
t0 = p0.first_year
specs = archetype_specs(p0; exponent = "exponent" in ARGS)
only_ids = [split(replace(a, "only=" => ""), ",") for a in ARGS if startswith(a, "only=")]
isempty(only_ids) || (specs = [a for a in specs if a.id in only_ids[1]])
Ztr, Zev = experiment_shocks(p0; n_train = ctx.n_train, n_eval = ctx.n_eval)    # the price processes are the same for every archetype
base = Scenario("baseline"; channel = "none")
spot = OfftakeSpot(share = 0.0, years = 10)
base_spot = Scenario("baseline (spot)"; channel = "none", removal = spot)
templates = realistic_designs(p0)

ptable, btable, sizing, sized, chan, stack = DataFrame(), DataFrame(), DataFrame(), DataFrame(), DataFrame(), DataFrame()

for a in specs
    p = archetype_params(p0, a)
    cap = WtECCSTiming.co2_captured(p, t0 + p.plant.buildtime + 1).total
    push!(ptable, (id = a.id, label = a.label, group = a.group, waste_t = a.waste_t, structure = String(a.structure), in_ets = a.in_ets, route = String(a.route),
                   fossil_delta = a.fossil_delta, alpha = a.alpha, capacity_el_mw = p.plant.capacity_el, capacity_th_mw = p.plant.capacity_th,
                   captured_t_per_year = cap, lifetime_captured_t = cap * p.plant.lifetime, capex_capture_eur = p.costs.capex_capture, capex_total_eur = WtECCSTiming.capex_total(p, t0),
                   loss_el_mw = p.plant.loss_el, loss_th_mw = p.plant.loss_th, free_allowances_t = p.markets.free_allowances_2025))
    methods = try
        valuation_methods(p)
    catch e
        (e isa ArgumentError && occursin("market price of risk", e.msg)) || rethrow(e)
        println("  $(a.id): risk-neutral calibration impossible (operating cash flows negative): constant-rate valuation only")
        valuation_methods(p; methods = (:constant_rate,))
    end
    for vm in methods
        t = @elapsed begin
            v0 = npv_base_year(vm.p, t0, project_npv(vm.p, vm.model, t0, vm.model.y0))
            bm = run_designs([vm], Scenario[], base, Ztr, Zev).metrics
            vstar = only(bm.option_value_eur)
            gap = vstar - v0
            push!(btable, (id = a.id, method = vm.name, static_npv_eur = v0, option_value_eur = vstar, gap_eur = gap, p_invest_total = only(bm.p_invest_total),
                           stored_2035_t = only(bm.stored_total_2035_t), stored_lifetime_t = only(bm.stored_total_lifetime_t)))
            if gap > 0
                # (2) instruments sized to the whole gap
                designs, tags = Scenario[], NamedTuple[]
                for s in templates
                    m = try
                        match_npv_effect(vm.p, vm.model, s.policy; target = gap)
                    catch e
                        e isa ArgumentError || rethrow(e)
                        push!(sizing, (id = a.id, method = vm.name, scenario = s.label, reachable = false, scale = NaN, effect_eur = NaN, gap_eur = gap))
                        continue
                    end
                    push!(designs, Scenario(s.label; channel = s.channel, policy = m.policy)); push!(tags, (; scale = m.scale, gap_eur = gap))
                    push!(sizing, (id = a.id, method = vm.name, scenario = s.label, reachable = true, scale = m.scale, effect_eur = m.effect, gap_eur = gap))
                end
                out = run_designs([vm], designs, base, Ztr, Zev; tags, progress = false)
                mt = out.metrics; bl = only(eachrow(mt[mt.is_baseline, :])); mt = mt[.!mt.is_baseline, :]
                mt.extra_stored_lifetime_t = mt.stored_total_lifetime_t .- bl.stored_total_lifetime_t
                mt.cost_per_extra_tonne_eur = [e > 1.0 ? r.public_cost_eur / e : NaN for (r, e) in zip(eachrow(mt), mt.extra_stored_lifetime_t)]
                insertcols!(mt, 1, :id => fill(a.id, nrow(mt)))
                append!(sized, mt; cols = :union)
                # (3) channels
                ets_tpl = [CCfD(reference = :ets, strike = 1.0, duration = 10, tonnes = :fossil)]
                mp = try
                    match_npv_effect(vm.p, vm.model, ets_tpl)
                catch e
                    e isa ArgumentError || rethrow(e); nothing
                end
                cdes = [Scenario("grant 20%"; channel = "level", policy = [CapexGrant(share = 0.2)]),
                        Scenario("grant 30%, open 3 years"; channel = "window", policy = [SupportWindow(CapexGrant(share = 0.3), t0, t0 + 2)]),
                        Scenario("grant 30%, permanent"; channel = "level", policy = [CapexGrant(share = 0.3)])]
                (mp === nothing || !a.in_ets) || push!(cdes, Scenario("mean-preserving ETS contract"; channel = "volatility", policy = mp.policy))
                co = run_designs([vm], cdes, base, Ztr, Zev; progress = false).metrics
                co = co[.!co.is_baseline, :]; insertcols!(co, 1, :id => fill(a.id, nrow(co))); append!(chan, co; cols = :union)
                # (4) stacking
                sdes = [Scenario("grant 20% / $(n)"; channel = "stacking", removal = spot, stacking = rule, participation = :mandatory, policy = [CapexGrant(share = 0.2)])
                        for (n, rule) in (("full stacking", FullStacking()), ("proportional", ProportionalAttribution()))]
                so = run_designs([vm], sdes, base_spot, Ztr, Zev; progress = false).metrics
                so = so[.!so.is_baseline, :]; insertcols!(so, 1, :id => fill(a.id, nrow(so))); append!(stack, so; cols = :union)
            end
        end
        @printf("%-3s %-26s %-24s NPV %8.1f  option %8.1f  gap %8.1f m EUR  %.0fs\n", a.id, first(a.label, 26), vm.name,
                btable.static_npv_eur[end] / 1e6, btable.option_value_eur[end] / 1e6, btable.gap_eur[end] / 1e6, t)
    end
end

save_experiment(ctx, Dict("archetypes" => ptable, "baseline" => btable, "sizing" => sizing, "sized" => sized, "channels" => chan, "stacking" => stack);
                extra = Dict("size_exponent" => first(dea_size_exponent()), "power_loss_per_heat" => POWER_LOSS_PER_HEAT, "gj_per_tonne" => GJ_PER_TONNE))

# findings -------------------------------------------------------------------------------------------------------------------------------------
ets2 = "ETS carbon contract, two-sided (15 y)"
pick(df, id, method, scen) = (r = df[(df.id .== id) .& (df.method .== method) .& (df.scenario .== scen), :]; isempty(r) ? nothing : only(eachrow(r)))
ratio(r) = r === nothing || !(r.public_cost_eur > 0) ? NaN : r.acceleration_years / (r.public_cost_eur / 1e6)
spearman(x, y) = length(x) < 3 ? NaN : cor(invperm(sortperm(x)), invperm(sortperm(y)))
# Findings: F1 gap > 0; F2 30% grant open 3 years has the highest acceleration per EUR of the grants; F3 zero-value ETS contract accelerates less than the 20% grant;
# F4 two-sided ETS contract has the lowest cost per extra tonne (F3, F4 only for plants in the ETS); F5 proportional attribution gives under a quarter of the full-stacking acceleration.
# rho = Spearman rank correlation of the cost per extra tonne against the baseline plant (ARC).
frows = NamedTuple[]; lifet = Dict(r.id => r.lifetime_captured_t for r in eachrow(ptable))
ref_cost = Dict{Tuple{String,String},Float64}()
for r in eachrow(sized); r.id == "A0" && isfinite(r.cost_per_extra_tonne_eur) && (ref_cost[(r.method, r.scenario)] = r.cost_per_extra_tonne_eur); end
for a in specs, vm_name in unique(btable.method[btable.id .== a.id])
    b = btable[(btable.id .== a.id) .& (btable.method .== vm_name), :]; b = only(eachrow(b))
    f1 = b.gap_eur > 0
    g20, win, perm = (pick(chan, a.id, vm_name, s) for s in ("grant 20%", "grant 30%, open 3 years", "grant 30%, permanent"))
    f2 = (win === nothing || g20 === nothing || perm === nothing) ? missing : (win.acceleration_years > 0 && ratio(win) > max(ratio(g20), ratio(perm)))
    mpc = pick(chan, a.id, vm_name, "mean-preserving ETS contract")
    f3 = (mpc === nothing || g20 === nothing) ? missing : mpc.acceleration_years < g20.acceleration_years
    s = sized[(sized.id .== a.id) .& (sized.method .== vm_name) .& isfinite.(sized.cost_per_extra_tonne_eur) .& (sized.cost_per_extra_tonne_eur .> 0), :]
    e2 = isempty(s) ? nothing : s[s.scenario .== ets2, :]
    f4 = (!a.in_ets || isempty(s) || e2 === nothing || isempty(e2)) ? missing : (only(e2.cost_per_extra_tonne_eur) <= minimum(s.cost_per_extra_tonne_eur) + 1e-9)
    sf, sp = pick(stack, a.id, vm_name, "grant 20% / full stacking"), pick(stack, a.id, vm_name, "grant 20% / proportional")
    f5 = (sf === nothing || sp === nothing) ? missing : (sf.acceleration_years > 0.05 && sp.acceleration_years < 0.25 * sf.acceleration_years)
    common = [(r.cost_per_extra_tonne_eur, ref_cost[(vm_name, r.scenario)]) for r in eachrow(s) if haskey(ref_cost, (vm_name, r.scenario))]
    rho = spearman(first.(common), last.(common))
    push!(frows, (id = a.id, label = a.label, group = a.group, method = vm_name, npv_eur = b.static_npv_eur, gap_eur = b.gap_eur, gap_per_tonne_eur = b.gap_eur / lifet[a.id], p_invest = b.p_invest_total,
                     F1_waits = f1, F2_window_strongest = f2, F3_risk_only_weaker_than_grant = f3, F4_ets_two_sided_cheapest = f4, F5_proportional_removes_effect = f5,
                     rank_correlation_cost_per_tonne = rho, n_instruments_compared = length(common),
                     window_accel_years = win === nothing ? NaN : win.acceleration_years, grant20_accel_years = g20 === nothing ? NaN : g20.acceleration_years))
end
findings = DataFrame(frows)

save_experiment(ctx, Dict("archetypes" => ptable, "baseline" => btable, "sizing" => sizing, "sized" => sized, "channels" => chan, "stacking" => stack, "findings" => findings);
                extra = Dict("size_exponent" => first(dea_size_exponent()), "power_loss_per_heat" => POWER_LOSS_PER_HEAT, "gj_per_tonne" => GJ_PER_TONNE))
println(); show(stdout, "text/plain", select(findings, :id, :method, :F1_waits, :F2_window_strongest, :F3_risk_only_weaker_than_grant, :F4_ets_two_sided_cheapest,
                                              :F5_proportional_removes_effect, :rank_correlation_cost_per_tonne)); println()
