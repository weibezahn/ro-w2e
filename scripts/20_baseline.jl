# Baseline without support: option value against investing now, exercise timing, two removal-sales rules.
# Run (repository root):  julia --threads auto --project=. scripts/20_baseline.jl   (no `fast` option)
# Input:  data/params/base.toml
# Output: results/baseline/*.csv and provenance.toml

using WtECCSTiming, StableRNGs, DataFrames, Printf

p = load_params()
model = process_model(p)
nt = p.numerics
nf = nfactors(model)

# common random numbers: the same shocks for every scenario
rng = StableRNG(nt.seed)
Z_train = draw_shocks(rng, nt.n_paths_train, nt.ndates - 1, nf)
Z_eval = draw_shocks(rng, nt.n_paths_eval, nt.ndates - 1, nf)

scenarios = [
    ("price_lock", "price-lock rule: removal price locked at the decision date for the contract years, spot price afterwards", PriceLock()),
    ("spot", "removal units sold at the spot price every year, no non-additionality discount", OfftakeSpot(share = 0.0, years = 10)),
]

runs = RunSummary[]
for (label, _, removal) in scenarios
    t = @elapsed run = run_scenario(p, model, Z_train, Z_eval; label, removal)
    push!(runs, run)
    @printf("%-12s option value %7.1f +- %.1f m EUR | static NPV %7.1f m | never invests %4.1f%% | %.0fs\n", label,
            run.result.value / 1e6, run.result.stderr / 1e6, run.static_npv / 1e6, 100 * never_invests(run.result), t)
end

metrics = reduce(vcat, [metrics_table(r) for r in runs])
distribution = reduce(vcat, [exercise_distribution_table(r) for r in runs])
boundary = reduce(vcat, [exercise_boundary(p, model, r) for r in runs])
costs = reduce(vcat, [cost_breakdown_table(r) for r in runs])

# NPV breakdown at the first and the last decision date at the starting state of the model (model.y0)
breakdown = DataFrame()
for ((label, _, removal), τ) in Iterators.product(scenarios, (p.first_year, p.first_year + nt.ndates - 1))
    bd = npv_breakdown(p, model, τ, model.y0; removal)
    insertcols!(bd, 1, :scenario => label, :decision_year => τ)
    append!(breakdown, bd)
end

dir = joinpath(dirname(@__DIR__), "results", "baseline")
paths = write_results(dir, Dict("metrics" => metrics, "exercise_distribution" => distribution,
                                "exercise_boundary" => boundary, "cost_breakdown" => costs, "npv_breakdown" => breakdown);
                      extra = Dict("script" => "20_baseline.jl", "n_paths_train" => nt.n_paths_train,
                                   "n_paths_eval" => nt.n_paths_eval, "seed" => nt.seed, "basis_degree" => nt.basis_degree,
                                   "ndates" => nt.ndates, "scenarios" => [first(s) for s in scenarios]))
println("\nwritten to $dir:")
foreach(f -> println("  ", basename(f)), paths)

println("\nExercise distribution (share of paths investing for the first time):")
for r in runs
    d = exercise_distribution(r.result)
    println("  ", rpad(r.label, 12), join([@sprintf("%d:%4.1f%%", y, 100q) for (y, q) in zip(d.year, d.p_exercise)], "  "),
            @sprintf("  never:%4.1f%%", 100d.p_never))
end
