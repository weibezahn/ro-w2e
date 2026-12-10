# Download the open data used by the model into data/raw/ and record each file in data/raw/MANIFEST.csv (URL, date, SHA-256).
# Run:    julia --project=. scripts/00_download_data.jl [group ...]   (default: all; needs network access)
# Groups: ecb energinet ens fx eex removal tax fossil plant finance transport heat
# Output: data/raw/<group>/ and data/raw/MANIFEST.csv

using Downloads, SHA, Dates, CSV, DataFrames

const RAW = joinpath(dirname(@__DIR__), "data", "raw")
const MANIFEST = joinpath(RAW, "MANIFEST.csv")

"Download `url` to `data/raw/<rel>` (with retries) and record it in the manifest. Returns the path."
function fetch_raw(rel::AbstractString, url::AbstractString; note::AbstractString = "", tries::Int = 4, timeout::Real = 120)
    path = joinpath(RAW, rel)
    mkpath(dirname(path))
    for k in 1:tries
        try
            Downloads.download(url, path; timeout = timeout)
            break
        catch e
            k == tries && rethrow()
            @warn "download failed, retrying" url attempt = k exception = (e, catch_backtrace())
            sleep(3k)
        end
    end
    hash = bytes2hex(open(sha256, path))
    entry = DataFrame(file = rel, url = url, retrieved = string(today()), sha256 = hash, bytes = filesize(path), note = note)
    old = isfile(MANIFEST) ? CSV.read(MANIFEST, DataFrame; types = String) : DataFrame()
    if nrow(old) > 0
        old = old[old.file .!= rel, :]                                   # replace an earlier entry of the same file
        entry = vcat(old, string.(entry); cols = :union)
    end
    CSV.write(MANIFEST, entry)
    println(rpad(rel, 46), filesize(path), " bytes")
    return path
end

const ECB = "https://data-api.ecb.europa.eu/service/data/"

function download_ecb()
    sr = join(("SR_$(n)Y" for n in 1:30), "+")
    fw = join(("IF_$(n)Y" for n in 1:30), "+")
    # euro area AAA government yield curve (Svensson), spot and instantaneous forward rates, most recent observation
    fetch_raw("ecb/yc_spot_latest.csv", ECB * "YC/B.U2.EUR.4F.G_N_A.SV_C_YM.$sr?lastNObservations=1&format=jsondata";
              note = "ECB AAA euro area yield curve, spot rates 1-30 years, latest observation")
    fetch_raw("ecb/yc_forward_latest.csv", ECB * "YC/B.U2.EUR.4F.G_N_A.SV_C_YM.$fw?lastNObservations=1&format=jsondata";
              note = "ECB AAA euro area yield curve, instantaneous forward rates 1-30 years, latest observation")
    # history of the 10-year spot rate (context for the level of rates)
    fetch_raw("ecb/yc_spot_10y_history.csv", ECB * "YC/B.U2.EUR.4F.G_N_A.SV_C_YM.SR_10Y?startPeriod=2015-01-01&format=jsondata";
              note = "ECB AAA 10-year spot rate, daily, from 2015")
    # euro area HICP, monthly index (2015 = 100): deflator
    fetch_raw("ecb/hicp_index_monthly.csv", ECB * "ICP/M.U2.N.000000.4.INX?startPeriod=2010-01&format=jsondata";
              note = "ECB / Eurostat HICP overall index, euro area, monthly, 2015=100")
    # Survey of Professional Forecasters: HICP inflation expectations (long term = 5 years ahead)
    fetch_raw("ecb/spf_hicp_longterm.csv", ECB * "SPF/Q.U2.HICP.POINT.LT.Q.AVG?startPeriod=2015-Q1&format=jsondata";
              note = "ECB SPF, point forecast, HICP inflation, longer term, average across respondents")
    for (h, label) in (("1Y", "one year ahead"), ("2Y", "two years ahead"))
        try
            fetch_raw("ecb/spf_hicp_$(lowercase(h)).csv", ECB * "SPF/Q.U2.HICP.POINT.$h.Q.AVG?startPeriod=2015-Q1&format=jsondata";
                      note = "ECB SPF, point forecast, HICP inflation, $label, average across respondents")
        catch e
            @warn "SPF $h not available (non-essential)" exception = e
        end
    end
end

