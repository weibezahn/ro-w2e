# Plant archetypes for the generalisation analysis (size, structure, ETS status, transport route); used by scripts/27_archetypes.jl.
using CSV, DataFrames, Statistics, TOML, WtECCSTiming
include(joinpath(@__DIR__, "lib_experiments.jl"))      # capture energy constants

const ARCH_ROOT = dirname(@__DIR__)
const ARC_NAME = "Amager Ressourcecenter"
const GJ_PER_TONNE = 11.0           # conversion of capacity to energy, Danish Energy Agency monitoring report 2025 on incineration capacity
const ETS_THRESHOLD_MW = 20.0       # Danish quota act: total nominal fuel input above 20 MW (annex of the Danish Climate Ministry's projection of 2024)
calibration(name) = TOML.parsefile(joinpath(ARCH_ROOT, "data", "params", "calibration", name))
const FREE_EL = 1.0e6               # helper for the plant outside the ETS: free allowances equal to the fossil tonnes captured

"""
Electricity lost per MWh of heat taken from a condensing steam turbine: mean of the Cv coefficients (50 C / 100 C, 2020 column) of the three
extraction plants in the DEA datasheets for electricity and district heating (coal CHP, wood chips extraction plant, gas turbine combined cycle with
steam extraction), computed by scripts/19_process_archetype_inputs.jl. The Cv values refer to district heating extraction at 100 C; the capture plant takes steam at
130 to 150 C, so the loss is somewhat higher and this value is a lower bound.
"""
power_loss_per_heat() = calibration("archetype_inputs.toml")["power_loss_per_heat"]
const POWER_LOSS_PER_HEAT = power_loss_per_heat()

"""
European plant sizes from the country figures of the CEWEP map 2023 (data/processed/waste_plants_europe_2023.csv, plants and residual waste treated per country):
the plant-weighted quartiles of the national mean plant sizes, put on the basis of approved capacity with the ratio of the Danish register (4.01 Mt)
to the Danish waste treated in the CEWEP figures (3.48 Mt). Country means hide the spread within a country, so these quartiles are narrower than
the true distribution of plants.
"""
function european_sizes()
    d = CSV.read(joinpath(ARCH_ROOT, "data", "processed", "waste_plants_europe_2023.csv"), DataFrame)
    d.mean_t = d.residual_waste_mt .* 1e6 ./ d.plants
    sort!(d, :mean_t)
    cum = cumsum(d.plants)
    q(x) = d.mean_t[findfirst(>=(x * sum(d.plants)), cum)]
    basis = sum(danish_plants().approved_t) / (only(d.residual_waste_mt[d.country .== "Denmark"]) * 1e6)
    nl = only(d.mean_t[d.country .== "Netherlands"]) * basis
    return (; q25 = q(0.25) * basis, q50 = q(0.5) * basis, q75 = q(0.75) * basis, nl, basis, mean_t = sum(d.residual_waste_mt) * 1e6 / sum(d.plants) * basis)
end

"The 23 Danish plants of the 2020 register: approved capacity, technical capacity (t/h), fuel input (MW at 11 GJ/t) and ETS status by the 20 MW rule."
function danish_plants()
    d = CSV.read(joinpath(ARCH_ROOT, "data", "processed", "waste_plants_dk_2020.csv"), DataFrame)
    g = combine(groupby(d, :plant), :approved_capacity_plant_t_per_yr => first => :approved_t, :technical_capacity_t_per_h => sum => :tph,
                :non_municipal => first => :non_municipal)
    g.fuel_mw = g.tph .* GJ_PER_TONNE ./ 3.6
    g.in_ets = g.fuel_mw .> ETS_THRESHOLD_MW
    return sort!(g, :approved_t)
end

"Size exponent of the total investment cost fitted to the two DEA datasheet sizes (mean over the five year columns) and the five values."
function dea_size_exponent()
    a = calibration("archetype_inputs.toml")
    return a["size_exponent"], a["size_exponent_by_year_column"]
end


