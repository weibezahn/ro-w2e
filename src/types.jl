##### parameter types #####
#
# All parameters are loaded from TOML/CSV by io.jl and held in immutable structs.
# Monetary values are stored in real EUR of Params.base_year.

"""
    Series

Annual series on a contiguous grid of calendar years; look up by year with `s[2030]`
or `s[2026:2045]`. Out-of-range years throw an error (no silent extrapolation).
"""
struct Series
    first_year::Int
    values::Vector{Float64}
end

last_year(s::Series) = s.first_year + length(s.values) - 1
Base.length(s::Series) = length(s.values)
covers(s::Series, y0::Integer, y1::Integer) = s.first_year <= y0 && y1 <= last_year(s)

function Base.getindex(s::Series, y::Integer)
    covers(s, y, y) || throw(ArgumentError(
        "year $y outside series range $(s.first_year):$(last_year(s))"))
    return s.values[y - s.first_year + 1]
end
Base.getindex(s::Series, ys::AbstractVector{<:Integer}) = [s[y] for y in ys]

"Multiply all values of a series by a factor (e.g. a price-year conversion)."
scale(s::Series, f::Real) = Series(s.first_year, s.values .* f)

##### parameter groups #####

Base.@kwdef struct PlantParams
    name::String
    capacity_el::Float64              # installed electrical capacity [MW_el]
    capacity_th::Float64              # installed thermal capacity [MW_th]
    loss_el::Float64                  # electricity lost to capture [MW_el]
    loss_th::Float64                  # heat lost to capture [MW_th]
    buildtime::Int                    # construction lag L [years]
    lifetime::Int                     # operating life N [years]
    emission_factor_fossil::Float64   # [tCO2/TJ]
    emission_factor_biogenic::Float64 # [tCO2/TJ]
end

Base.@kwdef struct CostParams
    capex_capture::Float64      # [real EUR]
    capex_transport::Float64    # intermediate storage terminal / port [real EUR]
    capex_heatpump::Float64     # heat pump that gives the capture plant's low-grade waste heat back to district heating [real EUR]
    contingency::Float64        # share of CAPEX
    learning_capex::Float64     # annual learning rate [1/year]
    opex_capture::Float64       # fixed + variable capture O&M [real EUR/year]
    opex_heatpump::Float64      # fixed + variable heat pump O&M [real EUR/year]
    opex_transport::Float64     # [real EUR/tCO2]
    opex_storage::Float64       # [real EUR/tCO2]
    learning_opex::Float64      # annual learning rate [1/year]
end

Base.@kwdef struct FinanceParams
    risk_premium::Float64       # premium over the real risk-free rate [1/year]
    tax_rate::Float64           # corporate tax rate [share]
    public_premium::Float64     # premium over the real risk-free rate for discounting public cost [1/year]
end

Base.@kwdef struct MarketParams
    fx_dkk_per_eur::Float64        # [DKK/EUR]
    heat_price_share::Float64      # heat price as share of electricity price
    free_allowances_2025::Float64  # free EUA allowances before phase-out [tCO2/year]
    ne_price_initial::Float64      # negative-emission (removal) price at first decision date [real EUR/tCO2]
end

"""
Stochastic process parameters (annual, log-deviation scale). Each price is `mean path × mean-one lognormal shock`; the
log-deviation is Brownian (`κ = 0`) or mean-reverting (Ornstein-Uhlenbeck, `κ > 0`) and starts at `y0` (the observed state
in the first year; `0` = on the expected path).
"""
Base.@kwdef struct ProcessParams
    ets_sigma::Float64       # EU ETS price volatility [1/sqrt(year)]
    el_sigma::Float64        # electricity price volatility [1/sqrt(year)]
    ne_sigma::Float64        # removal price volatility [1/sqrt(year)]
    ets_kappa::Float64       # mean-reversion speed of the ETS log-deviation [1/year]; 0 = Brownian
    el_kappa::Float64        # mean-reversion speed of the electricity log-deviation [1/year]; 0 = Brownian
    ne_kappa::Float64        # mean-reversion speed of the removal-price log-deviation [1/year]; 0 = Brownian
    y0_ets::Float64          # starting log-deviation of the ETS price from its expected path in the first year [log points]
    y0_el::Float64           # starting log-deviation of the electricity price [log points]
    y0_ne::Float64           # starting log-deviation of the removal price [log points]
    ne_drift::Float64        # growth of the expected removal price (real, P-measure) [1/year]
    corr_ets_el::Float64     # correlation of annual shocks ETS - electricity
    corr_ets_ne::Float64     # correlation of annual shocks ETS - removal price
    corr_el_ne::Float64      # correlation of annual shocks electricity - removal price
end

"Removal-unit sales under the price-lock rule: contract years at the price of the decision year, then a discounted price."
Base.@kwdef struct RemovalParams
    lock_years::Int   # first operating years sold at full price
    lock_discount::Float64       # share of price retained afterwards (of the locked price; of the spot price if after_contract_spot = 1)
    after_contract_spot::Int       # 0: locked price for all years; 1: locked price for the contract years, spot price afterwards
end

"Numerical settings of a run."
Base.@kwdef struct NumericsParams
    n_paths_train::Int     # simulated paths used to estimate the exercise rule
    n_paths_eval::Int      # independent paths used to evaluate it
    seed::Int              # seed of the random number stream
    basis_degree::Int      # degree of the LSMC regression basis
    ndates::Int            # number of annual decision dates from first_year (the decision window)
end

Base.@kwdef struct SeriesSet
    utilization::Series
    capture_rate::Series
    fossil_share::Series
    price_ets::Series              # [real EUR/tCO2]
    free_allowance_share::Series
    price_el::Series               # [real EUR/MWh]
    tax_co2::Series                # [real EUR/tCO2]
    real_riskfree::Series          # real risk-free rate by investment year [1/year]
end

"""
    Params

Complete, validated parameter set for one run. `metadata` is a table (one row per
parameter/series) with unit, source, retrieval date and note, for documentation of the inputs.
"""
Base.@kwdef struct Params
    name::String
    base_year::Int
    first_year::Int
    last_year::Int
    plant::PlantParams
    costs::CostParams
    finance::FinanceParams
    markets::MarketParams
    processes::ProcessParams
    numerics::NumericsParams
    removal::RemovalParams
    series::SeriesSet
    deflator::Series
    metadata::DataFrame
end

"Model years covered by the parameter set."
years(p::Params) = p.first_year:p.last_year

"""
    discount_rate(p, τ)

Real discount rate for a project invested in year `τ` (unlevered): the real risk-free rate of
year `τ` plus the risk premium. It is constant over the project's life.
"""
discount_rate(p::Params, τ::Integer) = p.series.real_riskfree[τ] + p.finance.risk_premium

"""
    with(x; field = value, ...)

Copy of an immutable parameter struct with some fields replaced (used to build scenarios).
"""
function with(x::T; kwargs...) where {T}
    nt = NamedTuple{fieldnames(T)}(ntuple(i -> getfield(x, i), fieldcount(T)))
    return T(; merge(nt, NamedTuple(kwargs))...)
end