"Like `fetch_raw`, but for servers that rate-limit with HTTP 429 and a 'try again in N seconds' message: waits as told and retries."
function fetch_raw_ratelimited(rel::AbstractString, url::AbstractString; note::AbstractString = "", tries::Int = 8)
    path = joinpath(RAW, rel)
    mkpath(dirname(path))
    for k in 1:tries
        buf = IOBuffer()
        resp = Downloads.request(url; output = buf, throw = false, timeout = 600)
        if resp isa Downloads.Response && resp.status == 200
            write(path, take!(buf))
            break
        end
        body = String(take!(buf))
        wait = (m = match(r"in (\d+) seconds", body)) === nothing ? 30 : parse(Int, m.captures[1]) + 3
        k == tries && error("download failed: HTTP $(resp isa Downloads.Response ? resp.status : "?") $(first(body, 200))")
        println("  server asks to wait $wait s (attempt $k of $tries)")
        sleep(wait)
    end
    hash = bytes2hex(open(sha256, path))
    entry = DataFrame(file = rel, url = url, retrieved = string(today()), sha256 = hash, bytes = filesize(path), note = note)
    old = isfile(MANIFEST) ? CSV.read(MANIFEST, DataFrame; types = String) : DataFrame()
    nrow(old) > 0 && (entry = vcat(old[old.file .!= rel, :], string.(entry); cols = :union))
    CSV.write(MANIFEST, entry)
    println(rpad(rel, 46), filesize(path), " bytes")
    return path
end

function download_energinet()
    api = "https://api.energidataservice.dk/dataset/"
    area = "filter=%7B%22PriceArea%22:%5B%22DK2%22%5D%7D"
    # hourly day-ahead prices up to 2025-09-30 (dataset discontinued), then the successor with 15-minute prices
    fetch_raw_ratelimited("energinet/elspotprices_dk2_2010_2025.json",
        api * "Elspotprices?start=2010-01-01T00:00&end=2025-10-01T00:00&$area&columns=HourUTC,SpotPriceEUR&sort=HourUTC%20ASC&limit=0&format=json";
        note = "Energi Data Service, Elspotprices (discontinued after 2025-09-30), DK2, hourly, EUR/MWh nominal")
    fetch_raw_ratelimited("energinet/dayaheadprices_dk2_2025_2026.json",
        api * "DayAheadPrices?start=2025-10-01T00:00&end=2026-11-18T00:00&$area&columns=TimeUTC,DayAheadPriceEUR&sort=TimeUTC%20ASC&limit=0&format=json";
        note = "Energi Data Service, DayAheadPrices (successor of Elspotprices), DK2, 15-minute, EUR/MWh nominal")
end

function download_ens()
    # Danish Energy Agency, Analyseforudsætninger til Energinet 2026 (AF26): data sets and the fuel / CO2-allowance note
    fetch_raw("ens/AF26_Elpriser_20261103.xlsx", "https://ens.dk/media/8869/download";
              note = "Energistyrelsen, AF26 data set on electricity prices (dated 2026-11-03)")
    fetch_raw("ens/AF26_Offentligt_datasaet.xlsx", "https://ens.dk/media/8833/download";
              note = "Energistyrelsen, AF26 public data set")
    fetch_raw("ens/AF26_Data_bag_figurer.xlsx", "https://ens.dk/media/8868/download";
              note = "Energistyrelsen, AF26 data behind the figures")
    fetch_raw("ens/AF26_Sektornotat_Braendsels_og_CO2_kvotepriser.pdf", "https://ens.dk/media/8835/download";
              note = "Energistyrelsen, AF26 sector note: fuel and CO2 allowance prices")
end

function download_fx()
    fetch_raw("ecb/fx_dkk_per_eur.csv", ECB * "EXR/D.DKK.EUR.SP00.A?startPeriod=2026-01-01&format=csvdata";
              note = "ECB euro foreign exchange reference rate, DKK per EUR, daily, from 2026")
end

function download_eex()
    fetch_raw("eex/eua_auction_2012_2025.zip",
              "https://www.eex.com/fileadmin/EEX/Downloads/Markets/Environmentals/EUA_Emission_Spot_Primary_Market_Auction_Report/Archive_Reports/emission-spot-primary-market-auction-report-2012-2025-data.zip";
              note = "EEX EUA primary market auction reports 2012-2025, one workbook per year (2012-2019 .xls, 2020-2025 .xlsx)")
    fetch_raw("eex/eua_auction_2026.xlsx", "https://public.eex-group.com/eex/eua-auction-report/emission-spot-primary-market-auction-report-2026-data.xlsx";
              note = "EEX EUA primary market auction report 2026 (updated by EEX during the year)")
