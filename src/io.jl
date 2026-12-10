##### loading and validating parameter files #####
#
# TOML entry:   [group.key]   value, unit, source, retrieved, note (+ price_base_year if monetary)
# Series entry: [series.key]  file (CSV year,value), unit, source, retrieved, note (+ price_base_year)
# Validation is strict: any missing field, unit mismatch or out-of-range value throws a ParamError.
# Monetary entries are converted to real EUR of meta.base_year with the deflator series.

using TOML

struct ParamError <: Exception
    msg::String
end
Base.showerror(io::IO, e::ParamError) = print(io, "ParamError: ", e.msg)

"Parameter set of the model (base year 2026)."
base_params_path() = joinpath(pkgdir(@__MODULE__), "data", "params", "base.toml")
default_params_path() = base_params_path()
default_processed_dir() = joinpath(pkgdir(@__MODULE__), "data", "processed")

##### specification tables: expected unit, range and monetary flag per parameter #####

spec(key, unit; lo = 0.0, hi = Inf, monetary = false, int = false) = (; key, unit, lo, hi, monetary, int)

const SCALAR_SPECS = Dict(
    :plant => [
        spec(:capacity_el, "MW_el"; lo = 1e-9),
        spec(:capacity_th, "MW_th"; lo = 1e-9),
        spec(:loss_el, "MW_el"),
        spec(:loss_th, "MW_th"),
        spec(:buildtime, "years"; lo = 1, hi = 10, int = true),
        spec(:lifetime, "years"; lo = 1, hi = 60, int = true),
        spec(:emission_factor_fossil, "tCO2/TJ"; hi = 200),
        spec(:emission_factor_biogenic, "tCO2/TJ"; hi = 200),
    ],
    :costs => [
        spec(:capex_capture, "EUR"; monetary = true),
        spec(:capex_transport, "EUR"; monetary = true),
        spec(:capex_heatpump, "EUR"; monetary = true),
        spec(:contingency, "share of CAPEX"; hi = 1),
        spec(:learning_capex, "1/year"; hi = 0.5),
        spec(:opex_capture, "EUR/year"; monetary = true),
        spec(:opex_heatpump, "EUR/year"; monetary = true),
        spec(:opex_transport, "EUR/tCO2"; monetary = true),
        spec(:opex_storage, "EUR/tCO2"; monetary = true),
        spec(:learning_opex, "1/year"; hi = 0.5),
    ],
    :finance => [
        spec(:risk_premium, "1/year"; hi = 0.5),
        spec(:tax_rate, "share"; hi = 1),
        spec(:public_premium, "1/year"; lo = -0.05, hi = 0.5),
    ],
    :markets => [
        spec(:fx_dkk_per_eur, "DKK/EUR"; lo = 1e-9, hi = 20),
        spec(:heat_price_share, "share of electricity price"; hi = 2),
        spec(:free_allowances_2025, "tCO2/year"),
        spec(:ne_price_initial, "EUR/tCO2"; monetary = true),
    ],
    :processes => [
        spec(:ets_sigma, "1/sqrt(year)"; hi = 2),
        spec(:el_sigma, "1/sqrt(year)"; hi = 2),
        spec(:ne_sigma, "1/sqrt(year)"; hi = 2),
        spec(:ets_kappa, "1/year"; hi = 20),
        spec(:el_kappa, "1/year"; hi = 20),
        spec(:ne_kappa, "1/year"; hi = 20),
        spec(:y0_ets, "log deviation"; lo = -3, hi = 3),
        spec(:y0_el, "log deviation"; lo = -3, hi = 3),
        spec(:y0_ne, "log deviation"; lo = -3, hi = 3),
        spec(:ne_drift, "1/year"; lo = -0.2, hi = 0.5),
        spec(:corr_ets_el, "correlation"; lo = -1, hi = 1),
        spec(:corr_ets_ne, "correlation"; lo = -1, hi = 1),
        spec(:corr_el_ne, "correlation"; lo = -1, hi = 1),
    ],
    :removal => [
        spec(:lock_years, "years"; hi = 50, int = true),
        spec(:lock_discount, "share of price retained"; hi = 1),
        spec(:after_contract_spot, "flag"; hi = 1, int = true),
    ],
    :numerics => [
        spec(:n_paths_train, "paths"; lo = 100, hi = 10_000_000, int = true),
        spec(:n_paths_eval, "paths"; lo = 100, hi = 10_000_000, int = true),
        spec(:seed, "seed"; lo = 0, hi = 2^62, int = true),
        spec(:basis_degree, "degree"; lo = 1, hi = 6, int = true),
        spec(:ndates, "years"; lo = 1, hi = 40, int = true),
    ],
)

