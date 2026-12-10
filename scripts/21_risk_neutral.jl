# Risk-neutral valuation calibrated to the constant-rate NPV, compared with the constant-rate method.
# Run (repository root):  julia --threads auto --project=. scripts/21_risk_neutral.jl   (no `fast` option)
# Input:  data/params/base.toml
# Output: results/risk_neutral/{calibration,comparison}.csv and provenance.toml
using WtECCSTiming, DataFrames, StableRNGs, Statistics

p = load_params(base_params_path()); m = process_model(p)
ndates = p.numerics.ndates
dates = collect(p.first_year .+ (0:ndates - 1))
c = calibrate_lambda(p, m)

calibration = DataFrame(
    factor = String.(getfield.(m.factors, :name)),
    sigma = [f.dev.σ for f in m.factors],
    loading = c.loadings,
    premium_per_year = c.premia,
    lambda = fill(c.λ, nfactors(m)))

Ztr = draw_shocks(StableRNG(p.numerics.seed), p.numerics.n_paths_train, ndates - 1, 3, antithetic = true)
Zev = draw_shocks(StableRNG(p.numerics.seed + 1), p.numerics.n_paths_eval, ndates - 1, 3, antithetic = true)

# constant-rate: P paths, discount at risk-free + premium
rp = lsmc_option(p, m, Ztr, Zev; ndates)
# calibrated risk-neutral: Q paths and value, risk-free discounting
rq = lsmc_option(c.p_q, c.model_q, Ztr, Zev; ndates)
# real-world timing of the Q exercise rule: P paths re-expressed in Q coordinates
Yp = simulate_deviations(m, Zev[:, 1:ndates - 1, :])
rw = lsmc_evaluate(rq.rule, project_exercise_value(c.p_q, c.model_q, dates), to_risk_neutral_states(Yp, m, c.λ, dates))

censored(r) = mean(i == 0 ? dates[end] + 1 : dates[i] for i in r.exercise_index)   # never invests: counted one year after the window
imm_p = c.npv_target
row(name, r, imm, note; value = true) = (method = name, immediate_npv_eur = imm, option_value_eur = value ? r.value : missing, option_stderr_eur = value ? r.stderr : missing,
                           value_of_waiting_eur = value ? r.value - max(imm, 0.0) : missing, p_invest_total = 1 - exercise_distribution(r).p_never,
                           expected_year_censored = censored(r), note = note)
comparison = DataFrame([
    row("Constant-rate method (one risk-adjusted rate, real-world paths)", rp, imm_p, "discount rate = risk-free + premium"),
    row("Calibrated risk-neutral (value and Q-frequencies)", rq, c.npv_q, "risk-free discounting; frequencies are risk-neutral, not forecasts"),
    row("Calibrated risk-neutral rule on real-world paths", rw, c.npv_q, "same rule, real-world timing frequencies; no value (a Q-value needs Q-paths)"; value = false)])

write_results(joinpath(dirname(@__DIR__), "results", "risk_neutral"), Dict("calibration" => calibration, "comparison" => comparison);
              extra = Dict("script" => "21_risk_neutral.jl", "lambda" => c.λ, "n_paths_eval" => p.numerics.n_paths_eval,
                           "note" => "$(p.name) parameter set, no policy, price-lock rule, equal weights for the market proxy"))
show(stdout, "text/plain", calibration); println()
show(stdout, "text/plain", select(comparison, Not(:note))); println()