end

function download_removal()
    fetch_raw("removal_units/puro_corc_indexes_page.html", "https://puro.earth/buy-carbon-credits/removal-certificate-corc/carbon-removal-indexes/";
              note = "Puro.earth / Nasdaq CORC price indices (CORCX composite, CORCCHAR biochar): October 2026 level and 1m/6m/YTD changes")
    fetch_raw("removal_units/puro_corcx_index_chart_2026-10.png", "https://puro.earth/wp-content/uploads/2026/11/corcx-oct.png";
              note = "chart of CORCX and CORCCHAR, July-October 2026 (the only history published on the page)")
    fetch_raw("removal_units/puro_corc_nasdaq_methodology.pdf", "https://7518557.fs1.hubspotusercontent-na1.net/hubfs/7518557/Marketing%20Campaigns/CORC%20Methodology%20Nasdaq.pdf";
              note = "Nasdaq / Puro.earth CORC index methodology")
    fetch_raw("removal_units/ens_neccs_award_2024-04-17.html", "https://ens.dk/presse/tre-nye-ccs-projekter-faar-tilsagn-om-stoette-til-fange-og-lagre-co2";
              note = "Energistyrelsen, NECCS fund award 17 April 2024: support per tonne (DKK) for BioCirc CO2, Bioman, Carbon Capture Scotland")
end

function download_tax()
    fetch_raw("tax/co2e_emissions_tax_act_244001.pdf", "https://www.retsinformation.dk/api/pdf/244001";
              note = "Lov om afgift af CO2e-emissioner fra kvoteomfattede sektorer (retsinformation.dk, id 244001): section 2 rates 71.2, 128.1, 185.0, 241.9, 298.9 and 355.8 DKK/t (2015 level); the PDF text is glyph-encoded (see scripts/04_process_co2_tax.jl)")
    fetch_raw("tax/kefm_klimastatus2024_affaldsforbraending.pdf", "https://cdn2.gopublic.dk/kefm/Media/638507694209900430/Bilag%20til%20sektorforuds%C3%A6tningsnotat%20om%20affaldsforbr%C3%A6nding.pdf";
              note = "KEFM, Klimastatus og -fremskrivning 2024, annex to the sector note on waste incineration: quota participation since 2013, free allowances by heat benchmark, no legal basis after 2030 (text decoded locally)")
    fetch_raw("tax/law_2023_745_affaldsforbraending.pdf", "https://www.retsinformation.dk/eli/lta/2023/745/pdf";
          note = "Lov nr. 745 af 13. juni 2023 (ny organisering af affaldsforbraendingssektoren): section 4 amends the corporate tax act (section 1(1) no. 2 f, section 3(7)), in force 1 January 2025 (section 5(2)); glyph-encoded PDF, decoded locally")
fetch_raw("tax/svmn_co2_afgiftsloven_rates.html", "https://svmn.dk/tal-og-metode/satser/satser-og-beloebsgraenser-i-lovgivningen/co2-afgiftsloven";
              note = "Skatteministeriet rate table of the CO2 tax act: non-biodegradable waste 711.6 (2015 level), 860.3 (2026), 876.0 (2027) DKK/t; used for the 2015-to-2026 indexation factor")
end

function download_fossil()
    fetch_raw("fossil/kf26_national_energibalance.xlsx", "https://www.kefm.dk/Media/639141749989546983/KF26%20National%20Energi%20balance.xlsx";
              note = "KEFM, Klimastatus og -fremskrivning 2026 (KF26), national energy balance 2015-2050 (TJ) by fuel and sector: non-biodegradable (fossil) and biodegradable waste in the conversion sector, and the weighted CO2 emission factors (sheet 'Vaegtede CO2-emissionsfaktorer'); cell tables made by scripts/extract_excel_cells.ps1")
    fetch_raw("fossil/kf26_forudsaetningsnotat_affaldsforbraending.pdf", "https://admin.kefm.dk/Media/639141685503421955/11.%20KF26%20Forudstningsnotat%20affaldsforbrnding.pdf";
              note = "KEFM, KF26 assumptions note on waste incineration (12 May 2026, consultation version): fossil share of energy 45% to 58% 2017-2022, emission factors 79.5 t fossil CO2 per TJ fossil waste and 112.8 t biogenic CO2 per TJ biogenic waste (2024), Danish waste 12% fossil by mass, imports 35% (text decoded locally, glyph codes + 29)")
    fetch_raw("fossil/kf26_kapitel25_el_fjernvarme.pdf", "https://www.kefm.dk/Media/639189372063309873/KF26%20Kapitel%2025%20El-%20og%20fjernvarmesektoren.pdf";
              note = "KEFM, KF26 chapter 25: emissions from waste incineration 1.8 Mt CO2e in 2024, 2.0 in 2027, 1.9 in 2030, 1.3 in 2035; lower fossil share from more plastic sorting; figure 25.7 energy content of waste, biogenic and fossil")