"""
    archetype_params(p0, a) -> Params

Parameter set of the archetype `a` (a NamedTuple with `waste_t`, `ref_t`, `structure`, `in_ets`, `route`, `fossil_delta`, `alpha`): waste volume and reference
volume in t/yr, structure :chp, :heat or :power, ETS status, route :base, :low or :high, shift of the fossil share, size exponent. `p0` is the base parameter set (ARC).
"""
function archetype_params(p0::Params, a)
    f = a.waste_t / a.ref_t
    pl, co, mk = p0.plant, p0.costs, p0.markets
    tot = (pl.capacity_el + pl.capacity_th) * f                      # energy output scales with the waste
    elsh = pl.capacity_el / (pl.capacity_el + pl.capacity_th)
    cap_el, cap_th = tot * elsh, tot * (1 - elsh)
    loss_el, loss_th, hp_capex, hp_opex = pl.loss_el * f, pl.loss_th * f, co.capex_heatpump * f, co.opex_heatpump * f
    if a.structure === :heat
        cap_el, cap_th = 1e-6, tot - 1e-6
    elseif a.structure === :power
        cap_el, cap_th = tot - 1e-6, 1e-6
        loss_el, loss_th, hp_capex, hp_opex = (CAPTURE_EL_MW + POWER_LOSS_PER_HEAT * CAPTURE_HEAT_MW) * f, 0.0, 0.0, 0.0
    else
        a.structure === :chp || throw(ArgumentError("structure must be :chp, :heat or :power"))
    end
    free = a.structure === :power ? 0.0 : mk.free_allowances_2025 * cap_th / pl.capacity_th     # free allocation follows the heat deliveries
    sc = f^a.alpha
    co = with(co; capex_capture = co.capex_capture * sc, capex_transport = co.capex_transport * sc, opex_capture = co.opex_capture * sc,
              capex_heatpump = hp_capex, opex_heatpump = hp_opex)
    if a.route === :low
        ship, dea = calibration("ship_transport.toml"), calibration("dea_costs.toml")
        co = with(co; opex_transport = co.opex_transport * ship["havnsoe_pipeline_eur_per_t_2020"] / ship["baseline_eur_per_t_2020"],
                  opex_storage = co.opex_storage * dea["storage_onshore_3mta"] / dea["opex_storage"])
    elseif a.route === :high
        co = with(co; opex_transport = 300 / mk.fx_dkk_per_eur * p0.deflator[p0.base_year] / p0.deflator[2022])
    else
        a.route === :base || throw(ArgumentError("route must be :base, :low or :high"))
    end
    ser = p0.series
    if a.fossil_delta != 0
        ser = with(ser; fossil_share = Series(p0.first_year, [clamp(WtECCSTiming.fossil_share(p0, y) + a.fossil_delta, 0.0, 1.0) for y in years(p0)]))
    end
    p = with(p0; plant = with(pl; capacity_el = cap_el, capacity_th = cap_th, loss_el, loss_th), costs = co,
             markets = with(mk; free_allowances_2025 = free), series = ser)
    if !a.in_ets
        share = Series(p.first_year, [WtECCSTiming.co2_captured(p, t).fossil / FREE_EL for t in years(p)])
        p = with(p; markets = with(p.markets; free_allowances_2025 = FREE_EL), series = with(p.series; free_allowance_share = share))
    end
    return p
end

"""
    archetype_specs(p0) -> Vector{NamedTuple}

The archetypes of the generalisation analysis: our plant, four European size classes (lower quartile, median, upper quartile, Dutch mean), and
heat only, electricity only, low and high route and outside the ETS at the size of our plant; `exponent = true` adds the size exponents 0.6 and 0.7 at the lower quartile.
"""
function archetype_specs(p0::Params; exponent = false)
    pl = danish_plants()
    ref = Float64(only(pl.approved_t[pl.plant .== ARC_NAME]))
    α, _ = dea_size_exponent()
    eu = european_sizes()
    mk(id, label, group; waste_t = ref, structure = :chp, in_ets = true, route = :base, fossil_delta = 0.0, alpha = α) =
        (; id, label, group, waste_t, ref_t = ref, structure, in_ets, route, fossil_delta, alpha)
    specs = [
        mk("A0", "reference plant (ARC, 560 kt/yr)", "reference"),
        mk("EU25", "lower-quartile European plant", "size"; waste_t = eu.q25),
        mk("EU50", "median European plant", "size"; waste_t = eu.q50),
        mk("EU75", "upper-quartile European plant", "size"; waste_t = eu.q75),
        mk("NL", "large European plant (Dutch mean)", "size"; waste_t = eu.nl),
        mk("H1", "reference plant, heat only", "heat integration"; structure = :heat),
        mk("H2", "reference plant, electricity only", "heat integration"; structure = :power),
        mk("R1", "reference plant, low transport and storage cost", "route"; route = :low),
        mk("R2", "reference plant, high transport cost", "route"; route = :high),
        mk("E1", "reference plant outside the ETS", "ETS"; in_ets = false),
    ]
    exponent && append!(specs, [mk("X1", "lower-quartile European plant, size exponent 0.6", "size exponent"; waste_t = eu.q25, alpha = 0.6),
                                mk("X2", "lower-quartile European plant, size exponent 0.7", "size exponent"; waste_t = eu.q25, alpha = 0.7)])
    return specs
end
