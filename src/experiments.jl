##### building blocks of the experiment scripts #####
#
# `ValuationMethod` bundles what a run needs under one valuation: the parameters and process model used for valuation and,
# for the calibrated risk-neutral method, the real-world model for timing. `valuation_methods` builds both methods
# from one parameter set. `run_designs` runs a list of designs against a baseline on the same shocks and returns tidy tables.
# `match_npv_effect` scales a policy until its effect on the NPV of immediate investment equals a target (zero = a
# "mean-preserving" contract that changes risk but not the expected value at the first decision date).

"""
    ValuationMethod(name, p, model, realworld)

A valuation method: the parameters `p` and process `model` used for the valuation (risk-neutral: `risk_neutral_params`,
`risk_neutral_model`), the `RealWorld` timing model (`nothing` for the constant-rate method) and the calibrated `λ`.
"""
struct ValuationMethod
    name::String
    p::Params
    model::ProcessModel
    realworld::Union{Nothing,RealWorld}
    λ::Float64
end

"""
    valuation_methods(p; methods = (:constant_rate, :risk_neutral), weights = ones, public_premium = 0.0) -> Vector{ValuationMethod}

The constant-rate method (real-world paths, one constant risk-adjusted rate) and/or the calibrated risk-neutral method,
both built from the parameter set `p`. `weights` is the market proxy of the calibration.
"""
function valuation_methods(p::Params; methods = (:constant_rate, :risk_neutral), weights = nothing, public_premium::Real = 0.0)
    model = process_model(p)
    w = weights === nothing ? ones(nfactors(model)) : float.(weights)
    out = ValuationMethod[]
    for m in methods
        if m === :constant_rate
            push!(out, ValuationMethod("constant-rate", p, model, nothing, 0.0))
        elseif m === :risk_neutral
            cal = calibrate_lambda(p, model; weights = w)
            pq = risk_neutral_params(p; public_premium)
            push!(out, ValuationMethod("calibrated risk-neutral", pq, cal.model_q, RealWorld(model, cal.λ; weights = w), cal.λ))
        else
            throw(ArgumentError("unknown valuation method :$m (use :constant_rate or :risk_neutral)"))
        end
    end
    return out
end

"Common random numbers for an experiment: `(Z_train, Z_eval)` with `ndates − 1` steps and one column per factor."
function experiment_shocks(p::Params; n_train::Integer = 30_000, n_eval::Integer = 60_000, ndates::Integer = p.numerics.ndates,
                           seed::Integer = p.numerics.seed, nfactors::Integer = 3)
    return (draw_shocks(StableRNG(seed), n_train, ndates - 1, nfactors),
            draw_shocks(StableRNG(seed + 1), n_eval, ndates - 1, nfactors))
end

"""
    run_designs(methods, designs, baseline, Z_train, Z_eval; tags = fill((;), length(designs)), kwargs...)
        -> (metrics, distribution)

Run `baseline` and every design (all `Scenario`s) with every valuation method on the same shocks. `metrics` has one row per
(method, design) with the paired acceleration and efficiency ratios against that method's baseline (the baseline itself is the
first row of each method); `tags[i]` (a `NamedTuple`) adds columns identifying a design in a sweep. `kwargs` go to
`run_scenario` (`degree`, `ndates`, `horizons`).
"""
function run_designs(methods::AbstractVector{ValuationMethod}, designs::AbstractVector{Scenario}, baseline::Scenario,
                     Z_train::AbstractArray{<:Real,3}, Z_eval::AbstractArray{<:Real,3};
                     tags::AbstractVector = fill((;), length(designs)), progress::Bool = false, kwargs...)
    length(tags) == length(designs) || throw(ArgumentError("tags must have one entry per design"))
    metrics, dist = DataFrame(), DataFrame()
    function add!(run, base, tag, is_base)
        row = metrics_table(run; baseline = is_base ? nothing : base)
        insertcols!(row, 1, :method => methods_name[], :is_baseline => is_base, :channel => channel[])
        for (k, v) in pairs(tag)
            insertcols!(row, k => v)
        end
        append!(metrics, row; cols = :union)
        d = exercise_distribution_table(run)
        insertcols!(d, 1, :method => methods_name[])
        append!(dist, d; cols = :union)
    end
    methods_name, channel = Ref(""), Ref("")
    for vm in methods
        methods_name[] = vm.name
        run(s) = run_scenario(vm.p, vm.model, Z_train, Z_eval, s; realworld = vm.realworld, kwargs...)
        base = run(baseline)
        channel[] = baseline.channel
        add!(base, base, (;), true)
        for (s, tag) in zip(designs, tags)
            progress && println("  [", vm.name, "] ", s.label)
            channel[] = s.channel
            add!(run(s), base, tag, false)
        end
    end
    return (metrics = metrics, distribution = dist)
end

"""
    npv_effect(p, model, policy; removal, stacking, participation) -> Float64

Change of the NPV of immediate investment (first decision year, at the model's starting state, base-year money) caused by
`policy`, relative to no policy.
"""
function npv_effect(p::Params, model::ProcessModel, policy::AbstractVector{<:PolicyInstrument};
                    removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory)
    τ, y0 = p.first_year, model.y0
    with_p = project_npv(p, model, τ, y0; removal, stacking, participation, policy)
    without = project_npv(p, model, τ, y0; removal, stacking, participation)
    return npv_base_year(p, τ, with_p - without)
end

"""
    match_npv_effect(p, model, policy; target = 0.0, ..., rtol = 1e-9, maxscale = 1e4) -> (scale, policy, effect)

Scale `policy` (generosity multiplied by `scale`) until `npv_effect` equals `target` (base-year money). The effect is
assumed to rise with the scale. With `target = 0` and a symmetric contract for difference this gives the strike at which the
contract is worth nothing in expectation at the first decision date: it changes the risk of the project but not its
expected value (the mean-preserving volatility channel).
"""
function match_npv_effect(p::Params, model::ProcessModel, policy::AbstractVector{<:PolicyInstrument}; target::Real = 0.0,
                          removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                          participation::Symbol = :mandatory, rtol::Real = 1e-9, maxscale::Real = 1e4)
    isempty(policy) && throw(ArgumentError("policy has no instruments to scale"))
    smax = min(max_scale(policy), maxscale)
    f(s) = npv_effect(p, model, scaled(policy, s); removal, stacking, participation) - target
    lo, hi = 0.0, min(1.0, smax)
    flo = f(lo)
    flo <= 0 || throw(ArgumentError("the policy already exceeds the target effect at zero generosity"))
    while f(hi) < 0
        hi >= smax && throw(ArgumentError("target NPV effect $(round(target / 1e6; digits = 2)) m is not reachable " *
                                          "within scales up to $(round(smax; sigdigits = 4))"))
        lo = hi
        hi = min(2hi, smax)
    end
    for _ in 1:200
        mid = (lo + hi) / 2
        f(mid) < 0 ? (lo = mid) : (hi = mid)
        abs(hi - lo) <= rtol * max(hi, 1.0) && break
    end
    s = (lo + hi) / 2
    return (scale = s, policy = scaled(policy, s), effect = npv_effect(p, model, scaled(policy, s); removal, stacking, participation))
end

"Captured tonnes per year of the kind `which` (`:biogenic`, `:fossil`, `:all`) in the first operating year of an investment decided in the first year."
function annual_tonnes(p::Params, which::Symbol = :all)
    c = co2_captured(p, p.first_year + p.plant.buildtime)
    return which === :biogenic ? c.biogenic : which === :fossil ? c.fossil : c.total
end
