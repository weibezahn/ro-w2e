# Realistic instruments sized to close a share of the investment gap (50%, 100%, 150%).
# Run (repository root):  julia --threads auto --project=. scripts/26_gap_sized.jl [fast]
# Input:  data/params/base.toml
# Output: results/experiments/gap_sized/{metrics,sizing,baseline}.csv and provenance.toml
include(joinpath(@__DIR__, "lib_experiments.jl"))

ctx = experiment_context("gap_sized")
p = ctx.p
t0 = p.first_year
methods = valuation_methods(p)
Ztr, Zev = experiment_shocks(p; n_train = ctx.n_train, n_eval = ctx.n_eval)
base = Scenario("baseline"; channel = "none")
templates = realistic_designs(p)

metrics, sizing = DataFrame(), DataFrame()
for vm in methods
    y0 = vm.model.y0
    v0 = npv_base_year(vm.p, t0, project_npv(vm.p, vm.model, t0, y0))
    vstar = only(run_designs([vm], Scenario[], base, Ztr, Zev).metrics.option_value_eur)
    gap = vstar - v0
    @printf("== %s: immediate-decision NPV %.1f m EUR, option value %.1f m, gap (value of waiting) %.1f m\n", vm.name, v0 / 1e6, vstar / 1e6, gap / 1e6)
    for share in (0.5, 1.0, 1.5)
        target = share * gap
        designs, tags = Scenario[], NamedTuple[]
        for s in templates
            m = try
                match_npv_effect(vm.p, vm.model, s.policy; target)
            catch e
                e isa ArgumentError || rethrow(e)
                @printf("  %-56s cannot reach %.0f%% of the gap\n", s.label, 100share)
                push!(sizing, (method = vm.name, gap_share = share, scenario = s.label, reachable = false, scale = NaN, effect_eur = NaN, gap_eur = gap))
                continue
            end
            push!(designs, Scenario(s.label; channel = s.channel, policy = m.policy))
            push!(tags, (; gap_share = share, gap_eur = gap, scale = m.scale, npv_effect_eur = m.effect))
            push!(sizing, (method = vm.name, gap_share = share, scenario = s.label, reachable = true, scale = m.scale, effect_eur = m.effect, gap_eur = gap))
        end
        out = run_designs([vm], designs, base, Ztr, Zev; tags, progress = false)
        append!(metrics, out.metrics; cols = :union)
    end
end

# extra tonnes against the baseline of the same method and public cost per extra tonne
b = metrics[metrics.is_baseline, :]
bm = Dict(r.method => r for r in eachrow(unique(b, :method)))
metrics = metrics[.!metrics.is_baseline, :]
metrics.extra_stored_2035_t = [r.stored_total_2035_t - bm[r.method].stored_total_2035_t for r in eachrow(metrics)]
metrics.extra_stored_lifetime_t = [r.stored_total_lifetime_t - bm[r.method].stored_total_lifetime_t for r in eachrow(metrics)]
metrics.cost_per_extra_tonne_eur = [e > 1.0 ? r.public_cost_eur / e : NaN for (r, e) in zip(eachrow(metrics), metrics.extra_stored_lifetime_t)]
metrics.baseline_p_invest = [bm[r.method].p_invest_total for r in eachrow(metrics)]
save_experiment(ctx, Dict("metrics" => metrics, "sizing" => sizing, "baseline" => select(unique(b, :method), :method, :static_npv_eur, :option_value_eur, :p_invest_total, :stored_total_2035_t, :stored_total_lifetime_t)))
for meth in unique(metrics.method), share in (0.5, 1.0, 1.5)
    println("\n-- ", meth, ", ", Int(100share), "% of the gap")
    s = metrics[(metrics.method .== meth) .& (metrics.gap_share .== share), :]
    for r in eachrow(s)
        @printf("  %-56s cost %6.1f m  P(inv) %.2f  by2035 %.2f  extra2035 %6.0f kt  EUR per extra t %6.1f\n", r.scenario, r.public_cost_eur / 1e6, r.p_invest_total, r.p_invest_by_2035, r.extra_stored_2035_t / 1e3, r.cost_per_extra_tonne_eur)
    end
end
