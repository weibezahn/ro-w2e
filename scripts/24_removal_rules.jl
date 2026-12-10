# Carbon-removal market design: enabling offtake and stacking rules.
# Run (repository root):  julia --threads auto --project=. scripts/24_removal_rules.jl [fast]
# Input:  data/params/base.toml
# Output: results/experiments/removal_rules/{metrics,distribution}.csv and provenance.toml
include(joinpath(@__DIR__, "lib_experiments.jl"))

ctx = experiment_context("removal_rules")
p = ctx.p
methods = valuation_methods(p)
Ztr, Zev = experiment_shocks(p; n_train = ctx.n_train, n_eval = ctx.n_eval)
spot = OfftakeSpot(share = 0.0, years = 10)
base = Scenario("baseline (spot)"; channel = "none", removal = spot)

# (a) enabling offtake -----------------------------------------------------------------------------------------------------
println("(a) enabling offtake")
designs, tags = Scenario[Scenario("price-lock rule"; channel = "offtake", removal = PriceLock())], NamedTuple[(; sweep = "price-lock rule", share = NaN, premium = NaN)]
for premium in (0.0, 0.1, 0.25, 0.5), share in (0.25, 0.5, 0.75, 1.0)
    push!(designs, Scenario("offtake share $(Int(100share))%, premium $(Int(100premium))%"; channel = "offtake",
                            removal = OfftakeSpot(share = share, years = 10, premium = premium)))
    push!(tags, (; sweep = "enabling offtake", share, premium))
end
out_a = run_designs(methods, designs, base, Ztr, Zev; tags, progress = true)

# (b) stacking -------------------------------------------------------------------------------------------------------------
println("(b) stacking")
rules = [("full stacking", FullStacking()), ("proportional", ProportionalAttribution()), ("clawback 90%", Clawback(share = 0.9)),
         ("exclusion", Exclusion())]
supports = [("grant 20%", [CapexGrant(share = 0.2)]), ("premium 50 EUR/t", [FixedPremium(rate = 50.0, duration = 10, tonnes = :biogenic)])]
designs, tags = Scenario[], NamedTuple[]
for (sname, pol) in supports, (rname, rule) in rules, part in (:mandatory, :voluntary)
    push!(designs, Scenario("$sname / $rname / $part"; channel = "stacking", removal = spot, stacking = rule, participation = part, policy = pol))
    push!(tags, (; sweep = "stacking", support = sname, rule = rname, participation = String(part)))
end
out_b = run_designs(methods, designs, base, Ztr, Zev; tags, progress = true)

metrics = vcat(out_a.metrics, out_b.metrics[.!out_b.metrics.is_baseline, :]; cols = :union)
dist = vcat(out_a.distribution, out_b.distribution; cols = :union)
unique!(dist, [:method, :scenario, :year])
save_experiment(ctx, Dict("metrics" => metrics, "distribution" => dist);
                extra = Dict("baseline" => "pure spot sales without support", "offtake_years" => 10))
show(stdout, "text/plain", brief(metrics)); println()
