##### costs: CAPEX (with learning) and unit OPEX #####
#
# Learning reduces CAPEX and unit OPEX with the investment year: factor (1 - rate)^(τ - base_year).
# Capture O&M (opex_capture) is a fixed annual amount without learning.

"Learning factor applied to a cost for an investment decided in year `τ`."
learning_factor(rate::Real, p::Params, τ::Integer) = (1 - rate)^(τ - p.base_year)

"Total CAPEX (capture + transport terminal + heat pump, incl. contingency and learning) for an investment in year `τ` [real EUR]."
capex_total(p::Params, τ::Integer) =
    (p.costs.capex_capture + p.costs.capex_transport + p.costs.capex_heatpump) * (1 + p.costs.contingency) *
    learning_factor(p.costs.learning_capex, p, τ)

"CAPEX paid in each of the `buildtime` construction years τ, τ+1, ..., τ+L-1 (equal phasing) [real EUR]."
capex_schedule(p::Params, τ::Integer) = fill(capex_total(p, τ) / p.plant.buildtime, p.plant.buildtime)

"Transport OPEX per tonne CO2 for an investment in year `τ` [real EUR/tCO2]."
opex_transport_unit(p::Params, τ::Integer) = p.costs.opex_transport * learning_factor(p.costs.learning_opex, p, τ)

"Storage OPEX per tonne CO2 for an investment in year `τ` [real EUR/tCO2]."
opex_storage_unit(p::Params, τ::Integer) = p.costs.opex_storage * learning_factor(p.costs.learning_opex, p, τ)
