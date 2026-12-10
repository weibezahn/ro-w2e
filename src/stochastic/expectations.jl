##### analytic conditional expectations #####
#
# Seen from year s with log-deviation Y_s = y, the price in year t ≥ s is lognormal:
#   log X_t ~ N(μ, v)   with  μ = ln m(t) + a·y − ½ V(t − t0),   v = condvar(t − s),   a = persistence(t − s),
# where V(t − t0) = Var[Y_t] seen from t0. These give closed forms for E[X_t | Y_s] and for the option-like
# payoffs E[max(K − X_t, 0) | Y_s] (needed for a CCfD) without nested simulation.

"Standard normal cumulative distribution function."
normcdf(x::Real) = 0.5 * erfc(-x / sqrt(2.0))

"Parameters `(μ, v)` of log X_t for factor `i` given `Y_s = y`; `μ = -Inf` if the expected path is zero."
function lognormal_state(model::ProcessModel, i::Integer, y::Real, s::Integer, t::Integer)
    t >= s || throw(ArgumentError("target year $t is before the observation year $s"))
    f = model.factors[i]
    m = f.meanpath[t]
    h = t - s
    μ = m > 0 ? log(m) + persistence(f.dev, h) * y - 0.5 * condvar(f.dev, t - model.t0) : -Inf
    return (μ = μ, v = condvar(f.dev, h))
end

"""
    cond_mean(model, i, y, s, t)

`E[X_i(t) | Y_i(s) = y]`. With `y = 0` and `s = t0` this equals the mean path `m_i(t)`.
"""
function cond_mean(model::ProcessModel, i::Integer, y::Real, s::Integer, t::Integer)
    μ, v = lognormal_state(model, i, y, s, t)
    return exp(μ + 0.5 * v)
end

"""
    cond_put(model, i, y, s, t, K)

`E[max(K − X_i(t), 0) | Y_i(s) = y]`, the expected shortfall below a strike `K` (lognormal formula).
"""
function cond_put(model::ProcessModel, i::Integer, y::Real, s::Integer, t::Integer, K::Real)
    μ, v = lognormal_state(model, i, y, s, t)
    K <= 0 && return 0.0
    μ == -Inf && return float(K)                       # price is identically zero
    v == 0 && return max(K - exp(μ), 0.0)
    σ = sqrt(v)
    d1 = (μ + v - log(K)) / σ
    d2 = d1 - σ
    return K * normcdf(-d2) - exp(μ + 0.5 * v) * normcdf(-d1)
end

"""
    cond_call(model, i, y, s, t, K)

`E[max(X_i(t) − K, 0) | Y_i(s) = y]`.
"""
function cond_call(model::ProcessModel, i::Integer, y::Real, s::Integer, t::Integer, K::Real)
    # put-call parity: E[max(X-K,0)] = E[X] - K + E[max(K-X,0)]
    K <= 0 && return cond_mean(model, i, y, s, t) - K
    return cond_mean(model, i, y, s, t) - K + cond_put(model, i, y, s, t, K)
end
