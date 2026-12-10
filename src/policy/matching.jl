##### equal-public-cost comparison #####
#
# Instruments differ in generosity, so they are compared after scaling each design to the same expected public cost
# ("equal-public-cost comparison"). `scaled(policy, s)` multiplies the generosity of every
# instrument by `s`; `match_public_cost` finds the `s` at which the expected public cost over the evaluation paths
# equals a target. The generosity parameter of each instrument is
#   CapexGrant `share` and `amount`;  FixedPremium `rate`;  CCfD `strike`;  PriceFloor `floor`;
#   TSCostReduction `delta` together with its public cost parameters (so the cost per unit of benefit is kept);
#   SupportWindow: that of the wrapped instrument (window and award probability are design features, not generosity).
# Public cost is the mean over ALL evaluation paths (paths that never invest cost nothing), in base-year money.

"Instrument with its generosity multiplied by `s ≥ 0`."
scaled(i::CapexGrant, s::Real) = CapexGrant(i.share * s, i.amount * s, i.support)
scaled(i::FixedPremium, s::Real) = FixedPremium(i.rate * s, i.duration, i.tonnes, i.support)
scaled(i::CCfD, s::Real) = CCfD(i.reference, i.strike * s, i.duration, i.symmetric, i.tonnes, i.volume_cap, i.support)
scaled(i::PriceFloor, s::Real) = PriceFloor(i.reference, i.floor * s, i.duration, i.tonnes, i.volume_cap, i.support)
scaled(i::TSCostReduction, s::Real) =
    TSCostReduction(i.delta * s, i.from_year, i.public_cost_per_tonne * s, i.public_lump_sum * s, i.support)
scaled(w::SupportWindow, s::Real) = SupportWindow(scaled(w.inner, s), w.t_open, w.t_close, w.award_probability)
scaled(policy::AbstractVector{<:PolicyInstrument}, s::Real) = PolicyInstrument[scaled(i, s) for i in policy]

"Largest admissible scale of an instrument (a grant share cannot exceed 1)."
max_scale(i::CapexGrant) = i.share > 0 ? 1 / i.share : Inf
max_scale(i::PolicyInstrument) = Inf
max_scale(w::SupportWindow) = max_scale(w.inner)
max_scale(policy::AbstractVector{<:PolicyInstrument}) = minimum(max_scale.(policy); init = Inf)

"""
    public_cost(p, model, Z_train, Z_eval, policy; removal, stacking, participation, degree, ndates) -> Float64

Expected public cost (base-year money, mean over all evaluation paths) of `policy`, with the exercise rule re-estimated for
that policy.
"""
function public_cost(p::Params, model::ProcessModel, Z_train::AbstractArray{<:Real,3}, Z_eval::AbstractArray{<:Real,3},
                     policy::AbstractVector{<:PolicyInstrument}; removal::RemovalRule = PriceLock(),
                     stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory,
                     degree::Integer = p.numerics.basis_degree, ndates::Integer = p.numerics.ndates)
    res = lsmc_option(p, model, Z_train, Z_eval; degree, ndates, removal, stacking, participation, policy)
    return mean_public_cost(p, model, res; removal, stacking, participation, policy).value
end

"""
    match_public_cost(p, model, Z_train, Z_eval, policy; target, rtol = 0.01, ..., verbose = false)
        -> (scale, policy, cost, target, iterations, converged)

Scale `policy` by the factor `s` at which its expected public cost equals `target` (base-year money), within a relative
tolerance `rtol` of the target. The shocks are fixed, so the cost is a deterministic function of `s`; it is assumed to rise
with `s` (more generous, more public cost) and to be below the target at `s = 0`. The factor is found by doubling from
`s0` until the target is bracketed and then by the Illinois variant of regula falsi. Throws if the target cannot be reached
within the admissible scales (`max_scale`) or `maxscale`.
"""
function match_public_cost(p::Params, model::ProcessModel, Z_train::AbstractArray{<:Real,3}, Z_eval::AbstractArray{<:Real,3},
                           policy::AbstractVector{<:PolicyInstrument}; target::Real, removal::RemovalRule = PriceLock(),
                           stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory,
                           degree::Integer = p.numerics.basis_degree, ndates::Integer = p.numerics.ndates,
                           rtol::Real = 0.01, s0::Real = 1.0, maxscale::Real = 1e3, maxiter::Integer = 40,
                           verbose::Bool = false)
    target > 0 || throw(ArgumentError("target public cost must be positive"))
    isempty(policy) && throw(ArgumentError("policy has no instruments to scale"))
    smax = min(max_scale(policy), maxscale)
    iters = 0
    function cost(s)
        iters += 1
        c = public_cost(p, model, Z_train, Z_eval, scaled(policy, s); removal, stacking, participation, degree, ndates)
        verbose && println("  scale ", round(s; sigdigits = 5), "  cost ", round(c / 1e6; digits = 3), " m  (target ", round(target / 1e6; digits = 3), " m)")
        return c
    end
    ok(c) = abs(c - target) <= rtol * target
    finish(s, c) = (scale = s, policy = scaled(policy, s), cost = c, target = float(target), iterations = iters, converged = ok(c))

    # bracket [lo, hi] with f(lo) < 0 < f(hi); f = cost - target
    s = min(float(s0), smax)
    c = cost(s)
    ok(c) && return finish(s, c)
    lo, flo, hi, fhi = 0.0, -float(target), NaN, NaN
    if c < target
        lo, flo = s, c - target
        while true
            s >= smax && throw(ArgumentError("target public cost $(round(target / 1e6; digits = 2)) m is not reachable: at the " *
                "largest admissible scale $(round(smax; sigdigits = 4)) the cost is only $(round(c / 1e6; digits = 2)) m"))
            s = min(2s, smax)
            c = cost(s)
            ok(c) && return finish(s, c)
            c >= target && break
            lo, flo = s, c - target
        end
        hi, fhi = s, c - target
    else
        hi, fhi = s, c - target
    end
    side = 0
    s_best, c_best = s, c
    for _ in 1:maxiter
        s = (lo * fhi - hi * flo) / (fhi - flo)                  # regula falsi
        (isfinite(s) && lo < s < hi) || (s = (lo + hi) / 2)
        c = cost(s)
        s_best, c_best = s, c
        ok(c) && return finish(s, c)
        if c < target
            lo, flo = s, c - target
            side == -1 && (fhi /= 2)                              # Illinois: halve the stale end
            side = -1
        else
            hi, fhi = s, c - target
            side == 1 && (flo /= 2)
            side = 1
        end
    end
    return finish(s_best, c_best)
end
