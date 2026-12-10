# The three channels through which policy changes timing: level, volatility, window.
# Run (repository root):  julia --threads auto --project=. scripts/23_channels.jl [fast]
# Input:  data/params/base.toml
# Output: results/experiments/channels/{metrics,distribution}.csv and provenance.toml
include(joinpath(@__DIR__, "lib_experiments.jl"))

ctx = experiment_context("channels")
p = ctx.p
methods = valuation_methods(p)
Ztr, Zev = experiment_shocks(p; n_train = ctx.n_train, n_eval = ctx.n_eval)
t0, nd = p.first_year, p.numerics.ndates
base = Scenario("baseline"; channel = "none")

all_metrics, all_dist = DataFrame(), DataFrame()
add!(out) = (append!(all_metrics, out.metrics; cols = :union); append!(all_dist, out.distribution; cols = :union))

# (a) level -----------------------------------------------------------------------------------------------------------------
println("(a) level")
designs, tags = Scenario[], NamedTuple[]
for rate in (10.0, 25.0, 50.0, 75.0, 100.0)
    push!(designs, Scenario("premium $(Int(rate)) EUR/t"; channel = "level", policy = [FixedPremium(rate = rate, duration = 10, tonnes = :biogenic)]))
    push!(tags, (; sweep = "premium (EUR/t)", x = rate))
end
# reference level: the Danish NECCS fund's 2024 award (ENS award page of 17 April 2024, archived in data/raw/removal_units, see data/raw/MANIFEST.csv): support of 968.5, 1,117.5 and
# 2,600 DKK/t for 130,700, 25,000 and 4,650 t/year, paid for 8 years: volume-weighted 1,039 DKK/t
neccs_dkk = (968.5 * 130_700 + 1_117.5 * 25_000 + 2_600.0 * 4_650) / (130_700 + 25_000 + 4_650)
neccs_eur = neccs_dkk / p.markets.fx_dkk_per_eur
push!(designs, Scenario("premium $(round(Int, neccs_eur)) EUR/t, 8 years (NECCS level)"; channel = "level",
                        policy = [FixedPremium(rate = neccs_eur, duration = 8, tonnes = :biogenic)]))
push!(tags, (; sweep = "NECCS reference (EUR/t, 8 years)", x = neccs_eur))
for share in (0.1, 0.2, 0.3, 0.4)
    push!(designs, Scenario("grant $(Int(round(100share)))%"; channel = "level", policy = [CapexGrant(share = share)]))
    push!(tags, (; sweep = "capex grant (share)", x = share))
end
add!(run_designs(methods, designs, base, Ztr, Zev; tags, progress = true))

# (b) volatility ---------------------------------------------------------------------------------------------------------------
println("(b) volatility")
for vm in methods
    designs, tags = Scenario[], NamedTuple[]
    for (ref, kind, sweep) in ((:ets, :fossil, "mean-preserving ETS contract (coverage)"), (:ne, :biogenic, "mean-preserving removal-price contract (coverage)"))
        for cover in (0.25, 0.5, 0.75, 1.0)
            cap = cover * annual_tonnes(p, kind)
            tpl = [CCfD(reference = ref, strike = 1.0, duration = 10, tonnes = kind, volume_cap = cap)]
            m = match_npv_effect(vm.p, vm.model, tpl)
            push!(designs, Scenario("$(ref) contract, coverage $(Int(100cover))%"; channel = "volatility", policy = m.policy))
            push!(tags, (; sweep, x = cover, strike = m.scale, npv_effect_eur = m.effect))
        end
    end
    for floor in (80.0, 120.0, 160.0, 200.0)
        push!(designs, Scenario("removal floor $(Int(floor))"; channel = "volatility", policy = [PriceFloor(floor = floor, duration = 10)]))
        push!(tags, (; sweep = "removal-price floor (EUR/t)", x = floor, strike = NaN, npv_effect_eur = npv_effect(vm.p, vm.model, [PriceFloor(floor = floor, duration = 10)])))
    end
    add!(run_designs([vm], designs, base, Ztr, Zev; tags, progress = true))
end

# (c) window -------------------------------------------------------------------------------------------------------------------
println("(c) window")
designs, tags = Scenario[], NamedTuple[]
for close in t0:(t0 + nd - 1)
    push!(designs, Scenario("grant 30%, open $t0-$close"; channel = "window", policy = [SupportWindow(CapexGrant(share = 0.3), t0, close)]))
    push!(tags, (; sweep = "grant 30%: last year open", x = float(close)))
end
add!(run_designs(methods, designs, base, Ztr, Zev; tags, progress = true))

# a baseline row per method is repeated by every call: keep one
unique!(all_dist, [:method, :scenario, :year])
all_metrics = all_metrics[.!all_metrics.is_baseline .| .!nonunique(select(all_metrics, :method, :is_baseline)), :]
save_experiment(ctx, Dict("metrics" => all_metrics, "distribution" => all_dist))
show(stdout, "text/plain", brief(all_metrics)); println()
