# Figures of the paper. Included by 30_export_paper.jl.
# Input:  paper/data/*.csv.  Output: paper/figs/fig_*.tex, style in paper/figs/style.tex
println("figures")

# nan-aware CSV writer: pgfplots reads `nan` as an unbounded coordinate and skips the point
const UNREAD_CSV = Set(["fig_arch_cost.csv", "fig_equal_cost.csv", "fig_gap_cost.csv", "fig_instrument_12.csv", "fig_robustness_npv.csv", "fig_stacking.csv"])   # the figure carries its own coordinates: no file is needed
function write_data(name, df)
    name in UNREAD_CSV && return "data/" * name
    open(joinpath(PAPER, "data", name), "w") do io
        println(io, join(names(df), ","))
        for r in eachrow(df)
            println(io, join((x isa Real ? (isfinite(x) ? string(x) : "nan") : (ismissing(x) ? "nan" : string(x)) for x in r), ","))
        end
    end
    return "data/" * name
end

write_tex("figs/style.tex", [
    "\\pgfplotsset{compat=1.17}",
    "% requires \\usepackage{sansmath} in the preamble (main.tex)",
    "% CBS palette: the colours of every figure and table of the paper",
    "\\xdefinecolor{cbs-blue}{RGB}{73,103,170}        % primary; constant-rate valuation, first series",
    "\\xdefinecolor{cbs-middle-blue}{RGB}{103,147,214} % secondary; sample paths, fourth series",
    "\\xdefinecolor{cbs-red}{RGB}{230,106,87}          % secondary; calibrated risk-neutral valuation, second series",
    "\\xdefinecolor{cbs-green}{RGB}{80,160,146}        % secondary; third series",
    "\\xdefinecolor{cbs-dark-blue}{RGB}{36,46,112}     % secondary; fifth series",
    "\\xdefinecolor{cbs-chestnut}{RGB}{107,28,38}      % secondary; sixth series",
    "\\xdefinecolor{cbs-dark-green}{RGB}{17,71,57}     % secondary; seventh series",
    "\\xdefinecolor{cbs-light-blue}{RGB}{201,224,245}  % tertiary; grids, fills",
    "\\xdefinecolor{cbs-peach}{RGB}{240,211,197}       % tertiary; side boxes",
    "\\xdefinecolor{cbs-light-green}{RGB}{201,231,215} % tertiary; fills",
    "% all figures: sans serif only (text and mathematics), black text, no grey",
    "\\tikzset{every picture/.append style={font=\\sffamily\\small}}",
    "\\pgfkeys{/pgf/number format/assume math mode=true}   % numbers of axes in the text (sans serif) font, not the maths font",
    "\\pgfplotsset{",
    "  paper/.style={width=\\linewidth, height=0.6\\linewidth, tick label style={font=\\small, text=black}, label style={font=\\small, text=black}, title style={font=\\small\\bfseries, text=black},",
    "    axis line style={black!70}, tick style={black!70}, legend style={font=\\small, text=black, draw=none, fill=none, at={(0.02,0.98)}, anchor=north west, legend cell align=left}, grid=major, grid style={cbs-light-blue!50}, every axis plot/.append style={very thick}, unbounded coords=jump},",
    "  year/.style={xmin=2025.5, xmax=2035.5, xtick={2026,2028,2030,2032,2034}, xticklabel style={/pgf/number format/.cd, 1000 sep={}}},",
    "  cmpbars/.style={bars, y dir=reverse, bar width=0.022\\linewidth, legend style={at={(0.5,1.03)}, anchor=south}, legend columns=2},   % bar charts with the two valuations: same bar width, same pitch, first category at the top",
    "  half/.style={paper, width=0.46\\linewidth, height=0.46\\linewidth},",
    "  third/.style={paper, width=0.26\\linewidth, height=0.42\\linewidth, xtick={2026,2030,2034}},",
    "  bars/.style={paper, width=0.58\\linewidth, xbar, y tick label style={font=\\footnotesize, text=black}, xmajorgrids=true, ymajorgrids=false, ytick=data, enlarge y limits=0.06},",
    "}",
])

