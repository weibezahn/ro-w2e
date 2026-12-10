##### value of investing at τ #####
#
# One cash-flow core (`_core`) is shared by
#   * project_value(p, τ, ne_price)             deterministic: ETS and electricity follow their mean paths
#   * project_value(p, model, τ, y)             state-dependent: expected prices given the state Y_τ = y (analytic)
#   * project_value_mc(p, model, τ, y; Z)       nested Monte Carlo of the same quantity (used only to validate the analytic expectations)
# Prices enter as functions of the calendar year, so all variants use identical timing and cost logic.
# All variants accept
#   removal   a RemovalRule (default PriceLock()): how removal units are priced and sold
#   stacking  a StackingRule (default FullStacking()): how public support and unit sales interact
#   policy    a vector of PolicyInstrument (default empty); instruments not eligible at τ (e.g. an expired
#             SupportWindow) have no effect.
# The stacking outcome (share of tonnes sold as units, share of unit revenue clawed back) is fixed at the decision date
# from the expected flows given the state at τ.

"""
    _core(p, τ, ne_price, ets_price, el_price, ne_spot, put, removal, policy, share, claw)

Annual cash flows of investing in year `τ`. `ets_price(t)`, `el_price(t)` and `ne_spot(t)` give the (expected) ETS
price [EUR/tCO2], electricity price [EUR/MWh] and spot removal price [EUR/tCO2] of calendar year `t`; `ne_price` is the
removal price at the decision date (the locked price); `put(ref, t, K)` is `E[max(K − P_ref(t), 0)]` for the policy
instruments. `share` of the biogenic tonnes is sold as units and `claw` of that unit revenue is paid back to the state.
Returns the component vectors (length L+N), the NPV at τ and the public cost.
"""
function _core(p::Params, τ::Integer, ne_price::Real, ets_price, el_price, ne_spot, put,
               removal::RemovalRule, policy::AbstractVector{<:PolicyInstrument}, share::Real, claw::Real)
    L, N = p.plant.buildtime, p.plant.lifetime
    op_years = (τ + L):(τ + L + N - 1)
    (τ >= p.first_year && last(op_years) <= p.last_year) || throw(ArgumentError(
        "investment in $τ needs years $τ:$(last(op_years)); model years are $(p.first_year):$(p.last_year)"))

    T = L + N
    z() = zeros(T)
    capex, unit_rev, taxav, etsav = z(), z(), z(), z()
    opex_cap, opex_en, opex_tr, opex_st = z(), z(), z(), z()

    capex[1:L] .= -capex_schedule(p, τ)
    tr_unit, st_unit = opex_transport_unit(p, τ), opex_storage_unit(p, τ)
    qb, qf, qt = zeros(N), zeros(N), zeros(N)

    for (j, t) in enumerate(op_years)
        i = L + j                                         # position in the project timeline
        cap = co2_captured(p, t)
        pen = energy_penalty(p, t)
        p_el = el_price(t)
        p_th = p_el * p.markets.heat_price_share
        allowances = p.markets.free_allowances_2025 * p.series.free_allowance_share[t]
        qb[j], qf[j], qt[j] = cap.biogenic, cap.fossil, cap.total

        unit_rev[i] = removal_revenue(removal, p, j, cap.biogenic, ne_price, ne_spot(t))   # all tonnes sold as units
        taxav[i]   = cap.fossil * p.series.tax_co2[t]
        etsav[i]   = (cap.fossil - allowances) * ets_price(t)
        opex_cap[i] = -(p.costs.opex_capture + p.costs.opex_heatpump)
        opex_en[i]  = -(pen.electricity * p_el + pen.heat * p_th)
        opex_tr[i]  = -cap.total * tr_unit
        opex_st[i]  = -cap.total * st_unit
    end

    ctx = PolicyContext(p, τ, L, N, qb, qf, qt, capex_total(p, τ), ne_price,
                        (ref, t) -> ref === :ets ? ets_price(t) : ne_spot(t), put, share)
    flows = policy_flows(policy, ctx)

    removal_rev = share * (1 - claw) .* unit_rev            # unit revenue kept by the project
    clawed = share * claw .* unit_rev                       # unit revenue paid back to the state
    public = flows.cost .- clawed                           # clawback counts as negative public cost

    ebitda = removal_rev .+ taxav .+ etsav .+ opex_cap .+ opex_en .+ opex_tr .+ opex_st .+ flows.cash
    depreciation = [zeros(L); fill(-capex_total(p, τ) / N, N)]
    tax = -p.finance.tax_rate .* max.(ebitda .+ depreciation, 0.0)
    fcff = ebitda .+ capex .+ tax

    r = discount_rate(p, τ)
    df = [(1 + r)^-(k - 1) for k in 1:T]
    return (; capex, removal = removal_rev, unit_revenue = unit_rev, taxav, etsav, opex_cap, opex_en, opex_tr, opex_st,
              policy = flows.cash, public_cost = public, ebitda, tax, fcff, df, npv = sum(fcff .* df),
              public_cost_pv = public_cost_pv(p, τ, public), share = float(share), claw = float(claw), ctx, T)
