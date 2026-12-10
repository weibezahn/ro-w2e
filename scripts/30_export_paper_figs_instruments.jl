# Figure of the cash effect of each design sized to close the investment gap. Included by 30_export_paper.jl.
# Input:  results/experiments/gap_sized/sizing.csv.  Output: paper/figs/fig_instruments.tex
include(joinpath(@__DIR__, "lib_experiments.jl"))
let
    vm = valuation_methods(PB; methods = (:risk_neutral,))[1]
    t0 = PB.first_year
    sz = rd("experiments", "gap_sized", "sizing.csv")
    sz = sz[(sz.method .== METHODS[2]) .& (sz.gap_share .== 1.0) .& sz.reachable, :]
    ds = [d for d in realistic_designs(PB) if any(sz.scenario .== d.label)]    # a design that cannot reach the whole gap is left out
    lines = ["\\begin{tikzpicture}"]
    ncol = 3
    for (k, d) in enumerate(ds)
        scale = only(sz[sz.scenario .== d.label, :scale])
        r = project_value(vm.p, vm.model, t0, vm.model.y0; policy = scaled(d.policy, scale))
        cm = DataFrame(year = r.components.year, payment_m_eur = r.components.policy_effect ./ 1e6)
        fp = write_data("fig_instrument_$(k).csv", cm)
        i, j = (k - 1) % ncol, (k - 1) ÷ ncol
        x0, y0 = round(0.075 + 0.325 * i; digits = 3), round(-0.265 * j; digits = 3)
        title = replace(get(SHORT, d.label, esc(d.label)), "\\textsubscript{2}" => "2")
        opts = join(["ybar", "anchor=south west", "at={($(x0)\\linewidth,$(y0)\\linewidth)}", "scale only axis", "width=0.255\\linewidth", "height=0.165\\linewidth", j < 3 ? "xticklabels={}" : "xlabel={}",
                     "bar width=0.0072\\linewidth", "title={$title}", "title style={font=\\footnotesize\\bfseries, align=center, text width=0.3\\linewidth, text=black}",
                     "tick label style={font=\\footnotesize, text=black}", "ymajorgrids=true", "xmajorgrids=false", "enlarge x limits=0.04", "xmin=$t0", "xmax=$(t0 + 22)",
                     "xtick={2030,2040}", "xticklabel style={/pgf/number format/.cd, 1000 sep={}}", "scaled y ticks=false", "grid style={cbs-light-blue!50}",
                     "unbounded coords=jump", i == 0 ? "ylabel={m EUR a year}" : "ylabel={}", "label style={font=\\footnotesize, text=black}", "axis line style={black!70}"], ", ")
        push!(lines, "\\begin{axis}[$opts]")
        push!(lines, "\\addplot[fill=cbs-green!70, draw=cbs-green] table[x=year, y=payment_m_eur, col sep=comma] {$fp};")
        push!(lines, "\\end{axis}")
    end
    push!(lines, "\\end{tikzpicture}")
    write_tex("figs/fig_instruments.tex", lines)
end