# ---------------------------------------------------------------------------------------------- Figure: price paths
paths = CSV.read(joinpath(ROOT, "model-guide", "paths.csv"), DataFrame)
panels = [("ets", "ETS price (EUR/t)"), ("ne", "Removal-unit price (EUR/t)"), ("el", "Electricity price (EUR/MWh)")]
lines = ["\\begin{tikzpicture}"]
for (k, (fac, title)) in enumerate(panels)
    d = paths[paths.factor .== fac, :]
    fp = write_data("fig_paths_$fac.csv", d[:, [:year, :mean_path, :q10, :q90, :path1, :path2, :path3, :path4, :path5, :path6]])
    x0 = round(0.342 * (k - 1); digits = 3)
    push!(lines, "\\begin{axis}[third, width=0.315\\linewidth, anchor=south west, at={($(x0)\\linewidth,0)}, title={$title}, xlabel={Year}, year, xtick={2026,2030,2034}]")
    for i in 1:6
        push!(lines, "\\addplot[cbs-middle-blue!45, thin] table[x=year, y=path$i, col sep=comma] {$fp};")
    end
    push!(lines, "\\addplot[cbs-blue, very thick] table[x=year, y=mean_path, col sep=comma] {$fp};")
    push!(lines, "\\addplot[cbs-blue, dashed] table[x=year, y=q10, col sep=comma] {$fp};")
    push!(lines, "\\addplot[cbs-blue, dashed] table[x=year, y=q90, col sep=comma] {$fp};")
    push!(lines, "\\end{axis}")
end
push!(lines, "\\end{tikzpicture}")
write_tex("figs/fig_paths.tex", lines)

# ------------------------------------------------------------------------- Figure: NPV of investing against the removal price
npvc = CSV.read(joinpath(ROOT, "model-guide", "npv_curve.csv"), DataFrame)
npvc.npv_m = npvc.npv_base_year ./ 1e6
fp = write_data("fig_npv_curve.csv", npvc[:, [:decision_year, :ne_price, :npv_m]])
yrs = (2026, 2030, 2035); cols = ("cbs-blue", "cbs-red", "cbs-green")
lines = ["\\begin{tikzpicture}", "\\begin{axis}[paper, xlabel={Removal-unit price (EUR/t)}, ylabel={NPV of investing, base-year money (m EUR)}, legend pos=south east, legend style={at={(0.98,0.02)}, anchor=south east}]"]
for (y, c) in zip(yrs, cols)
    push!(lines, "\\addplot[$c] table[x=ne_price, y=npv_m, col sep=comma, restrict expr to domain={\\thisrow{decision_year}}{$y:$y}] {$fp};")
    push!(lines, "\\addlegendentry{Decision year $y}")
end
push!(lines, "\\addplot[black, dashed, thin, forget plot] coordinates {($(minimum(npvc.ne_price)),0) ($(maximum(npvc.ne_price)),0)};")
push!(lines, "\\end{axis}", "\\end{tikzpicture}")
write_tex("figs/fig_npv_curve.tex", lines)

# ------------------------------------------------------------------ Figure: cumulative probability of investing (baseline, grant call)
dist = rd("experiments", "channels", "distribution.csv")
dsel = [("constant-rate", "baseline", "No support, constant-rate", "cbs-blue", "solid"), ("calibrated risk-neutral", "baseline", "No support, risk-neutral", "cbs-red", "solid"),
        ("constant-rate", "grant 30%, open 2026-2028", "30\\% grant, constant-rate", "cbs-blue", "dashed"),
        ("calibrated risk-neutral", "grant 30%, open 2026-2028", "30\\% grant, risk-neutral", "cbs-red", "dashed")]
lines = ["\\begin{tikzpicture}", "\\begin{axis}[paper, xlabel={Year}, ylabel={Probability of having invested}, year, ymin=0, ymax=0.7, legend style={at={(0.5,1.03)}, anchor=south}, legend columns=2]"]
for (k, (meth, scen, lab, c, st)) in enumerate(dsel)
    d = dist[(dist.method .== meth) .& (dist.scenario .== scen), [:year, :p_cumulative]]
    fp = write_data("fig_dist_$k.csv", d)
    push!(lines, "\\addplot[$c, $st] table[x=year, y=p_cumulative, col sep=comma] {$fp};", "\\addlegendentry{$lab}")
end
push!(lines, "\\end{axis}", "\\end{tikzpicture}")
write_tex("figs/fig_exercise_distribution.tex", lines)

