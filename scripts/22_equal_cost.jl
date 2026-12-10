# Instrument comparison at equal public cost and equal effect on the NPV of immediate investment.
# Run (repository root):  julia --threads auto --project=. scripts/22_equal_cost.jl [fast] [reference label]   (default reference "capex grant 20%")
# Input:  data/params/base.toml, data/params/scenarios/instruments.toml
# Output: results/experiments/equal_cost/{matched,metrics}.csv and provenance.toml
include(joinpath(@__DIR__, "lib_experiments.jl"))

ctx = experiment_context("equal_cost")
extra_args = filter(a -> a != "fast", ARGS)
reference = isempty(extra_args) ? "capex grant 20%" : first(extra_args)
p = ctx.p
# the grant window of the instrument set is dated in calendar years (2026-28)
scenarios = load_scenarios(joinpath(scenarios_dir(), "instruments.toml"))
baseline_s, rest = scenarios[1], scenarios[2:end]
ref = only(filter(s -> s.label == reference, scenarios))
methods = valuation_methods(p)
Ztr, Zev = experiment_shocks(p; n_train = ctx.n_train, n_eval = ctx.n_eval)

matched_rows, metrics = DataFrame(), DataFrame()
for vm in methods, basis in ("public cost", "NPV effect")
    println("== ", vm.name, " / equal ", basis)
    rd = design(ref)
    target = basis == "public cost" ?
        public_cost(vm.p, vm.model, Ztr, Zev, ref.policy; rd.removal, rd.stacking, rd.participation) :
        npv_effect(vm.p, vm.model, ref.policy; rd.removal, rd.stacking, rd.participation)
    @printf("reference '%s': %s %.2f m EUR\n", reference, basis, target / 1e6)
    designs = Scenario[]
    for s in rest
        d = design(s)
        m = basis == "public cost" ?
            match_public_cost(vm.p, vm.model, Ztr, Zev, s.policy; target, d.removal, d.stacking, d.participation, rtol = 0.01) :
            match_npv_effect(vm.p, vm.model, s.policy; target, d.removal, d.stacking, d.participation)
        achieved = basis == "public cost" ? m.cost : m.effect
        converged = basis == "public cost" ? m.converged : true
        @printf("  %-34s scale %7.3f  %s %.2f m%s\n", s.label, m.scale, basis, achieved / 1e6, converged ? "" : "  NOT CONVERGED")
        push!(matched_rows, (matching = basis, method = vm.name, scenario = s.label, channel = s.channel, scale = m.scale, target_eur = target,
                             achieved_eur = achieved, converged, matched_policy = join(string.(m.policy), "; ")))
        push!(designs, Scenario(s.label; channel = s.channel, d.removal, d.stacking, d.participation, policy = m.policy))
    end
    out = run_designs([vm], designs, baseline_s, Ztr, Zev)
    out.metrics.matching = fill(basis, nrow(out.metrics))
    append!(metrics, out.metrics; cols = :union)
end
metrics = metrics[.!metrics.is_baseline .| (metrics.matching .== "public cost"), :]   # one baseline row per method (the baseline does not depend on the basis)

save_experiment(ctx, Dict("matched" => matched_rows, "metrics" => metrics);
                extra = Dict("reference" => reference, "lambda" => [vm.λ for vm in methods][end]))
show(stdout, "text/plain", brief(metrics)); println()