const SERIES_SPECS = [
    spec(:utilization, "share"; hi = 1),
    spec(:capture_rate, "share"; hi = 1),
    spec(:fossil_share, "share of energy production"; hi = 1),
    spec(:price_ets, "EUR/tCO2"; monetary = true),
    spec(:free_allowance_share, "share of free_allowances_2025"; hi = 1),
    spec(:price_el, "EUR/MWh"; monetary = true),
    spec(:tax_co2, "EUR/tCO2"; monetary = true),
    spec(:real_riskfree, "1/year"; lo = -0.05, hi = 0.2),
]
const DEFLATOR_UNIT = "index (base year = 1)"
const META_FIELDS = ("unit", "source", "retrieved", "note")

##### helpers #####

function get_entry(toml, group::AbstractString, key::AbstractString, extra = ())
    path = "$group.$key"
    haskey(toml, group) && haskey(toml[group], key) || throw(ParamError("missing entry [$path]"))
    e = toml[group][key]
    e isa AbstractDict || throw(ParamError("[$path] must be a table"))
    for f in (META_FIELDS..., extra...)
        haskey(e, f) || throw(ParamError("[$path] is missing field '$f'"))
    end
    return e
end

function check_unit(e, sp, path)
    e["unit"] == sp.unit || throw(ParamError(
        "[$path] unit is '$(e["unit"])', expected '$(sp.unit)'"))
end

function check_range(v::Real, sp, path)
    (isfinite(v) || v == Inf) || throw(ParamError("[$path] value $v is not finite"))
    (sp.lo <= v <= sp.hi) || throw(ParamError(
        "[$path] value $v outside allowed range [$(sp.lo), $(sp.hi)]"))
end

function price_year(e, sp, path)
    sp.monetary || return nothing
    haskey(e, "price_base_year") || throw(ParamError(
        "[$path] is monetary and needs 'price_base_year'"))
    pby = e["price_base_year"]
    pby isa Integer || throw(ParamError("[$path] price_base_year must be an integer"))
    return Int(pby)
end

"Factor converting a value quoted in prices of year `pby` into prices of `base_year`."
function price_factor(defl::Series, base_year::Int, pby::Int, path)
    (covers(defl, pby, pby) && covers(defl, base_year, base_year)) || throw(ParamError(
        "[$path] deflator does not cover years $pby and $base_year (covers $(defl.first_year):$(last_year(defl)))"))
    return defl[base_year] / defl[pby]
end

function read_series(csvpath::AbstractString, path)
    isfile(csvpath) || throw(ParamError("[$path] file not found: $csvpath"))
    df = CSV.read(csvpath, DataFrame)
    names(df) == ["year", "value"] || throw(ParamError(
        "[$path] CSV must have columns year,value (found $(names(df)))"))
    yrs = df.year
    all(diff(yrs) .== 1) || throw(ParamError("[$path] years must be contiguous and increasing"))
    all(x -> x isa Real && !ismissing(x), df.value) || throw(ParamError("[$path] non-numeric or missing values"))
    return Series(first(yrs), Float64.(df.value))
end

##### main loader #####

