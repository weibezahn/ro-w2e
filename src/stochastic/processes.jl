##### stochastic price processes #####
#
# Each price factor is   X_i(t) = m_i(t) · exp( Y_i(t) − ½ Var[Y_i(t)] ),
# where m_i(t) is the deterministic expected path (E[X_i(t)] = m_i(t) seen from the start year t0)
# and Y_i is a zero-mean log-deviation with Y_i(t0) = 0:
#   BrownianDeviation  dY = σ dW                 (GBM-like; Var[Y_t] = σ² (t − t0))
#   OUDeviation        dY = −κ Y dt + σ dW       (log-OU around the mean path; stationary variance σ²/(2κ))
# This nests GBM with drift (m(t) = X0·e^{μt}) and log-OU around a long-run path.
# The Markov state of the system is the vector Y; prices are a deterministic function of (Y, t).
# State vector order is (ETS, NE, electricity) = (P_ETS, P_NE, P_el).

abstract type LogDeviation end

"Brownian log-deviation, `Y_t = σ W_t`."
struct BrownianDeviation <: LogDeviation
    σ::Float64
    function BrownianDeviation(σ::Real)
        σ >= 0 || throw(ArgumentError("σ must be non-negative"))
        new(σ)
    end
end

"Ornstein-Uhlenbeck log-deviation, `dY = −κ Y dt + σ dW`, `Y_0 = 0`."
struct OUDeviation <: LogDeviation
    σ::Float64
    κ::Float64
    function OUDeviation(σ::Real, κ::Real)
        σ >= 0 || throw(ArgumentError("σ must be non-negative"))
        κ > 0 || throw(ArgumentError("κ must be positive"))
        new(σ, κ)
    end
end

"Factor by which the conditional mean of Y decays over a horizon of `h` years: E[Y_{s+h} | Y_s] = persistence · Y_s."
persistence(::BrownianDeviation, h::Real) = 1.0
persistence(d::OUDeviation, h::Real) = exp(-d.κ * h)

"Conditional variance of Y over a horizon of `h` years (also Var[Y_t] seen from t0 with h = t − t0)."
condvar(d::BrownianDeviation, h::Real) = d.σ^2 * h
condvar(d::OUDeviation, h::Real) = d.σ^2 * (1 - exp(-2 * d.κ * h)) / (2 * d.κ)

"One price factor: name, expected path m(t) [calendar years] and log-deviation process."
struct PriceFactor
    name::Symbol
    meanpath::Series
    dev::LogDeviation
end

"""
    ProcessModel(t0, factors, corr; y0 = zeros)

Correlated price factors observed from start year `t0` in the state `y0` (log-deviations; the default start of simulations
and calibration). `corr` is the correlation matrix of the annual
shocks (Cholesky factor stored). Annual shocks are drawn with the exact discretisation of each
log-deviation, so there is no time-stepping error; for OU factors the correlation of the exact
increments is approximately (not exactly) `corr`.
"""
struct ProcessModel
    t0::Int
    factors::Vector{PriceFactor}
    corr::Matrix{Float64}
    chol::Matrix{Float64}      # lower-triangular L with corr = L L'
    y0::Vector{Float64}        # observed log-deviation state in year t0 (zero = on the expected path)
    function ProcessModel(t0::Integer, factors::Vector{PriceFactor}, corr::AbstractMatrix{<:Real};
                          y0::AbstractVector{<:Real} = zeros(length(factors)))
        n = length(factors)
        size(corr) == (n, n) || throw(ArgumentError("corr must be $n × $n"))
        length(y0) == n || throw(ArgumentError("y0 must have length $n"))
        C = Symmetric(float.(corr))
        all(isapprox.(diag(C), 1.0)) || throw(ArgumentError("corr must have a unit diagonal"))
        isposdef(C) || throw(ArgumentError("corr must be positive definite"))
        L = Matrix(cholesky(C).L)
        new(Int(t0), factors, Matrix(C), L, float.(y0))
    end
end

nfactors(m::ProcessModel) = length(m.factors)
factor_index(m::ProcessModel, name::Symbol) = findfirst(f -> f.name == name, m.factors)

