##### physical plant model #####
#
# Deterministic functions of calendar year t, reading the parameters in `Params`.
# Only the biogenic part of captured CO2 can generate certified removal units; the fossil part
# generates ETS and CO2-tax cost avoidance.

const HOURS_PER_YEAR = 8760.0   # [h/year]
const TJ_PER_MWH = 0.0036       # [TJ/MWh]

"Utilisation factor of the plant in year `t` [share]."
utilisation(p::Params, t::Integer) = p.series.utilization[t]

"CO2 capture rate in year `t` [share]."
capture_rate(p::Params, t::Integer) = p.series.capture_rate[t]

"Share of fossil energy in the plant's energy production in year `t`."
fossil_share(p::Params, t::Integer) = p.series.fossil_share[t]

"Electricity production [MWh_el]."
production_el(p::Params, t::Integer) = p.plant.capacity_el * HOURS_PER_YEAR * utilisation(p, t)

"Heat production [MWh_th]."
production_th(p::Params, t::Integer) = p.plant.capacity_th * HOURS_PER_YEAR * utilisation(p, t)

"Total energy output (electricity + heat) [TJ]."
energy_output(p::Params, t::Integer) = (production_el(p, t) + production_th(p, t)) * TJ_PER_MWH

"CO2 emitted without capture as `(biogenic, fossil, total)` [tCO2]."
function co2_emitted(p::Params, t::Integer)
    e = energy_output(p, t)
    fs = fossil_share(p, t)
    fossil = e * fs * p.plant.emission_factor_fossil
    biogenic = e * (1 - fs) * p.plant.emission_factor_biogenic
    return (; biogenic, fossil, total = biogenic + fossil)
end

"CO2 captured as `(biogenic, fossil, total)` [tCO2]."
function co2_captured(p::Params, t::Integer)
    em = co2_emitted(p, t)
    c = capture_rate(p, t)
    return (biogenic = em.biogenic * c, fossil = em.fossil * c, total = em.total * c)
end

"Energy lost to the capture plant as `(electricity, heat)` [MWh]."
function energy_penalty(p::Params, t::Integer)
    u = utilisation(p, t) * HOURS_PER_YEAR
    return (electricity = p.plant.loss_el * u, heat = p.plant.loss_th * u)
end
