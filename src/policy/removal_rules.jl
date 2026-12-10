##### carbon removal market rules #####
#
# How the plant's certified removal units are sold. Implemented:
#   PriceLock    the removal price is locked at its decision-date value P(τ); full price for the
#                first `lock_years` operating years, then `lock_discount` of it (non-additionality).
#   OfftakeSpot  A share φ of the volume of the first M operating years is contracted at the locked
#                price (1 + π)·P(τ) (enabling premium π); the remaining volume is sold at the spot price of each year.
# The stacking rules (FullStacking, ProportionalAttribution, Clawback, Exclusion) are in stacking.jl.
# `removal_revenue` is the only function the project valuation depends on.

abstract type RemovalRule end

"Price-lock rule: price locked at the decision date; full price for the first years, then a discounted price."
struct PriceLock <: RemovalRule end

"""
    OfftakeSpot(; share, years, premium = 0.0)

Enabling-offtake rule: a share `share` (φ) of the removal volume of the first `years` (M) operating years is sold at
the locked offtake price `(1 + premium)·P(τ)`; the rest is sold at the spot price of the year.
`premium = 0` is a pure lock-in effect.
"""
struct OfftakeSpot <: RemovalRule
    share::Float64
    years::Int
    premium::Float64
    function OfftakeSpot(share::Real, years::Integer, premium::Real)
        0 <= share <= 1 || throw(ArgumentError("share must lie in [0, 1]"))
        years >= 0 || throw(ArgumentError("years must be non-negative"))
        premium >= 0 || throw(ArgumentError("premium must be non-negative"))
        new(share, years, premium)
    end
end
OfftakeSpot(; share::Real, years::Integer, premium::Real = 0.0) = OfftakeSpot(share, years, premium)

"""
    removal_price_factor(p, k)

Share of the decision-date removal price received in operating year `k` under the price-lock rule: the full price for
the first `lock_years` years (contracted volumes), then `lock_discount`.
"""
removal_price_factor(p::Params, k::Integer) =
    k <= p.removal.lock_years ? 1.0 : p.removal.lock_discount

"""
    removal_revenue(rule, p, j, tonnes, locked, spot)

Revenue [EUR] from selling `tonnes` of removal units in operating year `j` (1 = first year), where `locked` is the
removal price at the decision date and `spot` the (expected) spot price of that year.
"""
removal_revenue(::PriceLock, p::Params, j::Integer, tonnes::Real, locked::Real, spot::Real) =
    p.removal.after_contract_spot == 1 ?
        tonnes * (j <= p.removal.lock_years ? locked : p.removal.lock_discount * spot) :   # contract years at the locked price, then spot
        tonnes * locked * removal_price_factor(p, j)

removal_revenue(r::OfftakeSpot, ::Params, j::Integer, tonnes::Real, locked::Real, spot::Real) =
    tonnes * (j <= r.years ? r.share * (1 + r.premium) * locked + (1 - r.share) * spot : spot)