end

function download_plant()
    fetch_raw("plant/dea_ccts_datasheets.xlsx", "https://ens.dk/media/5729/download";
          note = "Danish Energy Agency and Energinet, datasheets for carbon capture, transport and storage (updated Feb 2024), all costs in 2020 EUR (sheet Index): 401.a/b amine capture, co2 terminals, 451.3c offshore storage; cell tables made by scripts/extract_excel_cells.ps1")
fetch_raw("plant/dea_eldh_datasheets.xlsx", "https://ens.dk/media/8615/download";
          note = "Danish Energy Agency and Energinet, datasheets for electricity and district heat production (updated Aug 2026), cost data in 2025 EUR: sheet '40 Comp. hp, waste heat 10 MW' (COP 4.7, 0.936 mill EUR/MW, fixed O&M 2,095 EUR/MW/year); cell tables made by scripts/extract_excel_cells.ps1")
fetch_raw("plant/dea_ccts_catalogue.pdf", "https://ens.dk/media/498/download";
              note = "Danish Energy Agency and Energinet, Technology Data for Carbon Capture, Transport and Storage (first published Nov 2021): amine capture typically designed for 90% capture; municipal solid waste plants 8,000 full-load hours (table 2); text decoded locally")
end

function download_finance()
    base = "https://pages.stern.nyu.edu/~adamodar/pc/datasets/"
    fetch_raw("finance/ctryprem.xlsx", base * "ctryprem.xlsx";
              note = "Damodaran (NYU Stern), country risk premiums, January 2026: implied equity risk premium of the mature market 4.23%; default spreads by rating at 31 Dec 2025 (Ba2: 255.7 bp). Cell tables: scripts/extract_damodaran.ps1")
    fetch_raw("finance/betaEurope.xls", base * "betaEurope.xls";
              note = "Damodaran, betas by industry, Western Europe, January 2026: Environmental & Waste Services unlevered beta corrected for cash 0.80")
    fetch_raw("finance/histretSP.xls", base * "histretSP.xls";
              note = "Damodaran, historical returns of US stocks, T-bonds and T-bills 1928-2025 (used for the historical market risk premium, constant-rate)")
end

function download_transport()
    fetch_raw("transport/c4_bilag2_scenarier.pdf", "https://www.c4cph.dk/wp-content/uploads/2023/01/Bilag-2-Konkretisering-af-scenarier.pdf";
              note = "Copenhagen Carbon Capture Cluster (C4), Bilag 2 Konkretisering af scenarier (Jan 2023): table 7 ship transport 350/300/250 DKK/t for 7,500/12,500/22,500 m3 ships, up to 500 for small ships; harbour fees 20 DKK/t; constant prices, no year stated (text decoded locally)")
end

function download_heat()
    fetch_raw("heat/forsyningstilsynet_affaldsvarmeprisloft_2026.pdf", "https://forsyningstilsynet.dk/Media/638975157630096991/Udmeldelsesnotat..pdf";
              note = "Forsyningstilsynet, notice of the waste-heat price cap for 2026: 100 DKK/GJ for waste incineration plants with and without electricity production, 96 for old delivery agreements; interval 18-115 DKK/GJ from the plants' notifications (text decoded locally)")
end

groups = isempty(ARGS) ? ["all"] : ARGS
("ens" in groups || "all" in groups) && download_ens()
("fx" in groups || "all" in groups) && download_fx()
("ecb" in groups || "all" in groups) && download_ecb()
("energinet" in groups || "all" in groups) && download_energinet()
("eex" in groups || "all" in groups) && download_eex()
("removal" in groups || "all" in groups) && download_removal()
("tax" in groups || "all" in groups) && download_tax()
("fossil" in groups || "all" in groups) && download_fossil()
("plant" in groups || "all" in groups) && download_plant()
("finance" in groups || "all" in groups) && download_finance()
("transport" in groups || "all" in groups) && download_transport()
("heat" in groups || "all" in groups) && download_heat()
println("manifest: ", MANIFEST)
