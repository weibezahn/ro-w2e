##### least-squares Monte Carlo (Longstaff & Schwartz 2001) #####
#
# Option to invest once, at one of K annual decision dates. Values are in base-year money, so the exercise
# payoff at date k already contains the discounting and the continuation value is the plain conditional
# expectation of the next-date value (same rate for the project and for waiting).
#
# Two-pass estimation:  `lsmc_fit` estimates the exercise rule on training paths; `lsmc_evaluate` applies the
# rule to independent paths. The evaluation value is therefore a (low-biased) lower bound with a valid
# standard error. The solver only needs `exercise_value(k, states)`, which returns the base-year money value of
# investing at date k for each row of `states` (so policies / eligibility enter through that function).

"""
    LSMCRule

Estimated exercise rule: per decision date the fitted basis and regression coefficients of the continuation
value (`nothing` if too few in-the-money paths were available, or at the last date; then the rule is
'defer' before the last date and 'exercise iff positive' at the last date).
"""
struct LSMCRule
    dates::Vector{Int}
    degree::Int
    features::Function          # elementwise transform of the states before the polynomial basis (identity or exp)
    bases::Vector{Union{Nothing,PolynomialBasis}}
    coefs::Vector{Union{Nothing,Vector{Float64}}}
end

"""
    LSMCResult

Evaluation-pass results. `exercise_index[path]` is the decision-date index at which the path invests
(`0` = never). `payoff` is the realised value (base-year money) of each path. `exercise_state[path, :]` is the state
(log-deviations) at which the path invests, `NaN` if it never does.
"""
struct LSMCResult
    dates::Vector{Int}
    value::Float64
    stderr::Float64
    exercise_index::Vector{Int}
    payoff::Vector{Float64}
    exercise_state::Matrix{Float64}
    rule::LSMCRule
end

"Continuation value estimated by the rule at date index `k` for states `X[obs, var]`; `Inf` if no rule exists."
function continuation_value(rule::LSMCRule, k::Integer, X::AbstractMatrix{<:Real})
    b, β = rule.bases[k], rule.coefs[k]
    (b === nothing || β === nothing) && return fill(Inf, size(X, 1))
    return evaluate_basis(b, rule.features.(X)) * β
end

"""
    lsmc_fit(exercise_value, Y, dates; degree = 2, features = exp, min_obs = 2·nbasis) -> LSMCRule

Backward induction on the training paths `Y[path, date, var]`. At each date before the last, the realised
future value of the in-the-money paths is regressed on a polynomial basis of `features.(states)`; a path
exercises if its exercise value exceeds the fitted continuation value. At the last date a path invests iff
its value is positive. The default `features = exp` regresses on price-level indices, which suits payoffs
that are linear in price levels (degree 1-2 already converges); `features = identity` regresses on the
log-deviations (log prices), which needs degree 3 in a one-factor check.
"""
function lsmc_fit(exercise_value::Function, Y::AbstractArray{<:Real,3}, dates::AbstractVector{<:Integer};
                  degree::Integer = 2, features::Function = exp,
                  min_obs::Integer = 2 * nbasis(size(Y, 3), degree))
    npaths, K, nvars = size(Y)
    length(dates) == K || throw(ArgumentError("dates must have one entry per decision date ($K)"))
    bases = Vector{Union{Nothing,PolynomialBasis}}(nothing, K)
    coefs = Vector{Union{Nothing,Vector{Float64}}}(nothing, K)

    V = max.(exercise_value(K, Y[:, K, :]), 0.0)            # realised value of the optimal strategy so far
    for k in (K - 1):-1:1
        Xk = Y[:, k, :]
        ex = exercise_value(k, Xk)
        itm = findall(>(0), ex)
        length(itm) >= min_obs || continue                  # too few in-the-money paths: never exercise at k
        F = features.(Xk[itm, :])
        b = fit_basis(F, degree)
        A = evaluate_basis(b, F)
        β = A \ V[itm]
        bases[k], coefs[k] = b, β
        take = ex[itm] .> A * β
        idx = itm[take]
        V[idx] .= ex[idx]
    end
    return LSMCRule(collect(Int, dates), Int(degree), features, bases, coefs)
end