# -------------------------------------------------------------------------------------- Figure: exercise boundary (baseline script 20)
eb = rd("baseline", "exercise_boundary.csv")
lines = ["\\begin{tikzpicture}", "\\begin{axis}[paper, xlabel={Year}, ylabel={Removal-unit price (EUR/t)}, year, ymin=0, legend style={at={(0.5,1.03)}, anchor=south}, legend columns=2]"]
for (scen, lab, c) in (("price_lock", "price-lock rule", "cbs-blue"), ("spot", "spot sales", "cbs-red"))
    d = eb[eb.scenario .== scen, [:year, :critical_ne_price, :mean_ne_price_at_exercise]]
    fp = write_data("fig_boundary_$scen.csv", d)
    push!(lines, "\\addplot[$c, thick] table[x=year, y=critical_ne_price, col sep=comma] {$fp};", "\\addlegendentry{Critical price, $lab}")
    push!(lines, "\\addplot[$c, dashed] table[x=year, y=mean_ne_price_at_exercise, col sep=comma] {$fp};", "\\addlegendentry{Mean price at exercise, $lab}")
end
push!(lines, "\\end{axis}", "\\end{tikzpicture}")
write_tex("figs/fig_boundary.tex", lines)

# -------------------------------------------------------------------------------------------------- Figure: NPV components
nb = rd("baseline", "npv_breakdown.csv")
nb = nb[(nb.scenario .== "price_lock") .& (nb.decision_year .== minimum(nb.decision_year)), :]
LAB = Dict("capex" => "CAPEX", "removal_revenue" => "Removal-unit revenue", "co2_tax_avoidance" => "CO2 tax avoided", "ets_avoidance" => "ETS cost avoided",
           "opex_capture" => "Capture O and M", "opex_energy" => "Lost electricity and heat", "opex_transport" => "Transport", "opex_storage" => "Storage",
           "policy_effect" => "Policy", "tax" => "Tax")
nb = nb[(nb.component .!= "policy_effect") .& (nb.component .!= "tax") .& (nb.component .!= "total"), :]
sort!(nb, :pv_base_year)
labels = [get(LAB, c, c) for c in nb.component]
write_data("fig_npv_components.csv", DataFrame(component = labels, value_m_eur = nb.pv_base_year ./ 1e6))
coords = join(("($(round(v / 1e6; digits = 1)),$(esc(l)))" for (v, l) in zip(nb.pv_base_year, labels)), " ")
lines = ["\\begin{tikzpicture}", "\\begin{axis}[bars, height=0.55\\linewidth, bar width=0.03\\linewidth, enlarge y limits=0.12, symbolic y coords={$(join(labels, ","))}, xlabel={Present value at the first decision date (m EUR)}, nodes near coords, nodes near coords align={horizontal}, every node near coord/.append style={font=\\small, text=black}, xmin=$(floor(minimum(nb.pv_base_year) / 1e6 * 1.3 / 100) * 100), xmax=$(ceil(maximum(nb.pv_base_year) / 1e6 * 1.25 / 100) * 100), xtick distance=200]",
         "\\addplot[fill=cbs-blue!70, draw=cbs-blue] coordinates {$coords};", "\\end{axis}", "\\end{tikzpicture}"]
write_tex("figs/fig_npv_components.tex", lines)

# ---------------------------------------------------------------------- Figure: level channel (premium and grant), both methods
function chan_rows(prefix)
    out = DataFrame()
    for meth in METHODS
        d = ch[(ch.method .== meth) .& startswith.(ch.scenario, prefix) .& .!ch.is_baseline, :]
        append!(out, DataFrame(method = fill(meth, nrow(d)), scenario = d.scenario, x = d.public_cost_eur ./ 1e6, accel = d.acceleration_years, pinv = d.p_invest_total))
    end
    return out
end
prem = chan_rows("premium "); prem = prem[.!occursin.("NECCS", prem.scenario), :]
gr = chan_rows("grant ")
vol = vcat(chan_rows("ets contract, coverage 100%"), chan_rows("removal floor 160"))      # the volatility channel: the contract with zero expected value and the price floor
gr = gr[.!occursin.("open", gr.scenario), :]
lines = ["\\begin{tikzpicture}"]
for (k, (yfield, ylab)) in enumerate((("accel", "Acceleration (years)"), ("pinv", "Probability of investing")))
    x0 = round(0.52 * (k - 1); digits = 2)
    push!(lines, "\\begin{axis}[half, anchor=south west, at={($(x0)\\linewidth,0)}, xlabel={Expected public cost (m EUR)}, ylabel={$ylab}, $(k == 1 ? "legend style={at={(1.065,1.03)}, anchor=south}, legend columns=3" : "")]")
    for (meth, c) in zip(METHODS, ("cbs-blue", "cbs-red")), (df, nm, mk) in ((prem, "premium", "*"), (gr, "grant", "square*"), (vol, "volatility", "diamond*"))
        d = df[df.method .== meth, [:x, Symbol(yfield)]]
        sort!(d, :x)
        fp = write_data("fig_level_$(nm)_$(meth == METHODS[1] ? "tm" : "rn")_$yfield.csv", d)
        push!(lines, "\\addplot[$c, mark=$mk, mark size=$(nm == "volatility" ? "3.5pt" : "1.5pt"), $(nm == "grant" ? "dashed" : nm == "volatility" ? "only marks" : "solid")] table[x=x, y=$yfield, col sep=comma] {$fp};")
        k == 1 && push!(lines, "\\addlegendentry{$(meth == METHODS[1] ? "Constant-rate" : "Risk-neutral") $(nm == "volatility" ? "contract and floor" : nm)}")
    end
    push!(lines, "\\end{axis}")
