# Illustration data for the model guide on the base parameter set.
# Run (repository root):  julia --threads auto --project=. scripts/40_methodology_data.jl
# Input:  data/params/base.toml.  Output: model-guide/*.csv and params.csv
using WtECCSTiming, StableRNGs, DataFrames, Statistics

p = load_params()
model = process_model(p)
nf = nfactors(model)
dates = collect(p.first_year .+ (0:p.numerics.ndates - 1))
ix = (ets = 1, ne = 2, el = 3)

# 1. sample paths of the three prices (+ mean path and 10/90% quantiles over many paths)
rng = StableRNG(11)
Z = draw_shocks(rng, 4000, p.numerics.ndates - 1, nf)
X = simulate_prices(model, simulate_deviations(model, Z), p.first_year)
paths = DataFrame()
for (i, name) in enumerate(("ets", "ne", "el")), (k, y) in enumerate(dates)
    v = X[:, k, i]
    push!(paths, (factor = name, year = y, mean_path = model.factors[i].meanpath[y], q10 = quantile(v, 0.1), q90 = quantile(v, 0.9),
                  (Symbol("path", j) => v[j] for j in 1:12)...))
end

# 2. static NPV of investing in a given year against the removal price (ETS, electricity on their mean paths)
npv_curve = DataFrame()
for τ in (dates[1], dates[5], dates[end]), price in 40:10:400
    pv = project_value(p, τ, float(price))
    push!(npv_curve, (decision_year = τ, ne_price = price, npv_base_year = npv_base_year(p, τ, pv.npv)))
end

# 3. LSMC step at one date: realised continuation value vs state, fitted continuation curve, exercise value curve
k0 = 9
rng2 = StableRNG(5)
Zt = draw_shocks(rng2, 20_000, p.numerics.ndates - 1, nf)
Y = simulate_deviations(model, Zt)
ev = project_exercise_value(p, model, dates)
function backward(ev, Y, k0, degree)
    K = size(Y, 2)
    V = max.(ev(K, Y[:, K, :]), 0.0)
    out = nothing
    for k in (K - 1):-1:k0
        Xk = Y[:, k, :]; ex = ev(k, Xk); itm = findall(>(0), ex)
        F = exp.(Xk[itm, :]); b = WtECCSTiming.fit_basis(F, degree); A = WtECCSTiming.evaluate_basis(b, F); β = A \ V[itm]
        k == k0 && (out = (itm = itm, ex = ex, V = copy(V), b = b, β = β))
        idx = itm[ex[itm] .> A * β]; V[idx] .= ex[idx]
    end
    out
end
bw = backward(ev, Y, k0, p.numerics.basis_degree)
τ0 = dates[k0]; mne = model.factors[ix.ne].meanpath[τ0]; vne = condvar(model.factors[ix.ne].dev, τ0 - model.t0)
price_of(y) = mne * exp(y - vne / 2)
sel = bw.itm[1:min(250, length(bw.itm))]
scatter = DataFrame(ne_price = [price_of(Y[i, k0, ix.ne]) for i in sel], realised_future_value = bw.V[sel], exercise_value = bw.ex[sel])
ygrid = range(-0.7, 0.9; length = 80)
curve = DataFrame()
for y in ygrid
    st = reshape([0.0, y, 0.0], 1, 3)
    cont = WtECCSTiming.evaluate_basis(bw.b, exp.(st)) * bw.β
    push!(curve, (ne_price = price_of(y), continuation = only(cont), exercise_value = only(ev(k0, st))))
end

# 4. parameters shown on the page
params = DataFrame(
    key = ["first_year", "ndates", "buildtime", "lifetime", "riskfree_first", "risk_premium", "discount_first", "ets_sigma", "ne_sigma", "el_sigma",
           "corr_ets_ne", "corr_ets_el", "corr_el_ne", "ne_price_initial", "tax_rate", "paths_train", "paths_eval", "basis_degree", "base_year"],
    value = Float64[p.first_year, p.numerics.ndates, p.plant.buildtime, p.plant.lifetime, p.series.real_riskfree[p.first_year], p.finance.risk_premium,
                    discount_rate(p, p.first_year), p.processes.ets_sigma, p.processes.ne_sigma, p.processes.el_sigma, p.processes.corr_ets_ne,
                    p.processes.corr_ets_el, p.processes.corr_el_ne, p.markets.ne_price_initial, p.finance.tax_rate, p.numerics.n_paths_train,
                    p.numerics.n_paths_eval, p.numerics.basis_degree, p.base_year])
write_results(joinpath(dirname(@__DIR__), "model-guide"),
              Dict("paths" => paths, "npv_curve" => npv_curve, "lsmc_scatter" => scatter, "lsmc_curve" => curve, "params" => params);
              extra = Dict("script" => "40_methodology_data.jl", "note" => "illustration data for the model guide, base parameter set"))
println("ok; lsmc date $τ0, itm paths $(length(bw.itm))")
