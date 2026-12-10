##### policy instruments #####
#
# A policy is a vector of `PolicyInstrument`s. For an investment decided in year τ each instrument supplies, as
# vectors over the project timeline (length L+N: construction years first, then operating years):
#   expected_cashflow_effect(instr, ctx)   change in the project's cash flow (EUR, real EUR of that year)
#   expected_public_cost(instr, ctx)       government outlay (positive = cost; negative = money flowing back)
# and `eligible(instr, τ)` says whether the instrument is available for an investment decided at τ.
#
# Instruments are written against a `PolicyContext`, which exposes *expected* prices and expected put payoffs.
# With analytic conditional expectations this gives the exact expected effect given the state at τ; with realised path
# prices (a nested Monte Carlo used to validate the analytic expectations) the very same code returns realised flows. Pure transfers have
# public cost = cash effect (default, the government pays what the project receives); TSCostReduction overrides it.
#
# Reference prices: :ets (EU ETS allowance price) and :ne (removal-unit price). Tonnes: :biogenic, :fossil, :all.
# A composite reference price is obtained by stacking one instrument per reference.
# Instruments that reference the removal-unit price (:ne) pay only on the units actually sold, i.e. on
# `ctx.ne_share` × tonnes, where `ne_share` is the share of biogenic tonnes sold as certified units (set by the
# stacking rule, 1 without stacking restrictions).
# Every instrument has a `support` flag (default true): whether it counts as public support for the stacking rules.
# The volatility channel works through the *shape* of the exercise value in the state (an instrument that pays when
# a price is low makes the project value less sensitive to it); the discount rate is constant, so risk premia do not
# change with volatility.

abstract type PolicyInstrument end

"""
    PolicyContext

Everything an instrument needs about the project at decision year `τ`: construction lag `L`, life `N`, captured
tonnes per operating year, total CAPEX, the locked removal price, the functions `expected(ref, t)` = E[P_ref(t)] and
`put(ref, t, K)` = E[max(K − P_ref(t), 0)] for `ref ∈ (:ets, :ne)`, and `ne_share`, the share of biogenic tonnes sold as
certified removal units (volume scaling of removal-price instruments).
"""
Base.@kwdef struct PolicyContext
    p::Params
    τ::Int
    L::Int
    N::Int
    q_biogenic::Vector{Float64}
    q_fossil::Vector{Float64}
    q_total::Vector{Float64}
    capex_total::Float64
    ne_locked::Float64
    expected::Function
    put::Function
    ne_share::Float64
end

"Calendar year of operating year `j` (1 = first operating year)."
op_year(ctx::PolicyContext, j::Integer) = ctx.τ + ctx.L + j - 1

"Captured tonnes per operating year of the kind `which` (`:biogenic`, `:fossil` or `:all`)."
function tonnes(ctx::PolicyContext, which::Symbol)
    which === :biogenic && return ctx.q_biogenic
    which === :fossil && return ctx.q_fossil
    which === :all && return ctx.q_total
    throw(ArgumentError("tonnes must be :biogenic, :fossil or :all, got :$which"))
end

const TONNE_KINDS = (:biogenic, :fossil, :all)
const REFERENCES = (:ets, :ne)
check_tonnes(w) = w in TONNE_KINDS || throw(ArgumentError("tonnes must be one of $TONNE_KINDS, got :$w"))
check_reference(r) = r in REFERENCES || throw(ArgumentError("reference must be one of $REFERENCES, got :$r"))
check_duration(d) = d >= 1 || throw(ArgumentError("duration must be at least 1 year"))

"Whether the instrument is available for an investment decided in year `τ` (default: always)."
eligible(::PolicyInstrument, ::Integer) = true

"Whether the instrument counts as public support for the stacking rules (the `support` flag; wrappers delegate)."
counts_as_support(i::PolicyInstrument) = i.support

"Expected change in the project's cash flow over the project timeline (length L+N)."
function expected_cashflow_effect end