end
push!(lines, "\\end{tikzpicture}")
write_tex("figs/fig_level.tex", lines)

# -------------------------------------------------------------------------------------- Figure: window (30% grant, last year open)
win = DataFrame()
for meth in METHODS
    d = ch[(ch.method .== meth) .& occursin.(r"^grant 30%, open 2026-", ch.scenario), :]
    close = [parse(Int, match(r"open 2026-(\d+)", s).captures[1]) for s in d.scenario]
    append!(win, DataFrame(method = fill(meth, nrow(d)), close = close, accel = d.acceleration_years, cost = d.public_cost_eur ./ 1e6, pinv = d.p_invest_total))
end
lines = ["\\begin{tikzpicture}"]
for (k, (yfield, ylab)) in enumerate((("accel", "Acceleration (years)"), ("cost", "Expected public cost (m EUR)")))
    x0 = round(0.52 * (k - 1); digits = 2)
    push!(lines, "\\begin{axis}[half, anchor=south west, at={($(x0)\\linewidth,0)}, xlabel={Last decision year with the grant open}, ylabel={$ylab}, year, $(k == 1 ? "legend style={at={(1.065,1.03)}, anchor=south}, legend columns=2" : "")]")
    for (meth, c) in zip(METHODS, ("cbs-blue", "cbs-red"))
        d = sort(win[win.method .== meth, [:close, Symbol(yfield)]], :close)
        fp = write_data("fig_window_$(meth == METHODS[1] ? "tm" : "rn")_$yfield.csv", d)
        push!(lines, "\\addplot[$c, mark=*, mark size=1.5pt] table[x=close, y=$yfield, col sep=comma] {$fp};")
        k == 1 && push!(lines, "\\addlegendentry{$(MSHORT[meth])}")
    end
    push!(lines, "\\end{axis}")
end
push!(lines, "\\end{tikzpicture}")
write_tex("figs/fig_window.tex", lines)

# ------------------------------------------------------------------ Figure: public cost per extra tonne (gap sized, 100%), both methods
CH = Dict("NECCS-type premium (biogenic, 8 y)" => "NECCS-type premium", "premium on all tonnes, 15 y" => "Premium all tonnes 15 y",
          "CCS-fund-type call (all tonnes, 15 y; 30% chance)" => "CCS-fund-type call", "capital grant, permanent" => "Capital grant",
          "Innovation-Fund-type grant call (25% chance)" => "Grant call", "state T&S network from year 4" => "State transport and storage network",
          "removal-unit offtake guarantee (floor, 10 y)" => "Offtake guarantee", "removal-unit contract for difference (two-sided, 10 y)" => "Removal contract two-sided",
          "ETS carbon contract, one-sided (15 y)" => "ETS contract one-sided", "ETS carbon contract, two-sided (15 y)" => "ETS contract two-sided",
          "package: grant call + biogenic premium" => "Package: call and premium", "package: state T&S network + premium" => "Package: network and premium")
g1 = gs[gs.gap_share .== 1.0, :]
g1 = g1[(g1.extra_stored_lifetime_t .> 1.0) .& (g1.public_cost_eur .> 0), :]           # two-sided contracts with a negative cost or no extra tonnes are left out
keep = [s for s in unique(g1.scenario) if all(m -> any((g1.method .== m) .& (g1.scenario .== s)), METHODS)]
mean_c = Dict(s => mean(g1[g1.scenario .== s, :cost_per_extra_tonne_eur]) for s in keep)
keep = sort(keep; by = s -> mean_c[s], rev = true)
labels = [CH[s] for s in keep]
write_data("fig_gap_cost.csv", DataFrame(instrument = labels, constant_rate = [only(g1[(g1.method .== METHODS[1]) .& (g1.scenario .== s), :cost_per_extra_tonne_eur]) for s in keep],
                                          risk_neutral = [only(g1[(g1.method .== METHODS[2]) .& (g1.scenario .== s), :cost_per_extra_tonne_eur]) for s in keep]))
