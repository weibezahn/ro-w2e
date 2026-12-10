# Catalogue for the model guide, generated from the code and the parameter files.
# Run (repository root):  julia --project=. scripts/41_methodology_catalog.jl
# Output: model-guide/inputs.csv and model-guide/components.csv
using WtECCSTiming, InteractiveUtils, TOML, CSV, DataFrames, Printf

root = dirname(@__DIR__)
processed = joinpath(root, "data", "processed")

# ---- inputs -------------------------------------------------------------------------------------------------------------------------
fmtnum(x::Integer) = string(x)
fmtnum(x::Real) = x == round(x) && abs(x) < 1e12 ? string(Int(x)) : abs(x) >= 1000 ? @sprintf("%.0f", x) : @sprintf("%.5g", x)
function summary_of(entry)
    if haskey(entry, "value")
        v = entry["value"]
        return v isa Real ? fmtnum(v) : string(v)
    end
    haskey(entry, "file") || return ""
    df = CSV.read(joinpath(processed, entry["file"]), DataFrame)
    pick(y) = (i = findfirst(==(y), df.year); i === nothing ? missing : df.value[i])
    parts = ["$(df.year[1]): $(fmtnum(df.value[1]))"]
    for y in (2030, 2035)
        df.year[1] < y < df.year[end] && !ismissing(pick(y)) && push!(parts, "$y: $(fmtnum(pick(y)))")
    end
    push!(parts, "$(df.year[end]): $(fmtnum(df.value[end]))")
    return join(parts, " | ")
end
function entries(path)
    t = TOML.parse(lstrip(==('\ufeff'), read(path, String)))
    out = Dict{String,Any}()
    for (g, tbl) in t
        g == "meta" && continue
        for (n, e) in tbl
            out["$g.$n"] = e
        end
    end
    return out
end
base = entries(base_params_path())
status(e) = haskey(e, "basis") ? e["basis"] : get(e, "retrieved", "") == "n/a" ? "assumption" : "source"
order = ["plant", "costs", "finance", "markets", "processes", "removal", "numerics", "series"]
inputs = DataFrame(); mkpath(joinpath(root, "model-guide"))
for k in sort(collect(keys(base)); by = k -> (something(findfirst(==(first(split(k, "."))), order), 99), k))
    e = base[k]
    push!(inputs, (group = first(split(k, ".")), name = last(split(k, ".")), unit = get(e, "unit", ""),
                   base_value = summary_of(e),
                   price_base_year = string(get(e, "price_base_year", "")), source = get(e, "source", ""),
                   retrieved = get(e, "retrieved", ""), status = status(e), note = get(e, "note", "")))
end
CSV.write(joinpath(root, "model-guide", "inputs.csv"), inputs)

# ---- components defined in the code ---------------------------------------------------------------------------------------------------
doctext(S) = (d = Core.eval(WtECCSTiming, :(Base.Docs.@doc $(nameof(S)))); d isa Base.Docs.DocStr ? string(d.text[1]) : string(d))
comp = DataFrame()
for (kind, T) in (("policy instrument", PolicyInstrument), ("removal rule", RemovalRule), ("stacking rule", StackingRule))
    for S in sort(subtypes(T); by = nameof)
        txt = doctext(S)
        lines = split(txt, "\n")
        hassig = startswith(first(lines), "    ")
        sig = hassig ? strip(first(lines)) : ""
        body = strip(join(hassig ? lines[2:end] : lines, " "))
        ch = (m = match(r"Channel: ([^.]*)\.", body)) === nothing ? "" : m.captures[1]
        push!(comp, (kind = kind, name = string(nameof(S)), fields = join(["$f::$(fieldtype(S, f))" for f in fieldnames(S)], ", "),
                     signature = sig, channel = ch, doc = replace(body, r"\s+" => " ")))
    end
end
CSV.write(joinpath(root, "model-guide", "components.csv"), comp)
println("inputs: ", nrow(inputs), " (", join(["$s $(count(==(s), inputs.status))" for s in unique(inputs.status)], ", "), "); components: ", nrow(comp))