end

# stacking outcome from the expected flows at full unit sale
function _stacking_outcome(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking::StackingRule)
    stacking isa FullStacking && return StackingOutcome(1.0, 0.0)
    ref = _core(p, τ, ne_price, ets, el, ne, put, removal, policy, 1.0, 0.0)
    return stacking_outcome(stacking, ref, policy)
end

const PARTICIPATION_MODES = (:mandatory, :voluntary)

# Decision taken at τ from the expected flows: which instruments apply and the stacking outcome.
#   :mandatory  the whole policy applies whenever its instruments are eligible
#   :voluntary  the investor takes the support package (instruments with `support = true`, plus the stacking rule) only if
#               that raises the expected NPV; otherwise only the instruments with `support = false` apply and units are
#               sold in full. Indifference counts as declining (the state pays nothing).
function _decide(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking, participation::Symbol)
    participation in PARTICIPATION_MODES || throw(ArgumentError(
        "participation must be one of $PARTICIPATION_MODES, got :$participation"))
    outcome = _stacking_outcome(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking)
    if participation === :voluntary
        with_package = _core(p, τ, ne_price, ets, el, ne, put, removal, policy, outcome.share, outcome.claw).npv
        kept = filter(i -> !counts_as_support(i), policy)
        without = _core(p, τ, ne_price, ets, el, ne, put, removal, kept, 1.0, 0.0).npv
        if !(with_package > without + 1e-9 * (1 + abs(without)))
            return (policy = kept, outcome = StackingOutcome(1.0, 0.0), participates = false)
        end
    end
    return (policy = policy, outcome, participates = true)
end

function _cashflows(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking::StackingRule,
                    participation::Symbol = :mandatory; decision = nothing)
    d = decision === nothing ? _decide(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking, participation) : decision
    c = _core(p, τ, ne_price, ets, el, ne, put, removal, d.policy, d.outcome.share, d.outcome.claw)
    return merge(c, (participates = d.participates, policy_used = d.policy))
end

function _components(τ::Integer, c)
    return DataFrame(
        year = τ:(τ + c.T - 1), capex = c.capex, removal_revenue = c.removal, co2_tax_avoidance = c.taxav,
        ets_avoidance = c.etsav, opex_capture = c.opex_cap, opex_energy = c.opex_en,
        opex_transport = c.opex_tr, opex_storage = c.opex_st, policy_effect = c.policy,
        ebitda = c.ebitda, tax = c.tax, fcff = c.fcff, discount_factor = c.df, public_cost = c.public_cost)
end

# deterministic price views: ETS and electricity follow their series, the spot removal price stays at the decision-date price
function _deterministic_inputs(p::Params, ne_price::Real)
    ets = t -> p.series.price_ets[t]
    el = t -> p.series.price_el[t]
    ne = t -> float(ne_price)
    put = (ref, t, K) -> max(K - (ref === :ets ? ets(t) : ne(t)), 0.0)
    return ets, el, ne, put
end