cpt(meth, s) = only(g1[(g1.method .== meth) .& (g1.scenario .== s), :cost_per_extra_tonne_eur])
ext(meth, s) = only(g1[(g1.method .== meth) .& (g1.scenario .== s), :extra_stored_2035_t]) / 1e3
write_data("fig_gap_cost.csv", DataFrame(instrument = labels, cost_constant_rate = [cpt(METHODS[1], s) for s in keep], cost_risk_neutral = [cpt(METHODS[2], s) for s in keep],
                                          extra_2035_constant_rate_kt = [ext(METHODS[1], s) for s in keep], extra_2035_risk_neutral_kt = [ext(METHODS[2], s) for s in keep]))
lines = ["\\begin{tikzpicture}", "\\begin{axis}[cmpbars, width=0.36\\linewidth, height=$(round(0.073 * length(labels); digits = 2))\\linewidth, symbolic y coords={$(join(labels, ","))}, xlabel={Public cost per extra tonne (EUR)}, xmin=0, legend style={at={(1.35,1.03)}, anchor=south}, legend columns=2]"]
for (meth, c) in zip(METHODS, ("cbs-blue", "cbs-red"))
    push!(lines, "\\addplot[fill=$(c)!70, draw=$(c)] coordinates {$(join(("($(round(cpt(meth, s); digits = 1)),$(CH[s]))" for s in keep), " "))};", "\\addlegendentry{$(MSHORT[meth])}")
end
push!(lines, "\\end{axis}", "\\begin{axis}[cmpbars, anchor=south west, at={(0.43\\linewidth,0)}, width=0.3\\linewidth, height=$(round(0.073 * length(labels); digits = 2))\\linewidth, symbolic y coords={$(join(labels, ","))}, yticklabels={}, xlabel={Extra tonnes stored by 2035 (kt)}, xmin=0]")
for (meth, c) in zip(METHODS, ("cbs-blue", "cbs-red"))
    push!(lines, "\\addplot[fill=$(c)!70, draw=$(c)] coordinates {$(join(("($(round(ext(meth, s); digits = 1)),$(CH[s]))" for s in keep), " "))};")
end
push!(lines, "\\end{axis}", "\\end{tikzpicture}")
write_tex("figs/fig_gap_cost.tex", lines)

# ---------------------------------------------------------------------- Figure: robustness of the baseline NPV (constant-rate valuation)
rbt = rb[rb.is_baseline .& (rb.method .== METHODS[1]), [:variant, :static_npv_eur, :p_invest_total]]
ref = only(rbt[rbt.variant .== "reference", :static_npv_eur])
rbt.delta = (rbt.static_npv_eur .- ref) ./ 1e6
rbt = rbt[(rbt.variant .!= "reference") .& (abs.(rbt.delta) .> 0.5), :]
nrow(rbt) > 18 && (rbt = rbt[sortperm(abs.(rbt.delta); rev = true)[1:18], :])      # the 18 largest changes
sort!(rbt, :delta)
labs = [replace(esc(plabel(v)), "," => ";") for v in rbt.variant]
write_data("fig_robustness_npv.csv", DataFrame(variant = plabel.(rbt.variant), delta_npv_m_eur = rbt.delta, p_invest = rbt.p_invest_total))
n = nrow(rbt)
coords = join(("($(round(d; digits = 1)),$i)" for (i, d) in enumerate(rbt.delta)), " ")
lines = ["\\begin{tikzpicture}", "\\begin{axis}[bars, height=$(round(0.05 * n + 0.2; digits = 2))\\linewidth, ytick={1,...,$n}, yticklabels={$(join(["{" * l * "}" for l in labs], ","))}, xlabel={Change of the immediate-decision NPV against the reference (m EUR)}, width=0.5\\linewidth, y tick label style={font=\\footnotesize, text width=5.4cm, align=right}, enlarge y limits=0.04, bar width=0.026\\linewidth]",
         "\\addplot[fill=cbs-blue!70, draw=cbs-blue] coordinates {$coords};", "\\end{axis}", "\\end{tikzpicture}"]
write_tex("figs/fig_robustness_npv.tex", lines)

include(joinpath(@__DIR__, "30_export_paper_figs_instruments.jl"))
