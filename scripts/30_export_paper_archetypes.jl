# Tables, figures and macros of the archetype analysis (script 27). Included by 30_export_paper.jl.
# Output: paper/tables/{tab_arch_findings,tab_arch_def,tab_arch_cost_cr,tab_arch_cost_rn,macros_archetypes}.tex, paper/figs/{fig_arch_size,fig_arch_cost}.tex
println("archetypes")
const ARD = joinpath(RES, "experiments", "archetypes")
if isfile(joinpath(ARD, "findings.csv"))
    arch = CSV.read(joinpath(ARD, "archetypes.csv"), DataFrame)
    abase = CSV.read(joinpath(ARD, "baseline.csv"), DataFrame)
    asized = CSV.read(joinpath(ARD, "sized.csv"), DataFrame)
    afind = CSV.read(joinpath(ARD, "findings.csv"), DataFrame)
    achan = CSV.read(joinpath(ARD, "channels.csv"), DataFrame)
    macA = Dict{String,String}()
    putA(k, v) = (macA[k] = string(v))
    asfx(m) = m == METHODS[1] ? "Cr" : "Rn"
    # macro names contain letters only
    LID = Dict("A0" => "Arc", "EU25" => "EuLow", "EU50" => "EuMed", "EU75" => "EuUp", "NL" => "Nl", "H1" => "HeatOnly", "H2" => "PowerOnly",
               "R1" => "RouteLow", "R2" => "RouteHigh", "E1" => "NoEts")
    ALAB = Dict("A0" => "Reference plant", "EU25" => "European lower quartile", "EU50" => "European median", "EU75" => "European upper quartile",
                "NL" => "Large plant (Dutch mean)", "H1" => "Reference plant, heat only", "H2" => "Reference plant, electricity only",
                "R1" => "Reference plant, low transport and storage cost", "R2" => "Reference plant, high transport cost", "E1" => "Reference plant, outside the ETS")
    IDS = [id for id in ["A0", "EU25", "EU50", "EU75", "NL", "H1", "H2", "R1", "R2", "E1"] if id in arch.id]
    yn(x) = ismissing(x) ? "--" : (x ? "yes" : "no")
    both(a, b) = a == b ? a : a * " / " * b

    # ---- macros ------------------------------------------------------------------------------------------------------------------------
    for id in IDS
        a = only(eachrow(arch[arch.id .== id, :])); L = LID[id]
        putA("Arch$(L)Waste", fmt(a.waste_t / 1e3, 0)); putA("Arch$(L)Capex", m1(a.capex_total_eur, 0)); putA("Arch$(L)CaptureKt", fmt(a.captured_t_per_year / 1e3, 0))
        for m in METHODS
            b = only(eachrow(abase[(abase.id .== id) .& (abase.method .== m), :])); f = only(eachrow(afind[(afind.id .== id) .& (afind.method .== m), :])); s = asfx(m)
            putA("Arch$(L)Npv", m1(b.static_npv_eur, 1)); putA("Arch$(L)Opt$s", m1(b.option_value_eur, 1)); putA("Arch$(L)Gap$s", m1(b.gap_eur, 1))
            putA("Arch$(L)Pinv$s", pct(b.p_invest_total)); putA("Arch$(L)GapPerT$s", fmt(f.gap_per_tonne_eur, 0))
            putA("Arch$(L)WinAccel$s", fmt(f.window_accel_years, 2)); putA("Arch$(L)GrantAccel$s", fmt(f.grant20_accel_years, 2))
            putA("Arch$(L)Rho$s", fmt(f.rank_correlation_cost_per_tonne, 2))
            sc = asized[(asized.id .== id) .& (asized.method .== m) .& isfinite.(asized.cost_per_extra_tonne_eur) .& (asized.cost_per_extra_tonne_eur .> 0), :]
            if !isempty(sc)
                putA("Arch$(L)CptMin$s", fmt(minimum(sc.cost_per_extra_tonne_eur), 0)); putA("Arch$(L)CptMax$s", fmt(maximum(sc.cost_per_extra_tonne_eur), 0))
                e2 = sc[sc.scenario .== "ETS carbon contract, two-sided (15 y)", :]
                isempty(e2) || putA("Arch$(L)EtsTwoCpt$s", fmt(only(e2.cost_per_extra_tonne_eur), 0))
            end
        end
    end
    # size at which the immediate-decision NPV changes sign (linear interpolation between the two size classes around zero)
    sz = sort([(only(arch.waste_t[arch.id .== id]) / 1e3, only(abase.static_npv_eur[(abase.id .== id) .& (abase.method .== METHODS[1])]) / 1e6) for id in ["EU25", "EU50", "EU75", "A0", "NL"] if id in arch.id])
    for i in 1:length(sz)-1
        (sz[i][2] < 0 <= sz[i+1][2]) && putA("ArchBreakEvenKt", fmt(round(sz[i][1] + (0 - sz[i][2]) / (sz[i+1][2] - sz[i][2]) * (sz[i+1][1] - sz[i][1]); digits = -1), 0))
    end
    putA("ArchN", length(IDS)); putA("ArchNOthers", length(IDS) - 1)
    fcols = [(:F1_waits, "FOne"), (:F2_window_strongest, "FTwo"), (:F3_risk_only_weaker_than_grant, "FThree"), (:F4_ets_two_sided_cheapest, "FFour"), (:F5_proportional_removes_effect, "FFive")]
    for m in METHODS, (c, nm) in fcols
        v = afind[afind.method .== m, c]; v = collect(skipmissing(v))
        putA("Arch$(nm)Holds$(asfx(m))", count(v)); putA("Arch$(nm)N$(asfx(m))", length(v))
    end
    for m in METHODS
        rho = afind[(afind.method .== m) .& (afind.id .!= "A0") .& (afind.id .!= "E1"), :rank_correlation_cost_per_tonne]
        putA("ArchRhoMin$(asfx(m))", fmt(minimum(rho), 2)); putA("ArchRhoMax$(asfx(m))", fmt(maximum(rho), 2))
    end
    write_tex("tables/macros_archetypes.tex", ["\\newcommand{\\$k}{$v}" for (k, v) in sort(collect(macA))])

    # ---- table: findings by archetype ---------------------------------------------------------------------------
    lines = String[]
    push!(lines, row("Plant", "Capacity", "NPV", "Gap", "F1", "F2", "F3", "F4", "F5", "Rank corr."))
    push!(lines, "& (kt/yr) & (m EUR) & (m EUR) & & & & & & \\\\")
    push!(lines, "\\midrule")
    for id in IDS
        a = only(eachrow(arch[arch.id .== id, :]))
        fs = [only(eachrow(afind[(afind.id .== id) .& (afind.method .== m), :])) for m in METHODS]
        b = [only(eachrow(abase[(abase.id .== id) .& (abase.method .== m), :])) for m in METHODS]
        cells = Any[ALAB[id], fmt(a.waste_t / 1e3, 0), m1(b[1].static_npv_eur, 1), both(m1(b[1].gap_eur, 1), m1(b[2].gap_eur, 1))]
        for (c, _) in fcols; push!(cells, both(yn(fs[1][c]), yn(fs[2][c]))); end
        push!(cells, both(fmt(fs[1].rank_correlation_cost_per_tonne, 2), fmt(fs[2].rank_correlation_cost_per_tonne, 2)))
        push!(lines, row(cells...))
    end
    write_tex("tables/tab_arch_findings.tex", tabular("lrrrcccccr", lines))

    # ---- table: definitions of the archetypes (appendix) -------------------------------------------------------------------------------
    lines = String[]
    push!(lines, row("ID", "Plant", "Capacity", "CO\\textsubscript{2} captured", "CAPEX", "Output", "ETS", "Route"))
    push!(lines, "& & (kt/yr) & (kt/yr) & (m EUR) & & & \\\\")
    push!(lines, "\\midrule")
    OUT = Dict("chp" => "heat and power", "heat" => "heat only", "power" => "electricity only")
    RT = Dict("base" => "ship, shared hub", "low" => "pipeline, onshore storage", "high" => "small ship")
    for id in IDS
        a = only(eachrow(arch[arch.id .== id, :]))
        push!(lines, row(id, id == "A0" ? "Reference plant (Amager Resource Center)" : ALAB[id], fmt(a.waste_t / 1e3, 0), fmt(a.captured_t_per_year / 1e3, 0), m1(a.capex_total_eur, 0), OUT[a.structure], a.in_ets ? "in" : "out", RT[a.route]))
    end
    write_tex("tables/tab_arch_def.tex", tabular("llrrrlll", lines))

    # ---- tables: public cost per extra tonne, every instrument and archetype (appendix) ------------------------------------------------
    scen_all = [s for s in keys(CH) if any(isfinite(r) && r > 0 for r in asized[asized.scenario .== s, :cost_per_extra_tonne_eur])]      # an instrument that never reaches the gap is left out
    for m in METHODS
        lines = String[]
        push!(lines, row("Instrument", (id for id in IDS)...))
        push!(lines, "\\midrule")
        order = sort(scen_all; by = s -> (r = asized[(asized.id .== "A0") .& (asized.method .== m) .& (asized.scenario .== s), :];
                                            isempty(r) || !isfinite(only(r.cost_per_extra_tonne_eur)) ? Inf : -only(r.cost_per_extra_tonne_eur)))
        for s in order
            cells = Any[CH[s]]
            for id in IDS
                r = asized[(asized.id .== id) .& (asized.method .== m) .& (asized.scenario .== s), :]
                push!(cells, isempty(r) || !isfinite(only(r.cost_per_extra_tonne_eur)) || !(only(r.cost_per_extra_tonne_eur) > 0) ? "--" : fmt(only(r.cost_per_extra_tonne_eur), 0))
            end
            push!(lines, row(cells...))
        end
        write_tex("tables/tab_arch_cost_" * lowercase(asfx(m)) * ".tex", tabular("l" * "r"^length(IDS), lines))
    end

    # ---- figure: size and the investment case ----------------------------------------------------------------------------------------
    szids = [id for id in ["EU25", "EU50", "EU75", "A0", "NL"] if id in arch.id]
    gb(id, m) = only(eachrow(abase[(abase.id .== id) .& (abase.method .== m), :]))
    dsz = DataFrame(waste_kt = [only(arch.waste_t[arch.id .== id]) / 1e3 for id in szids], npv = [gb(id, METHODS[1]).static_npv_eur / 1e6 for id in szids],
                    option_cr = [gb(id, METHODS[1]).option_value_eur / 1e6 for id in szids], option_rn = [gb(id, METHODS[2]).option_value_eur / 1e6 for id in szids])
    fp = write_data("fig_arch_size.csv", dsz)
    minkt = parse(Float64, res["ArchMinKt"])
    lo, hi = floor(minimum(dsz.npv) / 50) * 50 - 50, ceil(maximum(dsz.option_cr) / 50) * 50 + 50
    lines = ["\\begin{tikzpicture}", "\\begin{axis}[paper, height=0.5\\linewidth, xlabel={Approved waste capacity (kt a year)}, ylabel={Value (million EUR)}, xmin=60, xmax=760, xtick={100,200,300,400,500,600,700}, ymin=$(Int(lo)), ymax=$(Int(hi)), legend style={at={(0.5,1.03)}, anchor=south}, legend columns=1]",
             "\\addplot[cbs-dark-blue, mark=*, mark size=2pt] table[x=waste_kt, y=npv, col sep=comma] {$fp};", "\\addlegendentry{Immediate-decision NPV}",
             "\\addplot[cbs-blue, dashed, mark=square*, mark size=2pt] table[x=waste_kt, y=option_cr, col sep=comma] {$fp};", "\\addlegendentry{Option value, constant-rate valuation}",
             "\\addplot[cbs-red, dashed, mark=triangle*, mark size=2.5pt] table[x=waste_kt, y=option_rn, col sep=comma] {$fp};", "\\addlegendentry{Option value, risk-neutral valuation}",
             "\\addplot[black, thin, forget plot] coordinates {(60,0) (760,0)};",
             "\\addplot[black, dashed, thin, forget plot] coordinates {($minkt,$(Int(lo))) ($minkt,$(Int(hi)))};",
             "\\node[anchor=south west, font=\\footnotesize, align=left] at (axis cs:$(minkt + 8),$(Int(lo) + 10)) {Capture datasheets cover\\\\this size and larger};",
             "\\end{axis}", "\\end{tikzpicture}"]
    write_tex("figs/fig_arch_size.tex", lines)

    # ---- figure: public cost per extra tonne by instrument and archetype (risk-neutral valuation) -----------------------------------
    m2 = METHODS[2]
    cost(id, s) = (r = asized[(asized.id .== id) .& (asized.method .== m2) .& (asized.scenario .== s), :]; isempty(r) || !isfinite(only(r.cost_per_extra_tonne_eur)) || !(only(r.cost_per_extra_tonne_eur) > 0) ? NaN : only(r.cost_per_extra_tonne_eur))
    keepA = [s for s in scen_all if all(isfinite(cost(id, s)) for id in ["A0"])]
    keepA = sort(keepA; by = s -> -cost("A0", s))
    labelsA = [CH[s] for s in keepA]
    dcost = DataFrame(instrument = labelsA)
    SER = [("A0", "Reference plant", "cbs-red", "*"), ("EU25", "European lower quartile", "cbs-chestnut", "triangle*"), ("EU50", "European median", "cbs-dark-blue", "square*"),
           ("EU75", "European upper quartile", "cbs-middle-blue", "diamond*"), ("NL", "Large plant (Dutch mean)", "cbs-green", "pentagon*"), ("E1", "Reference plant outside the ETS", "black", "x")]
    SER = [t for t in SER if t[1] in arch.id]
    # legend with two columns filled row by row: left the plants of the reference size class and the large plant, right the European quartiles
    LEGORD = ["A0", "EU25", "NL", "EU50", "E1", "EU75"]
    sort!(SER; by = t -> findfirst(==(t[1]), LEGORD))
    for (id, _, _, _) in SER; dcost[!, Symbol(id)] = [cost(id, s) for s in keepA]; end
    write_data("fig_arch_cost.csv", dcost)
    lines = ["\\begin{tikzpicture}", "\\begin{axis}[paper, width=0.62\\linewidth, height=0.8\\linewidth, symbolic y coords={$(join(labelsA, ","))}, y dir=reverse, ytick=data, y tick label style={font=\\footnotesize, text=black}, xlabel={Public cost per extra tonne stored (EUR)}, xmin=0, ymajorgrids=false, only marks, legend style={at={(0.5,1.03)}, anchor=south, font=\\footnotesize}, legend columns=2, enlarge y limits=0.06]"]
    for (id, lab, col, mk) in SER
        cds = join(("($(round(cost(id, s); digits = 1)),$(CH[s]))" for s in keepA if isfinite(cost(id, s))), " ")
        push!(lines, "\\addplot[$col, mark=$mk, mark size=2.5pt, thick] coordinates {$cds};", "\\addlegendentry{$lab}")
    end
    push!(lines, "\\end{axis}", "\\end{tikzpicture}")
    write_tex("figs/fig_arch_cost.tex", lines)
else
    println("  (no archetype results: run scripts/27_archetypes.jl)")
end
