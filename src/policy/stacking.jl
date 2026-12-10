##### stacking rules: public support vs sale of certified removal units #####
#
# Public support and the sale of certified removal units ("units") can be combined fully, partly or not at all.
# A rule decides, at the decision date τ and from *expected* flows given the state at τ, a `StackingOutcome`:
#   share  s    share of the biogenic tonnes that can be sold as units (instruments on the unit price pay on s × tonnes)
#   claw   c    share of the unit revenue that is paid back to the state (negative public cost)
# so the project keeps s·(1 − c)·(unit revenue) and the state receives s·c·(unit revenue).
# Support means an instrument that is eligible at τ and has `support = true` (see `counts_as_support`).
#
#   FullStacking              s = 1, c = 0 (baseline reading of the current EU default for BioCCS)
#   ProportionalAttribution   s = F_units(s) / (F_units(s) + F_public(s)) with F_units = s·U (present value of unit revenue
#                             at full sale U) and F_public the present value of the support cash flows, both at the
#                             project rate, F_public floored at 0 (Öko-Institut proposal); solved by fixed-point iteration
#                             because both sides depend on s
#   Clawback(c)               s = 1, c = c if support is received
#   Exclusion                 s = 0 if any support is received

abstract type StackingRule end

"Units can be sold in full whatever public support is received."
struct FullStacking <: StackingRule end

"No units can be sold if any public support is received."
struct Exclusion <: StackingRule end

"""
    Clawback(; share)

Units can be sold, but if public support is received the state claws back `share` of the unit revenue
(counted as negative public cost).
"""
struct Clawback <: StackingRule
    share::Float64
    function Clawback(share::Real)
        0 <= share <= 1 || throw(ArgumentError("clawback share must lie in [0, 1]"))
        new(share)
    end
end
Clawback(; share::Real) = Clawback(share)

"""
    ProportionalAttribution(; tol = 1e-12, maxiter = 1000)

Share of units sold `s = F_units/(F_units + F_public)`, solved by fixed-point iteration from `s = 1`.
"""
struct ProportionalAttribution <: StackingRule
    tol::Float64
    maxiter::Int
    function ProportionalAttribution(tol::Real, maxiter::Integer)
        tol > 0 || throw(ArgumentError("tol must be positive"))
        maxiter >= 1 || throw(ArgumentError("maxiter must be at least 1"))
        new(tol, maxiter)
    end
end
ProportionalAttribution(; tol::Real = 1e-12, maxiter::Integer = 1000) = ProportionalAttribution(tol, maxiter)

"Result of a stacking rule: share of tonnes sold as units and share of unit revenue clawed back."
struct StackingOutcome
    share::Float64
    claw::Float64
end

pv(x::AbstractVector{<:Real}, df::AbstractVector{<:Real}) = sum(x .* df)

"""
    stacking_outcome(rule, ref, policy) -> StackingOutcome

`ref` is the cash-flow core evaluated at full unit sale (`share = 1`, `claw = 0`): it provides the unit revenue
vector `ref.unit_revenue`, the project discount factors `ref.df` and the policy context `ref.ctx`.
"""
stacking_outcome(::FullStacking, ref, policy) = StackingOutcome(1.0, 0.0)

stacking_outcome(::Exclusion, ref, policy) =
    StackingOutcome(receives_support(policy, ref.ctx.τ) ? 0.0 : 1.0, 0.0)

stacking_outcome(c::Clawback, ref, policy) =
    StackingOutcome(1.0, receives_support(policy, ref.ctx.τ) ? c.share : 0.0)

function stacking_outcome(rule::ProportionalAttribution, ref, policy)
    receives_support(policy, ref.ctx.τ) || return StackingOutcome(1.0, 0.0)
    U = pv(ref.unit_revenue, ref.df)                          # PV of unit revenue when all tonnes are sold
    U > 0 || return StackingOutcome(1.0, 0.0)                 # no unit revenue to attribute
    F(s) = max(pv(support_cash(policy, with(ref.ctx; ne_share = s)), ref.df), 0.0)
    s = 1.0
    for _ in 1:rule.maxiter
        den = s * U + F(s)
        den > 0 || break
        s_new = s * U / den
        converged = abs(s_new - s) < rule.tol || s_new < rule.tol
        s = s_new
        converged && break
    end
    return StackingOutcome(clamp(s, 0.0, 1.0), 0.0)
end
