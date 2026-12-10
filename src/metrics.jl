##### outputs #####
#
# `run_scenario` runs the LSMC for one (parameter set × policy design) and keeps per-path vectors, so that differences
# between scenarios are computed path by path on the same shocks (common random numbers) and efficiency ratios get
# proper standard errors. The `*_table` functions turn a `RunSummary` into tidy DataFrames.
#
# Money is in base-year real EUR (public cost discounted at the public rate). "Censored year" = year of investment, or
# the year after the last decision date if the path never invests (used for the acceleration measure).

"Share of evaluation paths that have invested by (and including) calendar year `year`."
function invested_by(res::LSMCResult, year::Integer)
    k = count(<=(year), res.dates)
    return count(i -> 0 < i <= k, res.exercise_index) / length(res.exercise_index)
end

"Share of evaluation paths that never invest within the decision window."
never_invests(res::LSMCResult) = count(==(0), res.exercise_index) / length(res.exercise_index)

"Mean calendar year of investment among the paths that invest (`NaN` if none does)."
function expected_investment_year(res::LSMCResult)
    yrs = [res.dates[i] for i in res.exercise_index if i > 0]
    return isempty(yrs) ? NaN : mean(yrs)
end

"""
    mean_public_cost(p, model, res; removal = PriceLock(), stacking = FullStacking(),
                     participation = :mandatory, policy = []) -> (value, stderr)

Expected public cost of `policy` in base-year money, averaged over **all** evaluation paths (a path that never invests
costs the government nothing). For each path that invests, the expected cost given its exercise state (analytic) is
discounted with the public discount rate (net of any clawback). Pass the same `removal`, `stacking` and `policy` that were
used to produce `res` (and `participation`: a declined package costs nothing).
"""
function mean_public_cost(p::Params, model::ProcessModel, res::LSMCResult;
                          removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                          participation::Symbol = :mandatory,
                          policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    n = length(res.exercise_index)
    cost = zeros(n)
    Threads.@threads for r in 1:n
        k = res.exercise_index[r]
        k == 0 && continue
        τ = res.dates[k]
        pv = project_economics(p, model, τ, view(res.exercise_state, r, :); removal, stacking, participation,
                               policy).public_cost_pv
        cost[r] = public_cost_base_year(p, τ, pv)
    end
    return (value = mean(cost), stderr = std(cost) / sqrt(n))
end

##### helpers #####

"Mean and standard error of the mean."
mean_se(x::AbstractVector{<:Real}) = (mean(x), std(x) / sqrt(length(x)))

"""
    ratio_stat(a, b) -> (ratio, stderr)

Ratio `mean(a)/mean(b)` of two per-path quantities with its delta-method standard error,
`std(a − R·b) / (mean(b)·√n)`. `NaN` if `mean(b) ≤ 0` (no acceleration, nothing stored): the ratio is then undefined.
"""
function ratio_stat(a::AbstractVector{<:Real}, b::AbstractVector{<:Real})
    B = mean(b)
    B > 0 || return (ratio = NaN, stderr = NaN)
    R = mean(a) / B
    return (ratio = R, stderr = std(a .- R .* b) / (B * sqrt(length(a))))
end

"""
    stored_tonnes(p, τ, by) -> (biogenic, fossil)

CO2 stored [t] by a plant that invests in year `τ`: captured tonnes in the operating years up to calendar year `by` (an
integer year) or over the whole operating life (`by = :lifetime`), within the model years.
"""
function stored_tonnes(p::Params, τ::Integer, by)
    first_op = τ + p.plant.buildtime
    last_op = min(τ + p.plant.buildtime + p.plant.lifetime - 1, p.last_year)
    by === :lifetime || (last_op = min(last_op, by))
    caps = [co2_captured(p, t) for t in first_op:last_op]
    return (biogenic = sum((c.biogenic for c in caps); init = 0.0), fossil = sum((c.fossil for c in caps); init = 0.0))
end

##### one scenario #####

"""
    RunSummary

Results of one scenario with per-path vectors over the evaluation paths. `design` holds the `removal`, `stacking`,
`participation` and `policy` that were used. With a risk-neutral valuation the option value and the public cost are
risk-neutral expectations (`result`), while timing, frequencies and stored tonnes come from real-world paths (`timing`).
"""
struct RunSummary
    label::String
    design::NamedTuple
    result::LSMCResult                  # estimated rule and option value (under the valuation measure)
    timing::LSMCResult                  # evaluation behind timing, frequencies and tonnes (= result unless run with `realworld`)
    static_npv::Float64                # NPV of investing at the first decision date at the expected state, base-year money
    year_censored::Vector{Float64}      # per path: investment year, or last decision year + 1 if it never invests
    horizons::Vector{Any}               # storage horizons: calendar years and :lifetime
    stored_biogenic::Matrix{Float64}    # [path, horizon]
    stored_fossil::Matrix{Float64}
    public_cost::Vector{Float64}        # per path, base-year money
    cost_breakdown::DataFrame           # instrument, mean, stderr (per path)
end

"""
    run_scenario(p, model, Z_train, Z_eval; label, removal, stacking, participation, policy,
                 degree = p.numerics.basis_degree, ndates = p.numerics.ndates, horizons = (2030, 2035),
                 realworld = nothing) -> RunSummary

Run the LSMC for one design and compute all per-path metrics. With `realworld = RealWorld(model_P, λ)` the pair `(p, model)` is the
risk-neutral valuation (`risk_neutral_params`, `risk_neutral_model`): option value, public cost and the exercise rule are
risk-neutral, while timing, frequencies and stored tonnes are taken from real-world paths on the same shocks (`evaluate_real_world`). Reuse the same `Z_train`, `Z_eval` for every scenario that is to be
compared (common random numbers).
"""
function run_scenario(p::Params, model::ProcessModel, Z_train::AbstractArray{<:Real,3}, Z_eval::AbstractArray{<:Real,3};
                      label::AbstractString, removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                      participation::Symbol = :mandatory,
                      policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[],
                      degree::Integer = p.numerics.basis_degree, ndates::Integer = p.numerics.ndates,
                      horizons = (2030, 2035), realworld::Union{Nothing,RealWorld} = nothing)
    design = (; removal, stacking, participation, policy)
    res = lsmc_option(p, model, Z_train, Z_eval; degree, ndates, design...)
    dates, n, nf = res.dates, length(res.exercise_index), nfactors(model)
    timing = realworld === nothing ? res :
             evaluate_real_world(res.rule, project_exercise_value(p, model, dates; design...), realworld, Z_eval, dates)

    static = npv_base_year(p, p.first_year, project_npv(p, model, p.first_year, model.y0; design...))    # at the starting state, as the option value
    year_cens = [i > 0 ? float(dates[i]) : float(dates[end] + 1) for i in timing.exercise_index]

    hz = Any[horizons...]
    push!(hz, :lifetime)
    cache = [[stored_tonnes(p, τ, h) for h in hz] for τ in dates]     # [date][horizon]
    stored_bio, stored_fos = zeros(n, length(hz)), zeros(n, length(hz))
    for r in 1:n
        k = timing.exercise_index[r]
        k == 0 && continue
        for (j, s) in enumerate(cache[k])
            stored_bio[r, j], stored_fos[r, j] = s.biogenic, s.fossil
        end
    end

    items = Vector{Vector{Pair{String,Float64}}}(undef, n)
    Threads.@threads for r in 1:n
        k = res.exercise_index[r]
        items[r] = k == 0 ? Pair{String,Float64}[] :
                   project_cost_breakdown(p, model, dates[k], view(res.exercise_state, r, :); design...)
    end
    labels = sort(unique(first(it) for path in items for it in path))
    per_label = Dict(l => zeros(n) for l in labels)
    for r in 1:n, (l, v) in items[r]
        per_label[l][r] += v
    end
    public_cost = zeros(n)
    for l in labels
        public_cost .+= per_label[l]
    end
    rows = [(instrument = l, mean = mean(per_label[l]), stderr = std(per_label[l]) / sqrt(n)) for l in labels]
    push!(rows, (instrument = "total", mean = mean(public_cost), stderr = std(public_cost) / sqrt(n)))

    return RunSummary(String(label), design, res, timing, static, year_cens, hz, stored_bio, stored_fos, public_cost,
                      DataFrame(rows))
end

##### tables #####

horizon_name(h) = h === :lifetime ? "lifetime" : string(h)

"""
    metrics_table(run; baseline = nothing) -> DataFrame (one row)

Headline metrics of a scenario. With a `baseline` (a `RunSummary` run on the same shocks) the acceleration and the efficiency
ratios are filled in from paired per-path differences; they are `NaN` where the denominator is not positive (no acceleration,
no additional tonnes) and when there is no baseline.

Acceleration = baseline censored mean year − scenario censored mean year (positive = earlier). Ratios: public cost per tonne
stored over the plant lifetime; per year of acceleration; per additional tonne stored by 2030 / 2035 relative to the baseline.
"""
function metrics_table(run::RunSummary; baseline::Union{Nothing,RunSummary} = nothing)
    res, tm = run.result, run.timing                 # value under the valuation measure; timing may be on real-world paths
    n = length(tm.exercise_index)
    dates = tm.dates
    pse(q) = sqrt(q * (1 - q) / n)
    row = Pair{String,Any}["scenario" => run.label,
        "static_npv_eur" => run.static_npv,
        "option_value_eur" => res.value, "option_value_se" => res.stderr,
        "value_of_waiting_eur" => res.value - max(run.static_npv, 0.0),
        "p_invest_total" => 1 - never_invests(tm), "p_invest_total_se" => pse(never_invests(tm)),
        "p_never" => never_invests(tm)]
    for y in (h for h in run.horizons if h isa Integer)
        q = invested_by(tm, y)
        push!(row, "p_invest_by_$y" => q, "p_invest_by_$(y)_se" => pse(q))
    end
    invests = tm.exercise_index .> 0
    ymean, yse = mean_se(run.year_censored)
    cy = run.year_censored[invests]
    push!(row, "expected_year_conditional" => isempty(cy) ? NaN : mean(cy),
               "expected_year_conditional_se" => length(cy) > 1 ? std(cy) / sqrt(length(cy)) : NaN,
               "expected_year_censored" => ymean, "expected_year_censored_se" => yse)
    for (j, h) in enumerate(run.horizons)
        tot = run.stored_biogenic[:, j] .+ run.stored_fossil[:, j]
        m, s = mean_se(tot)
        push!(row, "stored_biogenic_$(horizon_name(h))_t" => mean(run.stored_biogenic[:, j]),
                   "stored_fossil_$(horizon_name(h))_t" => mean(run.stored_fossil[:, j]),
                   "stored_total_$(horizon_name(h))_t" => m, "stored_total_$(horizon_name(h))_se" => s)
    end
    pc, pcse = mean_se(run.public_cost)
    push!(row, "public_cost_eur" => pc, "public_cost_se" => pcse)

    # efficiency ratios (paired with the baseline)
    jl = length(run.horizons)                                   # lifetime column
    tot_life = run.stored_biogenic[:, jl] .+ run.stored_fossil[:, jl]
    r_t = ratio_stat(run.public_cost, tot_life)
    push!(row, "cost_per_tonne_lifetime_eur" => r_t.ratio, "cost_per_tonne_lifetime_se" => r_t.stderr)
    if baseline === nothing
        push!(row, "acceleration_years" => NaN, "acceleration_years_se" => NaN,
                   "cost_per_year_acceleration_eur" => NaN, "cost_per_year_acceleration_se" => NaN)
        for h in run.horizons
            h isa Integer && push!(row, "extra_stored_by_$(h)_t" => NaN, "cost_per_extra_tonne_by_$(h)_eur" => NaN,
                                        "cost_per_extra_tonne_by_$(h)_se" => NaN)
        end
    else
        length(baseline.year_censored) == n || throw(ArgumentError("baseline has a different number of paths"))
        baseline.result.dates == dates || throw(ArgumentError("baseline has different decision dates"))
        accel = baseline.year_censored .- run.year_censored
        a, ase = mean_se(accel)
        r_a = ratio_stat(run.public_cost, accel)
        push!(row, "acceleration_years" => a, "acceleration_years_se" => ase,
                   "cost_per_year_acceleration_eur" => r_a.ratio, "cost_per_year_acceleration_se" => r_a.stderr)
        for (j, h) in enumerate(run.horizons)
            h isa Integer || continue
            extra = (run.stored_biogenic[:, j] .+ run.stored_fossil[:, j]) .-
                    (baseline.stored_biogenic[:, j] .+ baseline.stored_fossil[:, j])
            r_e = ratio_stat(run.public_cost, extra)
            push!(row, "extra_stored_by_$(h)_t" => mean(extra), "cost_per_extra_tonne_by_$(h)_eur" => r_e.ratio,
                       "cost_per_extra_tonne_by_$(h)_se" => r_e.stderr)
        end
    end
    return DataFrame([Symbol(k) => [v] for (k, v) in row])        # a vector of pairs keeps the column order
end

"""
    exercise_distribution_table(run) -> DataFrame

Per decision year: probability of investing for the first time (with binomial standard error), the cumulative probability
and the number of exercising paths. `year = missing` row: probability of never investing.
"""
function exercise_distribution_table(run::RunSummary)
    res = run.timing
    n = length(res.exercise_index)
    d = exercise_distribution(res)
    cum = cumsum(d.p_exercise)
    df = DataFrame(scenario = run.label, year = Union{Missing,Int}[d.year...], p_exercise = d.p_exercise,
                   p_exercise_se = [sqrt(q * (1 - q) / n) for q in d.p_exercise], p_cumulative = cum,
                   n_paths = [count(==(k), res.exercise_index) for k in eachindex(res.dates)])
    push!(df, (run.label, missing, d.p_never, sqrt(d.p_never * (1 - d.p_never) / n), NaN, count(==(0), res.exercise_index)))
    return df
end

"Public cost by instrument (mean over all evaluation paths, with standard error), base-year money."
function cost_breakdown_table(run::RunSummary)
    df = copy(run.cost_breakdown)
    insertcols!(df, 1, :scenario => fill(run.label, nrow(df)))
    return df
end

"""
    exercise_boundary(p, model, run; ngrid = 401, span = 4.0) -> DataFrame

Exercise boundary by decision year from the fitted LSMC rule (no simulation noise): the lowest removal price
(`critical_ne_price`) and, separately, the lowest ETS price (`critical_ets_price`) at which investing is optimal, with the other
two factors at their expected state (Y = 0). The search runs over a grid of ±`span` standard deviations of the factor's
log-deviation in that year; `NaN` means that no grid point triggers investment, and a value equal to the lowest grid price
means the boundary lies at or below the grid. Empirical columns give the mean and 10th percentile of the prices at which the
evaluation paths actually invested in that year.
"""
function exercise_boundary(p::Params, model::ProcessModel, run::RunSummary; ngrid::Integer = 401, span::Real = 4.0)
    res = run.result
    rule, dates = res.rule, res.dates
    K, nf = length(dates), nfactors(model)
    ev = project_exercise_value(p, model, dates; run.design...)
    ix = (ne = factor_index(model, :ne), ets = factor_index(model, :ets))
    rows = NamedTuple[]
    for k in 1:K
        τ = dates[k]
        crit = Dict{Symbol,Float64}()
        for name in (:ne, :ets)
            a = getfield(ix, name)
            sd = max(sqrt(condvar(model.factors[a].dev, τ - model.t0)), 0.3)
            grid = collect(range(-span * sd, span * sd; length = ngrid))
            X = zeros(ngrid, nf); X[:, a] .= grid
            exv = ev(k, X)
            cont = k < K ? continuation_value(rule, k, X) : fill(-Inf, ngrid)    # last date: invest iff value > 0
            h = min.(exv, exv .- cont)                                            # > 0 exactly where investing is optimal
            i = findfirst(>(0), h)
            if i === nothing
                crit[name] = NaN
            else
                y = (i == 1 || !isfinite(h[i - 1])) ? grid[i] :
                    grid[i - 1] + (0 - h[i - 1]) / (h[i] - h[i - 1]) * (grid[i] - grid[i - 1])
                crit[name] = only(price_from_state(model, a, y, τ))
            end
        end
        sel = findall(==(k), res.exercise_index)
        emp(name, f) = isempty(sel) ? NaN : f(price_from_state(model, getfield(ix, name), res.exercise_state[sel, getfield(ix, name)], τ))
        push!(rows, (scenario = run.label, year = τ, critical_ne_price = crit[:ne], critical_ets_price = crit[:ets],
                     n_exercise = length(sel),
                     mean_ne_price_at_exercise = emp(:ne, mean), p10_ne_price_at_exercise = emp(:ne, x -> quantile(x, 0.1)),
                     mean_ets_price_at_exercise = emp(:ets, mean), p10_ets_price_at_exercise = emp(:ets, x -> quantile(x, 0.1))))
    end
    return DataFrame(rows)
end
