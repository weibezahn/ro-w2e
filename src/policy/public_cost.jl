##### public cost accounting #####
#
# Expected public cost is discounted with the government's cost of funds: the real risk-free rate of the decision
# year plus `finance.public_premium` (default 0), without the project's risk premium.
# Values are reported at the decision date τ (like the project NPV) or in base-year money.

"Real discount rate for public cost of an investment decided in year `τ`."
public_discount_rate(p::Params, τ::Integer) = p.series.real_riskfree[τ] + p.finance.public_premium

"Present value at the decision date τ of a public-cost vector over the project timeline (first year undiscounted)."
function public_cost_pv(p::Params, τ::Integer, cost::AbstractVector{<:Real})
    r = public_discount_rate(p, τ)
    return sum(cost[k] / (1 + r)^(k - 1) for k in eachindex(cost))
end

"Convert a public-cost present value at τ into base-year money."
public_cost_base_year(p::Params, τ::Integer, pv_τ::Real) = pv_τ / (1 + public_discount_rate(p, τ))^(τ - p.base_year)