"""
    process_model(p::Params) -> ProcessModel

Model from the parameter set: ETS and electricity mean paths are the price series,
the removal-price mean path is `ne_price_initial · exp(ne_drift · (t − first_year))`; each deviation has the volatility
in `p.processes` and is Brownian if its κ is zero and Ornstein-Uhlenbeck otherwise; the starting state is
`(y0_ets, y0_ne, y0_el)`. Factor order: ETS, NE, electricity.
"""
function process_model(p::Params)
    pr = p.processes
    ne_path = Series(p.first_year,
        [p.markets.ne_price_initial * exp(pr.ne_drift * (t - p.first_year)) for t in years(p)])
    dev(σ, κ) = κ > 0 ? OUDeviation(σ, κ) : BrownianDeviation(σ)
    factors = [PriceFactor(:ets, p.series.price_ets, dev(pr.ets_sigma, pr.ets_kappa)),
               PriceFactor(:ne, ne_path, dev(pr.ne_sigma, pr.ne_kappa)),
               PriceFactor(:el, p.series.price_el, dev(pr.el_sigma, pr.el_kappa))]
    corr = [1.0 pr.corr_ets_ne pr.corr_ets_el;
            pr.corr_ets_ne 1.0 pr.corr_el_ne;
            pr.corr_ets_el pr.corr_el_ne 1.0]
    return ProcessModel(p.first_year, factors, corr; y0 = [pr.y0_ets, pr.y0_ne, pr.y0_el])
end

##### random numbers (common random numbers) #####

"""
    draw_shocks(rng, npaths, nsteps, nfactors; antithetic = false) -> Array{Float64,3}

Independent standard normal shocks, array indexed `[path, step, factor]`. Draw them once and reuse the
same array for every policy scenario (common random numbers), so differences between scenarios are
not simulation noise. With `antithetic = true` the second half of the paths is the negative of the
first half (`npaths` must be even). Use a `StableRNG` for results that do not change across Julia versions.
"""
function draw_shocks(rng::AbstractRNG, npaths::Integer, nsteps::Integer, nfactors::Integer;
                     antithetic::Bool = false)
    if antithetic
        iseven(npaths) || throw(ArgumentError("npaths must be even for antithetic variates"))
        Z = randn(rng, npaths ÷ 2, nsteps, nfactors)
        return vcat(Z, -Z)
    end
    return randn(rng, npaths, nsteps, nfactors)
end

##### simulation #####

"""
    simulate_deviations(model, Z; y0 = model.y0) -> Array{Float64,3}

Simulate the log-deviation state `Y[path, k+1, factor]`, k = 0..nsteps (annual steps), from shocks
`Z[path, step, factor]` (independent standard normals), starting at `y0`. Correlation is applied with
the Cholesky factor of `model.corr`. Column k+1 corresponds to year `start + k`.
"""
function simulate_deviations(model::ProcessModel, Z::AbstractArray{<:Real,3};
                             y0::AbstractVector{<:Real} = model.y0)
    npaths, nsteps, nf = size(Z)
    nf == nfactors(model) || throw(ArgumentError("Z has $nf factors, model has $(nfactors(model))"))
    length(y0) == nf || throw(ArgumentError("y0 must have length $nf"))
    a = [persistence(f.dev, 1) for f in model.factors]
    s = [sqrt(condvar(f.dev, 1)) for f in model.factors]
    Y = Array{Float64}(undef, npaths, nsteps + 1, nf)
    Y[:, 1, :] .= reshape(float.(y0), 1, nf)
    for k in 1:nsteps
        ε = view(Z, :, k, :) * model.chol'                       # correlated standard normal shocks
        for i in 1:nf
            @views Y[:, k + 1, i] .= a[i] .* Y[:, k, i] .+ s[i] .* ε[:, i]
        end
    end
    return Y
end

"""
    price_from_state(model, i, y, t)

Price of factor `i` in calendar year `t` given its log-deviation `y`: `m_i(t) · exp(y − ½ Var[Y_i(t)])`.
Works with scalars and arrays of `y` (broadcast).
"""
function price_from_state(model::ProcessModel, i::Integer, y, t::Integer)
    f = model.factors[i]
    return f.meanpath[t] .* exp.(y .- 0.5 * condvar(f.dev, t - model.t0))
end

"""
    simulate_prices(model, Y, first_year) -> Array{Float64,3}

Prices `X[path, k+1, factor]` for the deviations `Y[path, k+1, factor]`, where column k+1 is year `first_year + k`.
"""
function simulate_prices(model::ProcessModel, Y::AbstractArray{<:Real,3}, first_year::Integer = model.t0)
    _, ncols, nf = size(Y)
    X = similar(Y, Float64)
    for i in 1:nf, k in 1:ncols
        @views X[:, k, i] .= price_from_state(model, i, Y[:, k, i], first_year + k - 1)
    end
    return X
end
