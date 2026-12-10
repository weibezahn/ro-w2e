# Figures that replace tables in the main text. Included by 30_export_paper.jl after 30_export_paper_figs.jl.
# Output: paper/figs/fig_equal_cost.tex and paper/figs/fig_stacking.tex (data in paper/data)
println("figures 2")

# ---------------------------------------------------------------------------------------- Figure: acceleration at equal public cost, both valuations
EQ2 = [("capex grant 20%", "Capital grant 20 per cent"), ("fixed premium 50 EUR/t", "Premium 50 EUR/t"), ("symmetric ETS CCfD (K=150)", "ETS contract two-sided"),
       ("one-sided ETS CCfD (K=150)", "ETS contract one-sided"), ("removal price floor 160", "Removal-unit price floor"), ("T&S cost -15 EUR/t from 2028", "Cost cut of transport and storage"),
       ("capex grant 30%, window 2026-28", "Capital grant with window"), ("capex grant 30%, permanent", "Capital grant permanent")]
acc_eq(m, s) = (r = ecx[(ecx.method .== m) .& (ecx.scenario .== s), :]; isempty(r) ? NaN : only(r.acceleration_years))
EQrows = [(lab, acc_eq(METHODS[1], s), acc_eq(METHODS[2], s)) for (s, lab) in EQ2]
EQrows = [r for r in EQrows if isfinite(r[2]) && isfinite(r[3])]
sort!(EQrows; by = r -> -r[3])
write_data("fig_equal_cost.csv", DataFrame(instrument = [r[1] for r in EQrows], constant_rate = [r[2] for r in EQrows], risk_neutral = [r[3] for r in EQrows]))
labs = [r[1] for r in EQrows]
lines = ["\\begin{tikzpicture}", "\\begin{axis}[cmpbars, height=$(round(0.073 * length(labs); digits = 2))\\linewidth, symbolic y coords={$(join(labs, ","))}, xlabel={Acceleration of the investment (years)}, xmin=0]"]
for (k, (meth, c)) in enumerate(zip(METHODS, ("cbs-blue", "cbs-red")))
    cds = join(("($(round(r[k + 1]; digits = 2)),$(r[1]))" for r in EQrows), " ")
    push!(lines, "\\addplot[fill=$(c)!70, draw=$(c)] coordinates {$cds};", "\\addlegendentry{$(MSHORT[meth])}")
end
push!(lines, "\\end{axis}", "\\end{tikzpicture}")
write_tex("figs/fig_equal_cost.tex", lines)

# ---------------------------------------------------------------------------------------- Figure: stacking rules, acceleration of a 20% grant and a 50 EUR/t premium
RULES = [("full stacking", "full stacking"), ("proportional", "proportional attribution"), ("clawback 90%", "clawback of 90 per cent"), ("exclusion", "exclusion")]
SUPP = [("grant 20%", "Grant 20 per cent"), ("premium 50 EUR/t", "Premium 50 EUR/t")]
acc_st(m, s) = (r = rr[(rr.method .== m) .& (rr.scenario .== s), :]; isempty(r) ? NaN : only(r.acceleration_years))
STrows = [("$sl: $rl", [acc_st(m, "$sk / $rk / mandatory") for m in METHODS]) for (sk, sl) in SUPP for (rk, rl) in RULES]
STrows = [r for r in STrows if all(isfinite, r[2])]
write_data("fig_stacking.csv", DataFrame(rule = [r[1] for r in STrows], constant_rate = [r[2][1] for r in STrows], risk_neutral = [r[2][2] for r in STrows]))
labs = [r[1] for r in STrows]
lines = ["\\begin{tikzpicture}", "\\begin{axis}[cmpbars, height=$(round(0.073 * length(labs); digits = 2))\\linewidth, symbolic y coords={$(join(labs, ","))}, xlabel={Acceleration of the investment (years); negative: delay}]"]
for (k, (meth, c)) in enumerate(zip(METHODS, ("cbs-blue", "cbs-red")))
    cds = join(("($(round(r[2][k]; digits = 2)),$(r[1]))" for r in STrows), " ")
    push!(lines, "\\addplot[fill=$(c)!70, draw=$(c)] coordinates {$cds};", "\\addlegendentry{$(MSHORT[meth])}")
end
push!(lines, "\\end{axis}", "\\end{tikzpicture}")
write_tex("figs/fig_stacking.tex", lines)
