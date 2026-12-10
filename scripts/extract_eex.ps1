# Extract the EEX EUA auction workbooks 2012-2026 into cell tables data/raw/eex/cells/<year>/*.csv (used by scripts/16_calibrate_ets.jl).
# Run:    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_eex.ps1   (from the repository root, after 00_download_data.jl eex; needs Excel for the old .xls files)
$ErrorActionPreference = "Stop"
$zipDir = "data\raw\eex\unzipped\emission-spot-primary-market-auction-report-2012-2025-data"
Expand-Archive -Force -Path "data\raw\eex\eua_auction_2012_2025.zip" -DestinationPath "data\raw\eex\unzipped"
$root = (Get-Location).Path
New-Item -ItemType Directory -Force "data\raw\eex\converted" | Out-Null
$xl = New-Object -ComObject Excel.Application
$xl.Visible = $false; $xl.DisplayAlerts = $false
try {
    foreach ($y in 2012..2019) {
        $src = Join-Path $root "$zipDir\emission-spot-primary-market-auction-report-$y-data.xls"
        $dst = Join-Path $root "data\raw\eex\converted\emission-spot-primary-market-auction-report-$y-data.xlsx"
        if (Test-Path $dst) { Remove-Item $dst }
        $wb = $xl.Workbooks.Open($src, 0, $true)
        $wb.SaveAs($dst, 51)
        $wb.Close($false)
    }
} finally { $xl.Quit(); [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($xl) }
foreach ($y in 2012..2019) {
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook "data\raw\eex\converted\emission-spot-primary-market-auction-report-$y-data.xlsx" -OutDir "data\raw\eex\cells\$y" -AllSheets | Out-Null
}
foreach ($y in 2020..2025) {
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook "$zipDir\emission-spot-primary-market-auction-report-$y-data.xlsx" -OutDir "data\raw\eex\cells\$y" -AllSheets | Out-Null
}
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook "data\raw\eex\eua_auction_2026.xlsx" -OutDir "data\raw\eex\cells\2026" -AllSheets | Out-Null
Get-ChildItem data\raw\eex\cells -Recurse -Filter *.csv | ForEach-Object { "{0}  {1}" -f $_.FullName.Substring($_.FullName.IndexOf("cells")), $_.Length }
