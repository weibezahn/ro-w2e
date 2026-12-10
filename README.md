# Real options model of carbon capture at a waste-to-energy plant

Code, parameters and results for the study *Closing the investment gap for carbon capture at waste-to-energy plants: Real options and the design of public support*.

The model values the option of a Danish waste-to-energy plant (reference plant: Amager Resource Center) to retrofit carbon capture and storage (CCS) in one of ten annual decision years (2026 to 2035). Three correlated prices drive the cash flows: EU ETS allowances, certified removal units and electricity. The option is solved by least-squares Monte Carlo (LSMC) under two valuations, a constant risk-adjusted rate and a calibrated risk-neutral measure. Twelve support designs (instruments and variants) are added to the cash flows or to the decision window and compared at a common effect on the net present value and at a common public cost. Ten plant archetypes test whether the findings carry over to other plants.

This repository contains the Julia package (`src/`), the scripts that process the data and run the experiments (`scripts/`), the parameter files, the processed series and the results. The manuscript is not part of it. Raw data are not included either: `data/raw/MANIFEST.csv` lists the source URL, the retrieval date and a checksum of every raw file, and `scripts/00_download_data.jl` retrieves the openly available files.

## Requirements

- Julia 1.13 (the package versions are fixed in `Manifest.toml`). Install the packages once:
  ```
  julia --project=. -e 'using Pkg; Pkg.instantiate()'
  ```
- The processing of some raw files uses Windows PowerShell (`scripts/extract_*.ps1`); the conversion of the legacy `.xls` format of the Damodaran files needs Excel. These steps are only needed to rebuild the processed data from the raw files.
- Everything else runs on any platform. Use `--threads auto` for the experiments.

## Quick start

```
# rerun all experiments and the export of the tables and figures (about an hour)
bash scripts/rerun_all.sh

# one experiment with a small number of paths, as a check
julia --threads auto --project=. scripts/23_channels.jl fast
```

The committed parameter files and processed series are enough to run all experiments. To rebuild them from the raw data, download the raw files first (`scripts/00_download_data.jl`) and run the scripts 01 to 19 in numeric order.

## Structure

```
src/                 the Julia package WtECCSTiming
  types.jl, io.jl      parameter types, loading and validation of the TOML files
  plant.jl, costs.jl   plant output, captured tonnes, CAPEX and unit costs
  project_value.jl     cash flows and NPV of a retrofit decided in year tau
  stochastic/          price processes (Brownian and Ornstein-Uhlenbeck deviations), closed-form expectations, calibration
  valuation/           LSMC, polynomial basis, risk-neutral measure and its calibration
  policy/              instruments, removal-unit rules, stacking rules, sizing and matching, public cost
  scenarios.jl         scenario files and the loader
  experiments.jl       valuation methods, designs against a baseline, paired differences
  metrics.jl, results.jl   outputs (probabilities, acceleration, tonnes, public cost) and result files with provenance
scripts/             numbered scripts: data processing (00-19), experiments (20-27), export (30-31), model guide (40-42)
data/
  params/              base.toml (all inputs with value, unit, source, retrieval date and basis), calibration/ (estimates), scenarios/ (instruments, stacking rules)
  processed/           processed series (rates, price paths, tax, free allowances, plant series) and two hand-transcribed tables of waste plants (Danish register 2020, CEWEP map 2023)
  raw/MANIFEST.csv     source, date and checksum of every raw file (the files themselves are not in the repository)
results/             CSV tables and a provenance.toml (parameter hash, settings, package version) per experiment. The hash covers the parameter values and the processed series, not the source, note and retrieval-date texts
model-guide/         the Model guide (model-guide.html) and the tables behind it
LICENSE, LICENSE-DATA.md   licences
```

## Scripts

The scripts run from the repository root: `julia --threads auto --project=. scripts/<name>.jl [fast]`. The data scripts run in numeric order; each header lists its input, output and any preceding step.

**Data (00-19)**

| Script | Purpose |
|---|---|
| `00_download_data.jl` | Downloads the open raw data and writes `data/raw/MANIFEST.csv`. |
| `01_process_rates.jl` | Real risk-free rate (ECB yield curve and inflation expectations) and the HICP deflator. |
| `02_process_electricity.jl` | East Danish (DK2) electricity prices, monthly and annual averages, nominal and real. |
| `03_process_af26.jl` | Expected paths of the electricity price and the ETS price from the Danish Energy Agency's analysis assumptions. |
| `04_process_co2_tax.jl` | Danish CO2e tax for quota-covered plants in real euros. |
| `05_process_free_allowances.jl` | Free allowances of the plant by year. |
| `06_process_fossil_share.jl` | Fossil share of the waste energy from the national energy balance. |
| `07_process_plant_series.jl` | Utilisation and capture rate of the plant. |
| `08_process_costs.jl` | Capture, terminal, transport and storage costs and learning rates from the Danish Energy Agency datasheets. |
| `09_process_risk_premium.jl` | Risk premium of the discount rate (debt and equity build-up). |
| `10_process_capture_energy.jl` | Electricity and heat taken by the capture plant. |
| `11_process_ship_transport.jl` | Ship transport cost per tonne of CO2. |
| `12_process_heat_price.jl` | Heat price as a share of the electricity price. |
| `13_process_peer_betas.jl` | Asset betas of listed peers, a cross-check of the industry beta. |
| `14_process_heat_pump.jl` | Heat pump that returns the low-grade heat of the capture plant. |
| `15_calibrate_electricity.jl` | Ornstein-Uhlenbeck fit of the electricity price. |
| `16_calibrate_ets.jl` | ETS price volatility from auction prices. |
| `17_estimate_correlation.jl` | Correlation of the ETS and electricity price shocks. |
| `18_estimate_removal_price.jl` | Volatility and trend of the removal-unit price. |
| `19_process_archetype_inputs.jl` | Size exponent of the capture cost and electricity lost per MWh of heat for the plant archetypes, from the datasheets. |