"""
    load_params(path = default_params_path(); processed_dir = default_processed_dir()) -> Params

Read a parameter TOML (and the CSV series it references), validate it strictly, convert
monetary entries to real EUR of the base year, and return a `Params`.
"""
function load_params(path::AbstractString = default_params_path();
                     processed_dir::AbstractString = default_processed_dir())
    toml = TOML.parse(lstrip(==('﻿'), read(path, String)))      # tolerate a UTF-8 byte-order mark (added by some Windows editors)
    meta = get(toml, "meta", nothing)
    meta === nothing && throw(ParamError("missing [meta] table"))
    for f in ("name", "base_year", "first_year", "last_year", "deflator")
        haskey(meta, f) || throw(ParamError("[meta] is missing '$f'"))
    end
    base_year, y0, y1 = Int(meta["base_year"]), Int(meta["first_year"]), Int(meta["last_year"])
    y0 <= y1 || throw(ParamError("[meta] first_year > last_year"))
    y0 <= base_year <= y1 || throw(ParamError("[meta] base_year must lie within first_year:last_year"))

    rows = NamedTuple[]   # metadata table rows

    # ---- deflator ----
    dkey = string(meta["deflator"])
    de = get_entry(toml, "series", dkey, ("file",))
    de["unit"] == DEFLATOR_UNIT || throw(ParamError("[series.$dkey] unit must be '$DEFLATOR_UNIT'"))
    defl = read_series(joinpath(processed_dir, de["file"]), "series.$dkey")
    all(>(0), defl.values) || throw(ParamError("[series.$dkey] deflator must be positive"))
    push!(rows, (parameter = "series.$dkey", kind = "series", unit = de["unit"], price_base_year = missing,
                 converted = false, source = de["source"], retrieved = de["retrieved"], note = de["note"]))

    # ---- scalar groups ----
    groups = Dict{Symbol,Any}()
    for (group, specs) in SCALAR_SPECS
        vals = Pair{Symbol,Any}[]
        if group == :plant
            e = get_entry(toml, "plant", "name")
            e["value"] isa AbstractString || throw(ParamError("[plant.name] must be a string"))
            push!(vals, :name => String(e["value"]))
        end
        for sp in specs
            path_ = "$group.$(sp.key)"
            e = get_entry(toml, string(group), string(sp.key), ("value",))
            check_unit(e, sp, path_)
            v = e["value"]
            v isa Real || throw(ParamError("[$path_] value must be numeric"))
            check_range(v, sp, path_)
            pby = price_year(e, sp, path_)
            if pby !== nothing
                v = v * price_factor(defl, base_year, pby, path_)
            end
            # integer-valued fields
            if sp.int
                isinteger(v) || throw(ParamError("[$path_] must be a whole number"))
                v = Int(v)
            else
                v = Float64(v)
            end
            push!(vals, sp.key => v)
            push!(rows, (parameter = path_, kind = "scalar", unit = e["unit"],
                         price_base_year = pby === nothing ? missing : pby,
                         converted = pby !== nothing, source = e["source"],
                         retrieved = e["retrieved"], note = e["note"]))
        end
        groups[group] = NamedTuple(vals)
    end

    # ---- series ----
    sers = Pair{Symbol,Series}[]
    for sp in SERIES_SPECS
        path_ = "series.$(sp.key)"
        e = get_entry(toml, "series", string(sp.key), ("file",))
        check_unit(e, sp, path_)
        s = read_series(joinpath(processed_dir, e["file"]), path_)
        covers(s, y0, y1) || throw(ParamError(
            "[$path_] covers $(s.first_year):$(last_year(s)) but model years are $y0:$y1"))
        for v in s.values
            check_range(v, sp, path_)
        end
        pby = price_year(e, sp, path_)
        if pby !== nothing
            s = scale(s, price_factor(defl, base_year, pby, path_))
        end
        push!(sers, sp.key => s)
        push!(rows, (parameter = path_, kind = "series", unit = e["unit"],
                     price_base_year = pby === nothing ? missing : pby,
                     converted = pby !== nothing, source = e["source"],
                     retrieved = e["retrieved"], note = e["note"]))
    end

    plant = PlantParams(; groups[:plant]...)
    plant.loss_el <= plant.capacity_el || throw(ParamError("[plant] loss_el exceeds capacity_el"))
    plant.loss_th <= plant.capacity_th || throw(ParamError("[plant] loss_th exceeds capacity_th"))

    processes = ProcessParams(; groups[:processes]...)
    corr = [1 processes.corr_ets_ne processes.corr_ets_el;
            processes.corr_ets_ne 1 processes.corr_el_ne;
            processes.corr_ets_el processes.corr_el_ne 1]
    isposdef(Symmetric(float.(corr))) || throw(ParamError(
        "[processes] correlation matrix (ets, ne, el) is not positive definite"))

    return Params(; name = String(meta["name"]), base_year, first_year = y0, last_year = y1,
                  plant, costs = CostParams(; groups[:costs]...), finance = FinanceParams(; groups[:finance]...),
                  markets = MarketParams(; groups[:markets]...), processes, numerics = NumericsParams(; groups[:numerics]...),
                  removal = RemovalParams(; groups[:removal]...),
                  series = SeriesSet(; sers...), deflator = defl, metadata = DataFrame(rows))
end
