##### calibration of the price processes from observed data #####
#
# The model's log-deviations are either Brownian (`BrownianDeviation`, volatility σ) or Ornstein-Uhlenbeck (`OUDeviation`, volatility σ
# and mean-reversion speed κ), in continuous time with the year as the unit. The estimators below recover these parameters from a series
# of observed log prices (e.g. monthly averages) and report standard errors.
#
#   fit_ou         exact-discretisation regression of an OU process: x_{t+1} = c + a·x_t + ε,  a = exp(−κ·dt),
#                  Var ε = σ²(1 − a²)/(2κ). For the maximum-likelihood estimate of a Gaussian AR(1) the regression is exact.
#   fit_brownian   volatility and drift of log-price changes.
#   deseasonalize  removes the month-of-year means (seasonal pattern) before fitting.
# Observations at monthly frequency are averages over the month rather than point values; for the annual decision grid this is an
# accepted approximation (it understates volatility slightly).

"Result of `fit_ou`: parameters and standard errors; `θ` is the long-run mean of the (log) series, `n` the number of transitions."
struct OUFit
    κ::Float64
    θ::Float64
    σ::Float64
    se_κ::Float64
    se_θ::Float64
    se_σ::Float64
    n::Int
    dt::Float64
end

"""
    fit_ou(x, dt) -> OUFit

Estimate an Ornstein-Uhlenbeck process `dx = κ(θ − x)dt + σ dW` from equally spaced observations `x` (spacing `dt` in years).
Standard errors come from the OLS covariance of the AR(1) regression and the delta method. Throws an error if the estimated AR
coefficient is not in (0, 1), i.e. no mean reversion can be identified in the sample.
"""
function fit_ou(x::AbstractVector{<:Real}, dt::Real)
    length(x) >= 10 || throw(ArgumentError("need at least 10 observations"))
    dt > 0 || throw(ArgumentError("dt must be positive"))
    y, z = Float64.(x[2:end]), Float64.(x[1:end-1])
    n = length(y)
    zbar, ybar = mean(z), mean(y)
    Szz = sum((z .- zbar) .^ 2)
    a = sum((z .- zbar) .* (y .- ybar)) / Szz
    c = ybar - a * zbar
    (0 < a < 1) || throw(ErrorException("AR coefficient $(round(a; digits = 4)) is outside (0,1): no mean reversion identified"))
    res = y .- c .- a .* z
    s2 = sum(res .^ 2) / (n - 2)
    # OLS covariance of (c, a)
    var_a = s2 / Szz
    var_c = s2 * (1 / n + zbar^2 / Szz)
    cov_ca = -s2 * zbar / Szz
    κ = -log(a) / dt
    se_κ = sqrt(var_a) / (a * dt)
    θ = c / (1 - a)
    J = [1 / (1 - a), c / (1 - a)^2]                                            # dθ/d(c, a)
    se_θ = sqrt(J' * [var_c cov_ca; cov_ca var_a] * J)
    g(a_) = 2 * (-log(a_) / dt) / (1 - a_^2)                                    # σ² = s2 · g(a)
    h = 1e-6
    dg = (g(min(a + h, 1 - 1e-9)) - g(max(a - h, 1e-9))) / (min(a + h, 1 - 1e-9) - max(a - h, 1e-9))
    σ2 = s2 * g(a)
    var_σ2 = g(a)^2 * (2 * s2^2 / (n - 2)) + s2^2 * dg^2 * var_a             # residual variance and a are independent under normality
    σ = sqrt(σ2)
    se_σ = sqrt(var_σ2) / (2σ)
    return OUFit(κ, θ, σ, se_κ, se_θ, se_σ, n, dt)
end

"Stationary standard deviation of the fitted OU process, `σ/√(2κ)`."
stationary_sd(f::OUFit) = f.σ / sqrt(2f.κ)

"Half-life of a deviation under the fitted mean reversion, in years."
half_life(f::OUFit) = log(2) / f.κ

"Result of `fit_brownian`: annualised volatility and log drift with standard errors."
struct BrownianFit
    σ::Float64
    μ::Float64
    se_σ::Float64
    se_μ::Float64
    n::Int
    dt::Float64
end

"""
    fit_brownian(x, dt) -> BrownianFit

Volatility `σ = sd(Δx)/√dt` and drift `μ = mean(Δx)/dt` of the log-price changes `Δx` of equally spaced observations `x`.
"""
function fit_brownian(x::AbstractVector{<:Real}, dt::Real)
    length(x) >= 3 || throw(ArgumentError("need at least 3 observations"))
    r = diff(Float64.(x))
    n = length(r)
    σ = std(r) / sqrt(dt)
    return BrownianFit(σ, mean(r) / dt, σ / sqrt(2 * (n - 1)), σ / sqrt(n * dt), n, dt)
end

"""
    deseasonalize(x, months) -> Vector

Subtract the month-of-year mean (`months` gives the calendar month 1..12 of each observation) from the observations, so that a seasonal
pattern does not appear as mean reversion. The overall mean is added back.
"""
function deseasonalize(x::AbstractVector{<:Real}, months::AbstractVector{<:Integer})
    length(x) == length(months) || throw(ArgumentError("x and months must have the same length"))
    mm = Dict(m => mean(x[months .== m]) for m in unique(months))
    return [x[i] - mm[months[i]] + mean(x) for i in eachindex(x)]
end
