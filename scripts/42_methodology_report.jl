# Render the model guide.
# Run (repository root, after scripts 20, 21, 22, 23 and 26):  julia --project=. scripts/42_methodology_report.jl
# Output: model-guide/model-guide.html
using CSV, DataFrames, TOML

root = dirname(@__DIR__)
jstr(s) = "\"" * replace(string(s), "\\" => "\\\\", "\"" => "\\\"", "\n" => "\n", "\r" => "", "\t" => " ", "<" => "\u003c") * "\""
jval(::Missing) = "null"
jval(x::Bool) = x ? "true" : "false"
jval(x::Real) = isfinite(x) ? string(x) : "null"
jval(x) = jstr(x)
jrows(df) = "[" * join(("{" * join((string(jstr(n), ":", jval(r[n])) for n in names(df)), ",") * "}" for r in eachrow(df)), ",") * "]"

readtbl(dir, t) = CSV.read(joinpath(root, dir == "model-guide" ? "model-guide" : joinpath("results", dir), t * ".csv"), DataFrame)
tables = Dict(
    "paths" => readtbl("model-guide", "paths"), "npv_curve" => readtbl("model-guide", "npv_curve"),
    "lsmc_scatter" => readtbl("model-guide", "lsmc_scatter"), "lsmc_curve" => readtbl("model-guide", "lsmc_curve"),
    "params" => readtbl("model-guide", "params"))
ch_dir = joinpath("experiments", "channels")   # baseline and instrument scenarios, constant-rate method
mi = readtbl(ch_dir, "metrics"); mi = mi[mi.method .== "constant-rate", :]
tables["metrics"] = mi[:, [:scenario, :channel, :static_npv_eur, :option_value_eur, :value_of_waiting_eur, :p_invest_total, :p_invest_by_2030,
                           :expected_year_censored, :public_cost_eur, :acceleration_years, :cost_per_year_acceleration_eur]]
nb = readtbl("baseline", "npv_breakdown"); tables["npv_breakdown"] = nb[(nb.scenario .== "price_lock") .& (nb.decision_year .== minimum(nb.decision_year)), :]
db = readtbl(ch_dir, "distribution"); tables["distribution"] = db[(db.method .== "constant-rate") .& (db.scenario .== "baseline") .& .!ismissing.(db.year), [:year, :p_exercise, :p_cumulative]]
rn_dir = joinpath(root, "results", "risk_neutral")
isfile(joinpath(rn_dir, "comparison.csv")) && (tables["rn_calibration"] = readtbl("risk_neutral", "calibration"); tables["rn_comparison"] = readtbl("risk_neutral", "comparison"))
ec_dir = joinpath(root, "results", "experiments", "equal_cost")        # equal public cost basis
if isfile(joinpath(ec_dir, "metrics.csv"))
    em = CSV.read(joinpath(ec_dir, "matched.csv"), DataFrame); xm = CSV.read(joinpath(ec_dir, "metrics.csv"), DataFrame)
    tables["ec_matched"] = em[em.matching .== "public cost", :]
    tables["ec_metrics"] = xm[xm.matching .== "public cost", [:method, :scenario, :public_cost_eur, :option_value_eur, :p_invest_total, :acceleration_years, :cost_per_year_acceleration_eur]]
end
gs_dir = joinpath(root, "results", "experiments", "gap_sized")
if isfile(joinpath(gs_dir, "metrics.csv"))
    gm = CSV.read(joinpath(gs_dir, "metrics.csv"), DataFrame)
    tables["gs_metrics"] = gm[:, [:method, :scenario, :channel, :gap_share, :scale, :public_cost_eur, :option_value_eur, :p_invest_total, :acceleration_years,
                                  :extra_stored_2035_t, :extra_stored_lifetime_t, :cost_per_extra_tonne_eur, :gap_eur]]
    tables["gs_baseline"] = CSV.read(joinpath(gs_dir, "baseline.csv"), DataFrame)
end
# robustness variants: NPV, probability of investing and the acceleration of three designs, per valuation method (script 25)
rb_dir = joinpath(root, "results", "experiments", "robustness")
if isfile(joinpath(rb_dir, "metrics.csv"))
    rbm = CSV.read(joinpath(rb_dir, "metrics.csv"), DataFrame)
    DESIGNS = ["grant 20%", "mean-preserving ETS contract", "grant 30%, open 3 years"]
    rbrows = DataFrame(method = String[], group = String[], variant = String[], npv_eur = Float64[], p_invest = Float64[],
                       acc_grant = Union{Missing,Float64}[], acc_ets = Union{Missing,Float64}[], acc_window = Union{Missing,Float64}[])
    for meth in unique(rbm.method), v in unique(rbm.variant[rbm.method .== meth])
        s = rbm[(rbm.method .== meth) .& (rbm.variant .== v), :]
        b = s[s.is_baseline, :]; isempty(b) && continue
        acc(d) = (r = s[(.!s.is_baseline) .& (s.scenario .== d), :]; isempty(r) ? missing : r.acceleration_years[1])
        push!(rbrows, (meth, b.group[1], v, b.static_npv_eur[1], b.p_invest_total[1], acc(DESIGNS[1]), acc(DESIGNS[2]), acc(DESIGNS[3])))
    end
    tables["robustness"] = rbrows
end
tables["inputs"] = readtbl("model-guide", "inputs")
tables["components"] = readtbl("model-guide", "components")
prov = TOML.parsefile(joinpath(root, "model-guide", "provenance.toml"))
data = "{" * join([string(jstr(k), ":", jrows(v)) for (k, v) in sort(collect(tables); by = first)], ",") *
       ",\"provenance\":{\"created\":" * jstr(prov["created"]) * ",\"params_hash\":" * jstr(prov["params_hash"]) * "}}"

html = Base.read(joinpath(@__DIR__, "methodology_template.html"), String)
occursin("/*__DATA__*/null", html) || error("template placeholder not found")
out = joinpath(root, "model-guide", "model-guide.html")
write(out, replace(html, "/*__DATA__*/null" => data))
println("written ", out, " (", round(filesize(out) / 1024; digits = 0), " KB)")
