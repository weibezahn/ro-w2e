# Shared set-up of the experiment scripts 22-27 and of the figure export; included by those scripts.
#   julia --threads auto --project=. scripts/23_channels.jl [fast]   (fast: smaller path counts for a quick check)
# Reads data/params/base.toml; writes tidy CSV tables and provenance.toml to results/experiments/<name>.
using WtECCSTiming, DataFrames, Printf

# Energy taken by the capture plant without a heat pump (DEA datasheets 401.a/401.b); used by scripts 25 and 27.
const CAPTURE_EL_MW = 12.101      # electricity for capture and liquefaction, MW
const CAPTURE_HEAT_MW = 32.97     # heat taken by the capture plant, MW

function experiment_context(name::AbstractString; sizes = (30_000, 60_000), fast_sizes = (6_000, 12_000))
    n_train, n_eval = "fast" in ARGS ? fast_sizes : sizes
    path = base_params_path()
    p = load_params(path)
    dir = joinpath(dirname(@__DIR__), "results", "experiments", name)
    return (; p, n_train, n_eval, dir, path, name)
end

function save_experiment(ctx, tables::AbstractDict; extra = Dict{String,Any}())
    meta = Dict{String,Any}("script" => ctx.name, "parameter_set" => ctx.p.name, "n_paths_train" => ctx.n_train,
                            "n_paths_eval" => ctx.n_eval, "seed" => ctx.p.numerics.seed, "ndates" => ctx.p.numerics.ndates,
                            "basis_degree" => ctx.p.numerics.basis_degree)
    write_results(ctx.dir, tables; params_path = ctx.path, extra = merge(meta, Dict{String,Any}(string(k) => v for (k, v) in extra)))
    println("written to ", ctx.dir)
end

"Add sweep columns to every row of a metrics table."
function tagged(df::DataFrame; kwargs...)
    for (k, v) in kwargs
        insertcols!(df, k => fill(v, nrow(df)))
    end
    return df
end

"A short table for the console: method, scenario, option value, probability of investing, acceleration, public cost."
brief(df) = select(df, :method, :scenario, :option_value_eur => ByRow(x -> round(x / 1e6; digits = 1)) => :option_m,
                   :p_invest_total => ByRow(x -> round(x; digits = 3)) => :p_invest,
                   :acceleration_years => ByRow(x -> round(x; digits = 2)) => :accel_y,
                   :public_cost_eur => ByRow(x -> round(x / 1e6; digits = 1)) => :cost_m)

"""
    realistic_designs(p) -> Vector{Scenario}

Policy designs modelled on instruments in use or discussed in Denmark and Europe, each at a unit generosity that
`match_npv_effect` rescales (see scripts/26_gap_sized.jl). Calls and tenders are open for the first three decision years of the parameter set.
  - NECCS-type premium: per tonne of biogenic CO2 for 8 years (the Danish NECCS fund, 2024 awards of 969-2,600 DKK/t).
  - CCS-fund-type premium: per tonne of all captured CO2 for 15 years, awarded in a competitive call (open 3 years, 30% chance).
  - Innovation-Fund-type grant: a share of CAPEX, awarded in a call (open 3 years, 25% chance); and a permanent grant for comparison.
  - State transport and storage network: a cut of the per-tonne cost from the fourth decision year on, paid by the state.
  - Removal-unit offtake guarantee: a 10-year floor on the removal-unit price; a two-sided contract for difference on the same price.
  - ETS carbon contract for difference (German type): one-sided and two-sided, 15 years on the fossil tonnes.
  - Packages: EU grant call plus national biogenic premium; state network plus premium.
"""
function realistic_designs(p::Params)
    t0 = p.first_year
    call(inner; chance) = SupportWindow(inner, t0, t0 + 2; award_probability = chance)
    mk(label, channel, policy...) = Scenario(label; channel, policy = PolicyInstrument[policy...])
    return [
        mk("NECCS-type premium (biogenic, 8 y)", "level", FixedPremium(rate = 50.0, duration = 8, tonnes = :biogenic)),
        mk("premium on all tonnes, 15 y", "level", FixedPremium(rate = 50.0, duration = 15, tonnes = :all)),
        mk("CCS-fund-type call (all tonnes, 15 y; 30% chance)", "window", call(FixedPremium(rate = 50.0, duration = 15, tonnes = :all); chance = 0.3)),
        mk("capital grant, permanent", "level", CapexGrant(share = 0.3)),
        mk("Innovation-Fund-type grant call (25% chance)", "window", call(CapexGrant(share = 0.3); chance = 0.25)),
        mk("state T&S network from year 4", "level", TSCostReduction(delta = 10.0, from_year = t0 + 3, public_cost_per_tonne = 10.0)),
        mk("removal-unit offtake guarantee (floor, 10 y)", "volatility", PriceFloor(floor = 100.0, duration = 10)),
        mk("removal-unit contract for difference (two-sided, 10 y)", "volatility", CCfD(reference = :ne, strike = 100.0, duration = 10, tonnes = :biogenic)),
        mk("ETS carbon contract, one-sided (15 y)", "volatility", CCfD(reference = :ets, strike = 100.0, duration = 15, symmetric = false, tonnes = :fossil)),
        mk("ETS carbon contract, two-sided (15 y)", "volatility", CCfD(reference = :ets, strike = 100.0, duration = 15, tonnes = :fossil)),
        mk("package: grant call + biogenic premium", "package", call(CapexGrant(share = 0.2); chance = 0.25), FixedPremium(rate = 30.0, duration = 8, tonnes = :biogenic)),
        mk("package: state T&S network + premium", "package", TSCostReduction(delta = 10.0, from_year = t0 + 3, public_cost_per_tonne = 10.0),
           FixedPremium(rate = 30.0, duration = 8, tonnes = :biogenic)),
    ]
end