"""
Expected public cost over the project timeline (length L+N); positive = government outlay. Default: a pure transfer,
where what the project receives is what the government pays (`public cost = cash effect`); a symmetric CCfD that
pays back when the price is high has a negative cost in those years.
"""
expected_public_cost(instr::PolicyInstrument, ctx::PolicyContext) = expected_cashflow_effect(instr, ctx)

##### fixed premium #####

"""
    FixedPremium(; rate, duration, tonnes = :all, support = true)

Fixed payment `rate` [EUR/tCO2] on the captured tonnes of the given kind in each of the first `duration` operating years.
Channel: level.
"""
struct FixedPremium <: PolicyInstrument
    rate::Float64
    duration::Int
    tonnes::Symbol
    support::Bool
    function FixedPremium(rate::Real, duration::Integer, tonnes::Symbol, support::Bool)
        rate >= 0 || throw(ArgumentError("rate must be non-negative"))
        check_duration(duration); check_tonnes(tonnes)
        new(rate, duration, tonnes, support)
    end
end
FixedPremium(; rate::Real, duration::Integer, tonnes::Symbol = :all, support::Bool = true) =
    FixedPremium(rate, duration, tonnes, support)

function expected_cashflow_effect(f::FixedPremium, ctx::PolicyContext)
    out = zeros(ctx.L + ctx.N)
    q = tonnes(ctx, f.tonnes)
    for j in 1:min(f.duration, ctx.N)
        out[ctx.L + j] = f.rate * q[j]
    end
    return out
end

##### capex grant #####

"""
    CapexGrant(; share = 0.0, amount = 0.0, support = true)

Grant of `share` × total CAPEX plus a fixed `amount` [EUR], paid pro rata with the CAPEX phasing over the construction
years. Channel: level.
"""
struct CapexGrant <: PolicyInstrument
    share::Float64
    amount::Float64
    support::Bool
    function CapexGrant(share::Real, amount::Real, support::Bool)
        0 <= share <= 1 || throw(ArgumentError("share must lie in [0, 1]"))
        amount >= 0 || throw(ArgumentError("amount must be non-negative"))
        new(share, amount, support)
    end
end
CapexGrant(; share::Real = 0.0, amount::Real = 0.0, support::Bool = true) = CapexGrant(share, amount, support)

function expected_cashflow_effect(g::CapexGrant, ctx::PolicyContext)
    out = zeros(ctx.L + ctx.N)
    out[1:ctx.L] .= (g.share * ctx.capex_total + g.amount) / ctx.L
    return out
end

##### contract for difference and price floor #####

# payment per tonne in operating year j for a reference price: symmetric K - E[P]; one-sided E[max(K - P, 0)].
# Instruments on the removal-unit price pay only on the units sold (ne_share × tonnes).
function _cfd_effect(ctx::PolicyContext, reference::Symbol, strike::Real, duration::Integer, symmetric::Bool,
                     which::Symbol, cap::Real)
    out = zeros(ctx.L + ctx.N)
    q = tonnes(ctx, which)
    scale = reference === :ne ? ctx.ne_share : 1.0
    for j in 1:min(duration, ctx.N)
        t = op_year(ctx, j)
        per_tonne = symmetric ? strike - ctx.expected(reference, t) : ctx.put(reference, t, strike)
        out[ctx.L + j] = scale * min(q[j], cap) * per_tonne
    end
    return out
end

"""
    CCfD(; reference, strike, duration, symmetric = true, tonnes = :all, volume_cap = Inf, support = true)

Carbon contract for difference on the price of `reference` (`:ets` or `:ne`). Per tonne (up to `volume_cap` tonnes/year of the
given kind) in each of the first `duration` operating years the state pays `strike − P_ref(t)`; if `symmetric = false` only
when positive, `max(strike − P_ref(t), 0)` (one-sided, asymmetric). With `reference = :ne` it pays only on the units sold.
Channel: volatility (+ level).
"""
struct CCfD <: PolicyInstrument
    reference::Symbol
    strike::Float64
    duration::Int
    symmetric::Bool
    tonnes::Symbol
    volume_cap::Float64
    support::Bool
    function CCfD(reference::Symbol, strike::Real, duration::Integer, symmetric::Bool, tonnes::Symbol,
                  volume_cap::Real, support::Bool)
        check_reference(reference); check_duration(duration); check_tonnes(tonnes)
        strike >= 0 || throw(ArgumentError("strike must be non-negative"))
        volume_cap > 0 || throw(ArgumentError("volume_cap must be positive"))
        new(reference, strike, duration, symmetric, tonnes, volume_cap, support)
    end