"""
    project_value(p, τ, ne_price; removal = PriceLock(), stacking = FullStacking(), participation = :mandatory,
                  policy = []) -> (npv, components, public_cost_pv, share, participates)

Unlevered NPV, in real EUR **at the decision date τ**, of investing in the CCS retrofit in year `τ` when the removal price is
`ne_price` [EUR/tCO2], plus a `DataFrame` of the annual components, the present value (at τ, discounted with
`public_discount_rate`) of the public cost of the `policy` (net of any clawback), the `share` of biogenic tonnes sold as
units, and whether the support package is taken (`participates`; with `participation = :voluntary` the investor declines
it if that lowers the NPV, see `_decide`). ETS and electricity prices follow their deterministic mean paths and the spot removal
price stays at `ne_price`.

Timing: CAPEX is paid in τ, …, τ+L-1 and operation runs in τ+L, …, τ+L+N-1. Cash flows are
discounted with exponent k-1 (k = 1 for year τ), so the first CAPEX year has discount factor 1.
The discount rate is `discount_rate(p, τ)`, constant over the project's life.

Revenues: removal units (sold according to `removal` and `stacking`; price-lock rule: biogenic tonnes × price locked at τ ×
`removal_price_factor`), avoided CO2 tax and avoided ETS cost on fossil tonnes (net of free allowances), and policy cash
flows. Costs: capture O&M, lost electricity and heat sales, transport and storage.
Corporate tax is `tax_rate × max(EBIT, 0)` with straight-line depreciation over the operating life
(simplified: no loss carry-forward).
"""
function project_value(p::Params, τ::Integer, ne_price::Real; removal::RemovalRule = PriceLock(),
                       stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory,
                       policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    ets, el, ne, put = _deterministic_inputs(p, ne_price)
    c = _cashflows(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking, participation)
    return (npv = c.npv, components = _components(τ, c), public_cost_pv = c.public_cost_pv, share = c.share,
            participates = c.participates)
end

function _check_state_model(p::Params, model::ProcessModel, y::AbstractVector)
    p.finance.tax_rate == 0 || throw(ArgumentError(
        "state-dependent valuation needs tax_rate = 0: tax = rate·max(EBIT,0) is non-linear in prices, " *
        "so expected prices cannot be plugged in"))
    length(y) == nfactors(model) || throw(ArgumentError("state y must have length $(nfactors(model))"))
    return (ets = factor_index(model, :ets), ne = factor_index(model, :ne), el = factor_index(model, :el))
end

# analytic inputs given the state y at τ: expected prices and expected puts (lognormal formulas)
function _state_inputs(model::ProcessModel, ix, τ::Integer, y::AbstractVector{<:Real})
    ne_price = only(price_from_state(model, ix.ne, y[ix.ne], τ))
    ets = t -> cond_mean(model, ix.ets, y[ix.ets], τ, t)
    el = t -> cond_mean(model, ix.el, y[ix.el], τ, t)
    ne = t -> cond_mean(model, ix.ne, y[ix.ne], τ, t)
    put = (ref, t, K) -> ref === :ets ? cond_put(model, ix.ets, y[ix.ets], τ, t, K) :
                                        cond_put(model, ix.ne, y[ix.ne], τ, t, K)
    return ne_price, ets, el, ne, put
end

"""
    project_value(p, model, τ, y; removal = PriceLock(), stacking = FullStacking(), policy = [])
        -> (npv, components, public_cost_pv, share)

Expected NPV at τ of investing in year `τ` given the log-deviation state `y = Y_τ` (ordered as `model`), and the expected
public cost of the `policy`. Cash flows are linear in prices (and policy payoffs are put/call-type), so analytic conditional
expectations (`cond_mean`, `cond_put`) give the exact conditional expectation: no nested simulation. The removal price at
the decision date is `price_from_state(model, :ne, y, τ)`. The stacking outcome is determined from expected flows at τ.
Requires `tax_rate = 0`.
"""
function project_value(p::Params, model::ProcessModel, τ::Integer, y::AbstractVector{<:Real};
                       removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                       participation::Symbol = :mandatory,
                       policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    ix = _check_state_model(p, model, y)
    ne_price, ets, el, ne, put = _state_inputs(model, ix, τ, y)
    c = _cashflows(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking, participation)
    return (npv = c.npv, components = _components(τ, c), public_cost_pv = c.public_cost_pv, share = c.share,
            participates = c.participates)
end

"""
    project_economics(p, model, τ, y; removal, stacking, participation, policy)
        -> (npv, public_cost_pv, share, participates)

Fast variant of the state-dependent `project_value` without the component table: NPV at τ, public-cost present value at τ,
the share of tonnes sold as units and whether the support package is taken.
"""
function project_economics(p::Params, model::ProcessModel, τ::Integer, y::AbstractVector{<:Real};
                           removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                           participation::Symbol = :mandatory,
                           policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    ix = _check_state_model(p, model, y)
    ne_price, ets, el, ne, put = _state_inputs(model, ix, τ, y)
    c = _cashflows(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking, participation)
    return (npv = c.npv, public_cost_pv = c.public_cost_pv, share = c.share, participates = c.participates)
end

"Fast variant of the state-dependent `project_value`: returns only the NPV at τ."
project_npv(p::Params, model::ProcessModel, τ::Integer, y::AbstractVector{<:Real}; kwargs...) =
    project_economics(p, model, τ, y; kwargs...).npv

"Label of instrument number `n` of a policy: its position and type, e.g. `\"2:CCfD\"` (windows show the wrapped type)."
instrument_label(n::Integer, i::PolicyInstrument) = string(n, ":", nameof(typeof(i)))
instrument_label(n::Integer, w::SupportWindow) = string(n, ":SupportWindow(", nameof(typeof(w.inner)), ")")

"""
    project_cost_breakdown(p, model, τ, y; removal, stacking, participation, policy) -> Vector{Pair{String,Float64}}

Expected public cost split by instrument for an investment in `τ` at state `y`, in base-year money (discounted with the
public rate): one entry per eligible instrument that is applied (labelled by its position in `policy`) and a `"clawback"`
entry (negative) if part of the unit revenue is paid back. The entries sum to the public cost of `project_economics`
converted to base-year money. A declined support package contributes no entries.
"""
function project_cost_breakdown(p::Params, model::ProcessModel, τ::Integer, y::AbstractVector{<:Real};
                                removal::RemovalRule = PriceLock(), stacking::StackingRule = FullStacking(),
                                participation::Symbol = :mandatory,
                                policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    ix = _check_state_model(p, model, y)
    ne_price, ets, el, ne, put = _state_inputs(model, ix, τ, y)
    c = _cashflows(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking, participation)
    items = Pair{String,Float64}[]
    for instr in c.policy_used
        eligible(instr, τ) || continue
        n = findfirst(i -> i === instr, policy)
        pv = public_cost_pv(p, τ, expected_public_cost(instr, c.ctx))
        push!(items, instrument_label(n, instr) => public_cost_base_year(p, τ, pv))
    end
    if c.claw > 0
        pv = public_cost_pv(p, τ, (-c.share * c.claw) .* c.unit_revenue)
        push!(items, "clawback" => public_cost_base_year(p, τ, pv))
    end
    return items
end

"""
    npv_breakdown(p, model, τ, y; removal, stacking, participation, policy) -> DataFrame

Present value (at the decision date τ, at the project rate, and in base-year money) of each component of the project's
free cash flow for an investment in year `τ` at state `y`; the `total` row equals the NPV.
"""
function npv_breakdown(p::Params, model::ProcessModel, τ::Integer, y::AbstractVector{<:Real}; kwargs...)
    r = project_value(p, model, τ, y; kwargs...)
    c, df = r.components, r.components.discount_factor
    names = [:capex, :removal_revenue, :co2_tax_avoidance, :ets_avoidance, :opex_capture, :opex_energy,
             :opex_transport, :opex_storage, :policy_effect, :tax]
    pv = [sum(c[!, n] .* df) for n in names]
    f = 1 / (1 + discount_rate(p, τ))^(τ - p.base_year)
    out = DataFrame(component = [string.(names); "total"], pv_decision_date = [pv; sum(pv)])
    out.pv_base_year = out.pv_decision_date .* f
    return out
end

"""
    project_value_mc(p, model, τ, y; Z, removal, stacking, participation, policy)
        -> (npv, stderr, public_cost_pv, public_stderr)

The same quantities as `project_value(p, model, τ, y)`, computed by inner simulation: ETS, electricity and removal
prices are simulated from the state `y` with the shocks `Z[path, step, factor]` (`nsteps ≥ buildtime + lifetime − 1`), and
the realised cash flows and policy payments of each path are averaged. The stacking outcome and the participation decision
are the ones determined at τ from the analytic expected flows (they are known at the decision date and the same for every
path). Used only to validate the analytic expectations.
"""
function project_value_mc(p::Params, model::ProcessModel, τ::Integer, y::AbstractVector{<:Real};
                          Z::AbstractArray{<:Real,3}, removal::RemovalRule = PriceLock(),
                          stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory,
                          policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[])
    ix = _check_state_model(p, model, y)
    nsteps = p.plant.buildtime + p.plant.lifetime - 1
    size(Z, 2) >= nsteps || throw(ArgumentError("Z needs at least $nsteps steps"))
    Y = simulate_deviations(model, view(Z, :, 1:nsteps, :); y0 = y)       # column k+1 = year τ + k
    ne_price, ets_a, el_a, ne_a, put_a = _state_inputs(model, ix, τ, y)
    decision = _decide(p, τ, ne_price, ets_a, el_a, ne_a, put_a, removal, policy, stacking, participation)
    res = map(axes(Y, 1)) do r
        path(i, t) = only(price_from_state(model, i, Y[r, t - τ + 1, i], t))
        ets(t) = path(ix.ets, t)
        el(t) = path(ix.el, t)
        ne(t) = path(ix.ne, t)
        put(ref, t, K) = max(K - (ref === :ets ? ets(t) : ne(t)), 0.0)     # realised payoff
        c = _cashflows(p, τ, ne_price, ets, el, ne, put, removal, policy, stacking; decision)
        (c.npv, c.public_cost_pv)
    end
    npvs, pubs = first.(res), last.(res)
    n = length(res)
    return (npv = mean(npvs), stderr = std(npvs) / sqrt(n), public_cost_pv = mean(pubs), public_stderr = std(pubs) / sqrt(n))
end

"""
    npv_base_year(p, τ, npv_τ)

Convert an NPV at decision date τ into base-year money, `npv_τ / (1 + r)^(τ - base_year)` with
r = `discount_rate(p, τ)`. All values of the model are in base-year money.
"""
npv_base_year(p::Params, τ::Integer, npv_τ::Real) = npv_τ / (1 + discount_rate(p, τ))^(τ - p.base_year)