"""
    lsmc_evaluate(rule, exercise_value, Y) -> LSMCResult

Apply a fitted rule to independent paths `Y[path, date, var]` (forward pass) and report the mean realised value
(base-year money) with its standard error.
"""
function lsmc_evaluate(rule::LSMCRule, exercise_value::Function, Y::AbstractArray{<:Real,3})
    npaths, K, nvars = size(Y)
    length(rule.dates) == K || throw(ArgumentError("rule has $(length(rule.dates)) dates, paths have $K"))
    exercise_index = zeros(Int, npaths)
    payoff = zeros(npaths)
    exercise_state = fill(NaN, npaths, nvars)
    for k in 1:K
        alive = findall(==(0), exercise_index)
        isempty(alive) && break
        Xk = Y[alive, k, :]
        ex = exercise_value(k, Xk)
        go = k == K ? ex .> 0 : (ex .> 0) .& (ex .> continuation_value(rule, k, Xk))
        idx = alive[go]
        payoff[idx] .= ex[go]
        exercise_index[idx] .= k
        exercise_state[idx, :] .= Xk[go, :]
    end
    return LSMCResult(rule.dates, mean(payoff), std(payoff) / sqrt(npaths), exercise_index, payoff, exercise_state, rule)
end

"""
    lsmc(exercise_value, Y_train, Y_eval, dates; degree = 2, features = exp) -> LSMCResult

Fit the rule on `Y_train` and evaluate it on the independent paths `Y_eval`.
"""
function lsmc(exercise_value::Function, Y_train::AbstractArray{<:Real,3}, Y_eval::AbstractArray{<:Real,3},
              dates::AbstractVector{<:Integer}; degree::Integer = 2, features::Function = exp)
    rule = lsmc_fit(exercise_value, Y_train, dates; degree, features)
    return lsmc_evaluate(rule, exercise_value, Y_eval)
end

"""
    exercise_distribution(res::LSMCResult) -> (year, p_exercise, p_never)

Fraction of evaluation paths investing in each decision year, and the fraction that never invests.
These are real-world (P) frequencies when the paths were simulated under P.
"""
function exercise_distribution(res::LSMCResult)
    n = length(res.exercise_index)
    pex = [count(==(k), res.exercise_index) / n for k in eachindex(res.dates)]
    return (year = res.dates, p_exercise = pex, p_never = count(==(0), res.exercise_index) / n)
end

##### project-specific wrapper #####

"""
    project_exercise_value(p, model, dates; removal = PriceLock(), stacking = FullStacking(),
                           participation = :mandatory, policy = []) -> Function

`exercise_value(k, states)` for the CCS investment: base-year-money NPV of investing in year `dates[k]` given the
state rows (log-deviations of ETS, NE, electricity), with the given removal rule and policy (instruments that are not
eligible at `dates[k]` have no effect, which is how support windows enter the exercise decision). Evaluated in parallel
over paths (deterministic).
"""
function project_exercise_value(p::Params, model::ProcessModel, dates::AbstractVector{<:Integer};
                                removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                                participation::Symbol = :mandatory,
                                policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    participation in PARTICIPATION_MODES || throw(ArgumentError(
        "participation must be one of $PARTICIPATION_MODES, got :$participation"))
    return function (k::Integer, X::AbstractMatrix{<:Real})
        τ = dates[k]
        out = Vector{Float64}(undef, size(X, 1))
        Threads.@threads for r in axes(X, 1)
            out[r] = npv_base_year(p, τ, project_npv(p, model, τ, view(X, r, :); removal, stacking, participation, policy))
        end
        return out
    end
end

"""
    lsmc_option(p, model, Z_train, Z_eval; degree = 2, features = exp, ndates = 10,
                removal = PriceLock(), stacking = FullStacking(), participation = :mandatory,
                policy = []) -> LSMCResult

Value of the option to invest in the CCS retrofit at one of `ndates` annual decision dates starting in
`p.first_year`. `Z_train`, `Z_eval` are independent shock arrays `[path, step, factor]` with at least
`ndates − 1` steps; reuse the same arrays across policy scenarios (common random numbers).
"""
function lsmc_option(p::Params, model::ProcessModel, Z_train::AbstractArray{<:Real,3},
                     Z_eval::AbstractArray{<:Real,3}; degree::Integer = 2, features::Function = exp,
                     ndates::Integer = 10, removal::RemovalRule = PriceLock(),
                     stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory,
                     policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    ndates >= 1 || throw(ArgumentError("ndates must be at least 1"))
    nsteps = ndates - 1
    (size(Z_train, 2) >= nsteps && size(Z_eval, 2) >= nsteps) || throw(ArgumentError(
        "shocks need at least $nsteps steps"))
    dates = collect(p.first_year .+ (0:nsteps))
    Y_train = simulate_deviations(model, Z_train[:, 1:nsteps, :])
    Y_eval = simulate_deviations(model, Z_eval[:, 1:nsteps, :])
    return lsmc(project_exercise_value(p, model, dates; removal, stacking, participation, policy), Y_train, Y_eval,
                dates; degree, features)
end