end
CCfD(; reference::Symbol, strike::Real, duration::Integer, symmetric::Bool = true, tonnes::Symbol = :all,
     volume_cap::Real = Inf, support::Bool = true) =
    CCfD(reference, strike, duration, symmetric, tonnes, volume_cap, support)

expected_cashflow_effect(c::CCfD, ctx::PolicyContext) =
    _cfd_effect(ctx, c.reference, c.strike, c.duration, c.symmetric, c.tonnes, c.volume_cap)

"""
    PriceFloor(; floor, duration, reference = :ne, tonnes = :biogenic, volume_cap = Inf, support = true)

Floor on the price of `reference` (default the removal price): the state pays `max(floor − P_ref(t), 0)` per tonne in each of
the first `duration` operating years (a one-sided contract for difference). With `reference = :ne` it pays only on the units
sold. Channel: volatility (+ level).
"""
struct PriceFloor <: PolicyInstrument
    reference::Symbol
    floor::Float64
    duration::Int
    tonnes::Symbol
    volume_cap::Float64
    support::Bool
    function PriceFloor(reference::Symbol, floor::Real, duration::Integer, tonnes::Symbol, volume_cap::Real,
                        support::Bool)
        check_reference(reference); check_duration(duration); check_tonnes(tonnes)
        floor >= 0 || throw(ArgumentError("floor must be non-negative"))
        volume_cap > 0 || throw(ArgumentError("volume_cap must be positive"))
        new(reference, floor, duration, tonnes, volume_cap, support)
    end
end
PriceFloor(; floor::Real, duration::Integer, reference::Symbol = :ne, tonnes::Symbol = :biogenic,
           volume_cap::Real = Inf, support::Bool = true) =
    PriceFloor(reference, floor, duration, tonnes, volume_cap, support)

expected_cashflow_effect(f::PriceFloor, ctx::PolicyContext) =
    _cfd_effect(ctx, f.reference, f.floor, f.duration, false, f.tonnes, f.volume_cap)

##### transport and storage cost reduction #####

"""
    TSCostReduction(; delta, from_year, public_cost_per_tonne = 0.0, public_lump_sum = 0.0, support = true)

Permanent reduction `delta` [EUR/tCO2] of transport and storage cost on all captured tonnes in operating years from
calendar year `from_year` on (e.g. a public pipeline or onshore store ready in `from_year`). It is available to any
investment decision; a plant that operates before `from_year` simply does not benefit before then.

Public cost accounting: `public_cost_per_tonne` [EUR/tCO2] on the tonnes that benefit
plus an allocated `public_lump_sum` [EUR] paid in the first year the plant benefits. Choose these to represent the full
infrastructure cost, an allocated share, or user-fee recovery (negative per-tonne cost). Set `support = false` if
access to general infrastructure should not count as public support in the stacking rules.
"""
struct TSCostReduction <: PolicyInstrument
    delta::Float64
    from_year::Int
    public_cost_per_tonne::Float64
    public_lump_sum::Float64
    support::Bool
    function TSCostReduction(delta::Real, from_year::Integer, per_tonne::Real, lump::Real, support::Bool)
        delta >= 0 || throw(ArgumentError("delta must be non-negative"))
        lump >= 0 || throw(ArgumentError("public_lump_sum must be non-negative"))
        new(delta, from_year, per_tonne, lump, support)
    end
