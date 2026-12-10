# DK2 electricity prices: monthly and annual averages, nominal and real (2026) EUR/MWh.
# Run:    julia --project=. scripts/02_process_electricity.jl   (after 00_download_data.jl energinet and 01_process_rates.jl)
# Input:  data/raw/energinet/*.json, data/processed/hicp_ea.csv
# Output: data/processed/el_monthly.csv (month, nominal, real, n) and el_annual.csv (year, nominal, real, months)

using JSON3, CSV, DataFrames, Dates, Statistics, Printf

const ROOT = dirname(@__DIR__)
const RAW = joinpath(ROOT, "data", "raw", "energinet")
const OUT = joinpath(ROOT, "data", "processed")

function read_prices(file, time_key, price_key)
    j = JSON3.read(read(joinpath(RAW, file), String))
    recs = j.records
    t = [DateTime(String(r[time_key])[1:19]) for r in recs]
    p = [r[price_key] === nothing ? missing : Float64(r[price_key]) for r in recs]
    return DataFrame(time = t, price = p)
end

hourly = read_prices("elspotprices_dk2_2010_2025.json", :HourUTC, :SpotPriceEUR)
quarter = read_prices("dayaheadprices_dk2_2025_2026.json", :TimeUTC, :DayAheadPriceEUR)
quarter = quarter[quarter.time .>= DateTime(2025, 10, 1), :]                            # the 22:00 UTC rows of 30 Sept belong to the older dataset
all = vcat(hourly, quarter)
dropmissing!(all, :price)
all = all[all.time .>= DateTime(2010, 1, 1), :]                                         # sample starts in 2010 (UTC)
all.month = Date.(year.(all.time), month.(all.time), 1)
# Hourly (to 2025-09-30) and 15-minute (from 2025-10-01) prices are averaged within each month, every record weighted equally.
monthly = combine(groupby(all, :month), :price => mean => :nominal, nrow => :n)
sort!(monthly, :month)

defl = CSV.read(joinpath(OUT, "hicp_ea.csv"), DataFrame)
D = Dict(defl.year .=> defl.value)
monthly.real = [r.nominal / D[year(r.month)] for r in eachrow(monthly)]
CSV.write(joinpath(OUT, "el_monthly.csv"), monthly)

monthly.year = year.(monthly.month)
annual = combine(groupby(monthly, :year), :nominal => mean => :nominal, :real => mean => :real, nrow => :months)
CSV.write(joinpath(OUT, "el_annual.csv"), annual)

@printf("records: %d hourly (to 2025-09-30), %d quarter-hourly (from 2025-10-01); months %s to %s\n", nrow(hourly), nrow(quarter), first(monthly.month), last(monthly.month))
println("year | nominal | real (2026 EUR) | months")
for r in eachrow(annual)
    @printf("%d |  %6.1f |  %6.1f | %d\n", r.year, r.nominal, r.real, r.months)
end
