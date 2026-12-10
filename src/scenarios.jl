##### scenarios: policy designs read from TOML files #####
#
# A scenario file holds one or more `[[scenario]]` tables. Each describes a design (removal rule, stacking rule,
# participation, policy instruments) and nothing about the parameters or the valuation method, so the same file can
# be run on any parameter set.
#
#   [[scenario]]
#   label = "grant 30%, window 2026-28"          # unique within the file
#   channel = "window"                            # optional tag carried into the result tables
#   participation = "mandatory"                   # optional: mandatory (default) | voluntary
#   removal  = { type = "OfftakeSpot", share = 0.5, years = 10, premium = 0.1 }     # optional, default PriceLock
#   stacking = { type = "Clawback", share = 0.9 }                                    # optional, default FullStacking
#   [[scenario.policy]]
#   type = "SupportWindow"; t_open = 2026; t_close = 2028; award_probability = 1.0
#   inner = { type = "CapexGrant", share = 0.3 }
#
# Field names are the keyword names of the constructors (see the docstrings); `reference` and `tonnes` are written as
# strings ("ets", "biogenic"). A table without `type` or with an unknown type or field is an error (`ParamError`).

const REMOVAL_TYPES = Dict("PriceLock" => PriceLock, "OfftakeSpot" => OfftakeSpot)
const STACKING_TYPES = Dict("FullStacking" => FullStacking, "Exclusion" => Exclusion, "Clawback" => Clawback,
                            "ProportionalAttribution" => ProportionalAttribution)
const INSTRUMENT_TYPES = Dict("CapexGrant" => CapexGrant, "FixedPremium" => FixedPremium, "CCfD" => CCfD,
                              "PriceFloor" => PriceFloor, "TSCostReduction" => TSCostReduction)
const SYMBOL_FIELDS = (:reference, :tonnes)

"""
    Scenario

A policy design: label, optional channel tag, removal rule, stacking rule, participation mode and policy instruments.
`design(s)` gives the keyword arguments of `run_scenario`.
"""
struct Scenario
    label::String
    channel::String
    removal::RemovalRule
    stacking::StackingRule
    participation::Symbol
    policy::Vector{PolicyInstrument}
end
Scenario(label::AbstractString; channel::AbstractString = "", removal::RemovalRule = PriceLock(),
         stacking::StackingRule = FullStacking(), participation::Symbol = :mandatory,
         policy::AbstractVector{<:PolicyInstrument} = PolicyInstrument[]) =
    Scenario(String(label), String(channel), removal, stacking, participation, collect(PolicyInstrument, policy))

"Keyword arguments `(removal, stacking, participation, policy)` of `run_scenario` for the scenario."
design(s::Scenario) = (; removal = s.removal, stacking = s.stacking, participation = s.participation, policy = s.policy)

function _construct(kind::AbstractString, types::AbstractDict, d, where_::AbstractString)
    d isa AbstractDict || throw(ParamError("$where_: expected a table with a `type`"))
    haskey(d, "type") || throw(ParamError("$where_: missing `type` (one of $(join(sort(collect(keys(types))), ", ")))"))
    name = d["type"]
    haskey(types, name) || throw(ParamError("$where_: unknown $kind type '$name' (known: $(join(sort(collect(keys(types))), ", ")))"))
    T = types[name]
    kw = Pair{Symbol,Any}[]
    for (k, v) in d
        k == "type" && continue
        key = Symbol(k)
        push!(kw, key => (key in SYMBOL_FIELDS && v isa AbstractString ? Symbol(v) : v))
    end
    try
        return T(; kw...)
    catch e
        e isa UndefKeywordError && throw(ParamError("$where_: $name needs the field `$(e.var)`"))
e isa MethodError && throw(ParamError("$where_: $name does not accept the fields $(join(sort(string.(first.(kw))), ", ")) " *
                                              "(unknown or missing field)"))
        e isa ArgumentError && throw(ParamError("$where_: $name: $(e.msg)"))
        rethrow()
    end