end
TSCostReduction(; delta::Real, from_year::Integer, public_cost_per_tonne::Real = 0.0,
                public_lump_sum::Real = 0.0, support::Bool = true) =
    TSCostReduction(delta, from_year, public_cost_per_tonne, public_lump_sum, support)

function expected_cashflow_effect(c::TSCostReduction, ctx::PolicyContext)
    out = zeros(ctx.L + ctx.N)
    for j in 1:ctx.N
        op_year(ctx, j) >= c.from_year && (out[ctx.L + j] = c.delta * ctx.q_total[j])
    end
    return out
end

function expected_public_cost(c::TSCostReduction, ctx::PolicyContext)
    out = zeros(ctx.L + ctx.N)
    first_benefit = nothing
    for j in 1:ctx.N
        if op_year(ctx, j) >= c.from_year
            first_benefit === nothing && (first_benefit = j)
            out[ctx.L + j] = c.public_cost_per_tonne * ctx.q_total[j]
        end
    end
    first_benefit === nothing || (out[ctx.L + first_benefit] += c.public_lump_sum)
    return out
end

##### support window #####

"""
    SupportWindow(inner, t_open, t_close; award_probability = 1.0)

Makes `inner` available only for investment decisions taken in `t_open ≤ τ ≤ t_close` (support that expires).
`award_probability` < 1 scales the expected effect and cost of `inner` by that probability (a simple expected-value
treatment: the investment decision is taken before the award is known). The `support` flag of `inner` applies.
Channel: availability window.
"""
struct SupportWindow{I<:PolicyInstrument} <: PolicyInstrument
    inner::I
    t_open::Int
    t_close::Int
    award_probability::Float64
    function SupportWindow(inner::I, t_open::Integer, t_close::Integer, award_probability::Real) where {I<:PolicyInstrument}
        t_open <= t_close || throw(ArgumentError("t_open must not be after t_close"))
        0 <= award_probability <= 1 || throw(ArgumentError("award_probability must lie in [0, 1]"))
        new{I}(inner, t_open, t_close, award_probability)
    end
end
SupportWindow(inner::PolicyInstrument, t_open::Integer, t_close::Integer; award_probability::Real = 1.0) =
    SupportWindow(inner, t_open, t_close, award_probability)

eligible(w::SupportWindow, τ::Integer) = w.t_open <= τ <= w.t_close && eligible(w.inner, τ)
counts_as_support(w::SupportWindow) = counts_as_support(w.inner)

expected_cashflow_effect(w::SupportWindow, ctx::PolicyContext) =
    w.award_probability .* expected_cashflow_effect(w.inner, ctx)
expected_public_cost(w::SupportWindow, ctx::PolicyContext) =
    w.award_probability .* expected_public_cost(w.inner, ctx)

##### aggregation #####

"""
    policy_flows(policy, ctx) -> (cash, cost)

Sum of the expected cash effects and expected public costs of all instruments of `policy` that are eligible for an
investment in `ctx.τ`, as vectors over the project timeline.
"""
function policy_flows(policy::AbstractVector{<:PolicyInstrument}, ctx::PolicyContext)
    cash = zeros(ctx.L + ctx.N)
    cost = zeros(ctx.L + ctx.N)
    for instr in policy
        eligible(instr, ctx.τ) || continue
        cash .+= expected_cashflow_effect(instr, ctx)
        cost .+= expected_public_cost(instr, ctx)
    end
    return (; cash, cost)
end

"Whether the policy gives public support for an investment in year `τ`: some eligible instrument has `support = true`."
receives_support(policy::AbstractVector{<:PolicyInstrument}, τ::Integer) =
    any(i -> eligible(i, τ) && counts_as_support(i), policy)

"Expected cash effect (over the project timeline) of the eligible instruments that count as public support."
function support_cash(policy::AbstractVector{<:PolicyInstrument}, ctx::PolicyContext)
    cash = zeros(ctx.L + ctx.N)
    for instr in policy
        (eligible(instr, ctx.τ) && counts_as_support(instr)) || continue
        cash .+= expected_cashflow_effect(instr, ctx)
    end
    return cash
end
