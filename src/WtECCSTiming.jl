module WtECCSTiming

using CSV, DataFrames, TOML
using LinearAlgebra, Random, Statistics, SpecialFunctions, StableRNGs

# Parameters (types, io), plant and costs, removal rules and policy instruments, stochastic price processes, project value, valuation (LSMC, risk-neutral), metrics.

include("types.jl")
include("io.jl")
include("plant.jl")
include("costs.jl")
include("policy/removal_rules.jl")
include("policy/instruments.jl")
include("policy/stacking.jl")
include("policy/public_cost.jl")
include("stochastic/processes.jl")
include("stochastic/expectations.jl")
include("stochastic/calibration.jl")
include("project_value.jl")
include("valuation/basis.jl")
include("valuation/lsmc.jl")
include("valuation/risk_neutral.jl")
include("metrics.jl")
include("policy/matching.jl")
include("scenarios.jl")
include("experiments.jl")
include("results.jl")

export Series, Params, PlantParams, CostParams, FinanceParams, MarketParams,
       RemovalParams, SeriesSet, ParamError
export load_params, default_params_path, base_params_path, years, discount_rate, with, covers, last_year, scale
export utilisation, capture_rate, fossil_share, production_el, production_th, energy_output,
       co2_emitted, co2_captured, energy_penalty
export learning_factor, capex_total, capex_schedule, opex_transport_unit, opex_storage_unit
export removal_price_factor, project_value, project_npv, project_economics, project_value_mc, npv_base_year
export RemovalRule, PriceLock, OfftakeSpot, removal_revenue
export invested_by, never_invests, expected_investment_year, mean_public_cost
export RunSummary, run_scenario, metrics_table, exercise_distribution_table, cost_breakdown_table, exercise_boundary,
       stored_tonnes, ratio_stat, mean_se, project_cost_breakdown, npv_breakdown, instrument_label
export file_sha, params_hash, git_info, write_results
export PolicyInstrument, PolicyContext, FixedPremium, CapexGrant, CCfD, PriceFloor, TSCostReduction, SupportWindow,
       eligible, expected_cashflow_effect, expected_public_cost, policy_flows, tonnes, op_year
export counts_as_support, receives_support, support_cash
export StackingRule, FullStacking, ProportionalAttribution, Clawback, Exclusion, StackingOutcome, stacking_outcome
export public_discount_rate, public_cost_pv, public_cost_base_year
export NumericsParams
export ProcessParams, LogDeviation, BrownianDeviation, OUDeviation, PriceFactor, ProcessModel
export persistence, condvar, nfactors, factor_index, process_model, draw_shocks, simulate_deviations,
       price_from_state, simulate_prices
export cond_mean, cond_put, cond_call, normcdf
export OUFit, BrownianFit, fit_ou, fit_brownian, deseasonalize, stationary_sd, half_life
export PolynomialBasis, monomial_exponents, nbasis, fit_basis, evaluate_basis
export LSMCRule, LSMCResult, lsmc_fit, lsmc_evaluate, lsmc, lsmc_option, continuation_value,
       exercise_distribution, project_exercise_value
export Scenario, design, parse_scenario, load_scenarios, scenarios_dir
export scaled, max_scale, public_cost, match_public_cost
export ValuationMethod, valuation_methods, experiment_shocks, run_designs, npv_effect, match_npv_effect, annual_tonnes
export drift_integral, market_loadings, risk_premia, state_shift, risk_neutral_model, to_risk_neutral_states,
       risk_neutral_params, calibrate_lambda, RealWorld, evaluate_real_world

end # module