**Experiments (20-27)**. Each script writes tidy CSV tables and a `provenance.toml` to `results/`. Scripts 20 and 21 use the path numbers of `data/params/base.toml` (50,000 training and 100,000 evaluation paths); scripts 22-27 use 30,000 and 60,000, or 6,000 and 12,000 with the argument `fast`.

| Script | Question and output |
|---|---|
| `20_baseline.jl` | Baseline without support: immediate-decision NPV against option value, exercise distribution and boundary, NPV components (`results/baseline/`). |
| `21_risk_neutral.jl` | Calibration of the market price of risk and comparison of the two valuations (`results/risk_neutral/`). |
| `22_equal_cost.jl` | Instruments at equal public cost and at equal effect on the NPV (`results/experiments/equal_cost/`). |
| `23_channels.jl` | The three channels of support: level, volatility and limited window (`results/experiments/channels/`). |
| `24_removal_rules.jl` | Offtake contracts and stacking of support with removal-unit sales (`results/experiments/removal_rules/`). |
| `25_robustness.jl` | About 70 variants of inputs and settings (`results/experiments/robustness/`). |
| `26_gap_sized.jl` | Twelve instrument designs sized to half, the whole and one and a half times the investment gap (`results/experiments/gap_sized/`). |
| `27_archetypes.jl` | Ten plant archetypes: size, output, route and ETS status (`results/experiments/archetypes/`). |
| `lib_experiments.jl`, `lib_archetypes.jl` | Shared set-up of the experiments and the archetype definitions. |
| `rerun_all.sh` | Runs 20 to 27 and the export in the order that the export needs. |

**Export and Model guide (30-42)**

| Script | Purpose |
|---|---|
| `30_export_paper*.jl`, `31_export_graphical_abstract.jl` | Turn the results into LaTeX tables, pgfplots figures and number macros in a `paper/` folder (created if absent); no number of the manuscript is typed by hand. Not needed to run the model. |
| `40_methodology_data.jl`, `41_methodology_catalog.jl`, `42_methodology_report.jl`, `build_methodology.jl` | Build the Model guide `model-guide/model-guide.html` (one self-contained page, open it in a browser): a step-by-step explanation of the model, a catalogue of every input (value, unit, source, retrieval date, basis) and tables of all robustness variants. Run `julia --threads auto --project=. scripts/build_methodology.jl` after the experiments. |
| `extract_excel_cells.ps1`, `extract_damodaran.ps1`, `extract_eex.ps1` | Extract the cells of Excel workbooks (DEA datasheets, Damodaran data, EEX auction reports) to CSV for the processing scripts. |

## Data and parameters

`data/params/base.toml` holds every input of the model. Each entry records its value, unit, source, retrieval date and its basis: `source` (taken from a named document), `derived` (calculated from sources by a stated rule or estimated from data) or `setting` (a choice with a stated reason). Series (price paths, rates, plant series) are CSV files in `data/processed/`; estimates of the price processes are in `data/params/calibration/`. Instruments and stacking rules for the scenario runs are in `data/params/scenarios/`.

The raw data come from the European Central Bank (yield curve, inflation, exchange rate), the European Energy Exchange (auction prices), Energi Data Service, the Danish Energy Agency (analysis assumptions, technology datasheets, the register of waste plants), the Danish Climate Ministry (national energy balance), Damodaran (cost of capital), the Puro.earth and Nasdaq removal price index, Danish tax and waste laws, and public reports of the plant. `data/raw/MANIFEST.csv` gives the exact files.

## Results

Every experiment writes a `provenance.toml` with the hash of the parameter file, the number of paths, the random seed and the package version, so that a result can be traced to the inputs that produced it. All experiments share the same random numbers, so differences between instruments are not simulation noise.

## Licence

Code: MIT (`LICENSE`). Parameters, processed series and results: CC BY 4.0 (`LICENSE-DATA.md`). The raw data keep the terms of their publishers.

## Citation

Weibezahn, J., Bundgaard, A. E., Dybkjær-Knudsen, E. (2026). Closing the investment gap for carbon capture at waste-to-energy plants: Real options and the design of public support. Code and data: https://github.com/weibezahn/ro-w2e (archive DOI to be added at release).
