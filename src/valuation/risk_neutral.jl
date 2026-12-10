##### risk-neutral (Q) valuation, calibrated to the constant-rate NPV #####
#
# Under the constant-rate method prices follow their real-world (P) paths and everything is discounted at risk-free + premium.
# The baseline instead values under the risk-neutral measure Q and discounts at the risk-free rate only.
#
# Girsanov with a market price of risk λ_i for factor i (per unit of its volatility σ_i) changes the drift of the
# log-deviation to  dY = −κ Y dt − π_i dt + σ_i dW^Q,  π_i = λ_i σ_i  (κ = 0 for Brownian deviations). The shifted
# variable  Ỹ = Y + θ_i(t)  with  θ_i(t) = π_i · g(t − t0),  g(h) = h (Brownian) or (1 − e^{−κh})/κ (OU),
# is again a zero-mean deviation with the SAME persistence and variance, so
#   X_i(t) = m_i(t) exp(−θ_i(t)) · exp(Ỹ_i − ½ Var[Y_i(t)]).
# Hence the Q-model is the P-model with the mean path m_i replaced by m_i · exp(−θ_i): the simulation, the closed-form
# conditional means and puts, the policy code and the LSMC are all reused unchanged.
#
# One scalar λ is used: π_i = λ σ_i ρ_i, where ρ_i is the correlation of factor i's shock with a market proxy (the
# weighted sum of the standardised shocks). λ is chosen so that the NPV of immediate investment under (Q, risk-free
# rate) equals the NPV under (P, risk-free + premium) in the first decision year.

"Integral `∫₀ʰ e^{−κ(h−s)} ds` of the persistence: the time over which a constant drift shift accumulates in the log-deviation."
drift_integral(::BrownianDeviation, h::Real) = max(h, 0.0)
drift_integral(d::OUDeviation, h::Real) = h <= 0 ? 0.0 : (1 - exp(-d.κ * h)) / d.κ

"Volatility `σ` of a log-deviation."
vol(d::LogDeviation) = d.σ

"""
    market_loadings(model; weights = ones(nfactors)) -> Vector

Correlation `ρ_i` of each factor's annual shock with the market proxy `M = Σ_j w_j ε_j` (ε the standardised shocks):
`ρ = C w / sqrt(w' C w)` with `C = model.corr`.
"""
function market_loadings(model::ProcessModel; weights::AbstractVector{<:Real} = ones(nfactors(model)))
    length(weights) == nfactors(model) || throw(ArgumentError("weights must have length $(nfactors(model))"))
    w = float.(weights)
    return (model.corr * w) ./ sqrt(dot(w, model.corr * w))
end

"Risk premia `π_i = λ σ_i ρ_i` (per year, on the log scale) of the factors."
risk_premia(model::ProcessModel, λ::Real; weights = ones(nfactors(model))) =
    [λ * vol(f.dev) * ρ for (f, ρ) in zip(model.factors, market_loadings(model; weights))]

"""
    state_shift(model, λ, years; weights) -> Matrix

`θ_i(t)` for each of `years` (rows) and factor (columns): the amount by which the risk-neutral deviation exceeds the
real-world one at the same price, `Ỹ = Y + θ`.
"""
function state_shift(model::ProcessModel, λ::Real, years::AbstractVector{<:Integer}; weights = ones(nfactors(model)))
    π = risk_premia(model, λ; weights)
    return [π[i] * drift_integral(f.dev, t - model.t0) for t in years, (i, f) in enumerate(model.factors)]
end

"""
    risk_neutral_model(model, λ; weights) -> ProcessModel

The model under Q: same deviations and correlations, mean paths `m_i(t) · exp(−θ_i(t))`. With `λ = 0` the mean paths are
unchanged.
"""
function risk_neutral_model(model::ProcessModel, λ::Real; weights = ones(nfactors(model)))
    π = risk_premia(model, λ; weights)
    factors = map(enumerate(model.factors)) do (i, f)
        s = f.meanpath
        vals = [s[t] * exp(-π[i] * drift_integral(f.dev, t - model.t0)) for t in s.first_year:last_year(s)]
        PriceFactor(f.name, Series(s.first_year, vals), f.dev)
    end
    return ProcessModel(model.t0, factors, model.corr; y0 = model.y0)        # θ(t0) = 0: the starting state is the same
end

"""
    to_risk_neutral_states(Y, model, λ, years; weights) -> Array

Re-express real-world deviation paths `Y[path, date, factor]` (columns = `years`) in risk-neutral coordinates, `Ỹ = Y + θ`.
The same price then has the same value in both worlds, so an exercise rule fitted under Q can be applied to real-world
paths to obtain real-world (P) timing frequencies while the option VALUE stays a Q-expectation.
"""
function to_risk_neutral_states(Y::AbstractArray{<:Real,3}, model::ProcessModel, λ::Real,
                                years::AbstractVector{<:Integer}; weights = ones(nfactors(model)))
    size(Y, 2) == length(years) || throw(ArgumentError("Y has $(size(Y, 2)) dates, years has $(length(years))"))
    θ = state_shift(model, λ, years; weights)
    return Y .+ reshape(θ, 1, size(θ, 1), size(θ, 2))