end

function _instrument(d, where_::AbstractString)
    d isa AbstractDict && get(d, "type", nothing) == "SupportWindow" || return _construct("instrument", INSTRUMENT_TYPES, d, where_)
    for f in ("inner", "t_open", "t_close")
        haskey(d, f) || throw(ParamError("$where_: SupportWindow needs `$f`"))
    end
    extra = setdiff(keys(d), ("type", "inner", "t_open", "t_close", "award_probability"))
    isempty(extra) || throw(ParamError("$where_: SupportWindow does not accept the fields $(join(sort(collect(extra)), ", "))"))
    inner = _instrument(d["inner"], where_ * " inner")
    inner isa SupportWindow && throw(ParamError("$where_: SupportWindow cannot wrap a SupportWindow"))
    try
        return SupportWindow(inner, d["t_open"], d["t_close"]; award_probability = get(d, "award_probability", 1.0))
    catch e
        e isa ArgumentError && throw(ParamError("$where_: SupportWindow: $(e.msg)"))
        rethrow()
    end
end

"""
    parse_scenario(d::AbstractDict) -> Scenario

Build a scenario from a parsed TOML table (see the file header of `scenarios.jl`).
"""
function parse_scenario(d::AbstractDict)
    haskey(d, "label") && d["label"] isa AbstractString && !isempty(d["label"]) ||
        throw(ParamError("scenario: missing `label`"))
    label = d["label"]
    where_ = "scenario '$label'"
    known = ("label", "channel", "participation", "removal", "stacking", "policy")
    unknown = setdiff(keys(d), known)
    isempty(unknown) || throw(ParamError("$where_: unknown field(s) $(join(sort(collect(unknown)), ", ")) (known: $(join(known, ", ")))"))
    part = Symbol(get(d, "participation", "mandatory"))
    part in PARTICIPATION_MODES || throw(ParamError("$where_: participation must be one of $PARTICIPATION_MODES, got '$part'"))
    removal = haskey(d, "removal") ? _construct("removal rule", REMOVAL_TYPES, d["removal"], where_ * " removal") : PriceLock()
    stacking = haskey(d, "stacking") ? _construct("stacking rule", STACKING_TYPES, d["stacking"], where_ * " stacking") : FullStacking()
    pol = get(d, "policy", Any[])
    pol isa AbstractVector || throw(ParamError("$where_: `policy` must be an array of tables ([[scenario.policy]])"))
    policy = PolicyInstrument[_instrument(x, "$where_ policy[$i]") for (i, x) in enumerate(pol)]
    return Scenario(label, String(get(d, "channel", "")), removal, stacking, part, policy)
end

"""
    load_scenarios(path) -> Vector{Scenario}

Read all `[[scenario]]` tables of a TOML file. Labels must be unique.
"""
function load_scenarios(path::AbstractString)
    isfile(path) || throw(ParamError("scenario file not found: $path"))
    d = TOML.parsefile(path)
    haskey(d, "scenario") && d["scenario"] isa AbstractVector || throw(ParamError("$path: no [[scenario]] tables"))
    out = [parse_scenario(x) for x in d["scenario"]]
    labels = [s.label for s in out]
    length(unique(labels)) == length(labels) || throw(ParamError("$path: scenario labels are not unique"))
    return out
end

"Directory of the scenario files shipped with the package."
scenarios_dir() = joinpath(pkgdir(@__MODULE__), "data", "params", "scenarios")

"""
    run_scenario(p, model, Z_train, Z_eval, s::Scenario; kwargs...) -> RunSummary

`run_scenario` for a scenario read from a file; the label is the scenario's label. `kwargs` (`degree`, `ndates`,
`horizons`) are passed on.
"""
run_scenario(p::Params, model::ProcessModel, Z_train::AbstractArray{<:Real,3}, Z_eval::AbstractArray{<:Real,3}, s::Scenario;
             kwargs...) = run_scenario(p, model, Z_train, Z_eval; label = s.label, design(s)..., kwargs...)