end

"""
    risk_neutral_params(p; public_premium = 0.0) -> Params

Parameters for valuation under Q: the project is discounted at the real risk-free rate (`risk_premium = 0`) and public cost
at the real risk-free rate plus `public_premium` (default 0; a sensitivity).
"""
risk_neutral_params(p::Params; public_premium::Real = 0.0) =
    with(p; finance = with(p.finance; risk_premium = 0.0, public_premium = float(public_premium)))

"""
    calibrate_lambda(p, model; τ = p.first_year, weights, bracket = (0, 4), tol = 1e-10, kwargs...) -> NamedTuple

Market price of risk `λ` such that the NPV (base-year money) of investing in year `τ` at the expected prices equals the
constant-rate NPV: `NPV_Q(λ)` computed with `(risk_neutral_params(p), risk_neutral_model(model, λ))` equals `NPV_P`
computed with `(p, model)` (constant-rate method, discount rate = risk-free + premium). `kwargs` (removal rule, stacking,
participation, policy) are passed to `project_npv`. Bisection on `bracket`, by default the non-negative values (positive risk premia; NPV under Q is
not monotone for negative λ because a lower electricity price raises the NPV); throws if the bracket has no sign change.
Returns `(λ, premia, loadings, npv_target, npv_q, p_q, model_q)`.
"""
function calibrate_lambda(p::Params, model::ProcessModel; τ::Integer = p.first_year,
                          weights = ones(nfactors(model)), bracket = (0.0, 4.0), tol::Real = 1e-10, kwargs...)
    τ == model.t0 || throw(ArgumentError("calibration is done at the start year of the model (τ = $(model.t0)): the " *
        "starting state `model.y0` is the observed state only there"))
    y0 = model.y0
    target = npv_base_year(p, τ, project_npv(p, model, τ, y0; kwargs...))
    pq = risk_neutral_params(p)
    npv_q(λ) = npv_base_year(pq, τ, project_npv(pq, risk_neutral_model(model, λ; weights), τ, y0; kwargs...))
    g(λ) = npv_q(λ) - target
    a, b = float.(bracket)
    ga, gb = g(a), g(b)
    sign(ga) * sign(gb) <= 0 || throw(ArgumentError(
        "no market price of risk in [$a, $b] reproduces the constant-rate NPV ($(round(target; digits = 0))): " *
        "NPV under Q is $(round(ga; digits = 0)) and $(round(gb; digits = 0)) above/below the target at the ends"))
    for _ in 1:200
        c = (a + b) / 2
        gc = g(c)
        if sign(gc) == sign(ga)
            a, ga = c, gc
        else
            b, gb = c, gc
        end
        abs(b - a) < tol && break
    end
    λ = (a + b) / 2
    mq = risk_neutral_model(model, λ; weights)
    return (λ = λ, premia = risk_premia(model, λ; weights), loadings = market_loadings(model; weights),
            npv_target = target, npv_q = npv_q(λ), p_q = pq, model_q = mq)
end

"""
    RealWorld(model, λ; weights = ones)

The real-world (P) process model with the calibrated market price of risk `λ` (and the market-proxy `weights` used in the
calibration). Passed to `run_scenario` when the valuation is risk-neutral: the exercise rule is estimated and valued under Q,
and timing statistics are taken from real-world paths.
"""
struct RealWorld
    model::ProcessModel
    λ::Float64
    weights::Vector{Float64}
end
RealWorld(model::ProcessModel, λ::Real; weights::AbstractVector{<:Real} = ones(nfactors(model))) =
    RealWorld(model, float(λ), float.(weights))

"""
    evaluate_real_world(rule, exercise_value, rw::RealWorld, Z_eval, dates) -> LSMCResult

Apply the exercise `rule` (estimated under Q) to real-world paths simulated with the shocks `Z_eval`: the real-world
deviations are shifted into risk-neutral coordinates so that the same price gives the same exercise value. The `payoff`
of the result is not a value (it mixes the Q payoff with real-world frequencies); use it only for timing.
"""
function evaluate_real_world(rule::LSMCRule, exercise_value::Function, rw::RealWorld, Z_eval::AbstractArray{<:Real,3},
                             dates::AbstractVector{<:Integer})
    Y = simulate_deviations(rw.model, Z_eval[:, 1:(length(dates) - 1), :])
    return lsmc_evaluate(rule, exercise_value, to_risk_neutral_states(Y, rw.model, rw.λ, dates; weights = rw.weights))
end
