# Convert the Damodaran .xls workbooks in data/raw/finance with Excel into cell tables data/raw/finance/cells_<name> (used by scripts 09 and 13).
# Run:    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_damodaran.ps1   (from the repository root)
$ErrorActionPreference = "Stop"
$root = (Get-Location).Path
$xl = New-Object -ComObject Excel.Application; $xl.Visible = $false; $xl.DisplayAlerts = $false
try {
    foreach ($n in "betaEurope", "histretSP") {
        $d = "$root\data\raw\finance\$n.xlsx"; if (Test-Path $d) { Remove-Item $d }
        $wb = $xl.Workbooks.Open("$root\data\raw\finance\$n.xls", 0, $true); $wb.SaveAs($d, 51); $wb.Close($false)
    }
} finally { $xl.Quit(); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($xl) }
foreach ($n in "betaEurope", "histretSP") {
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook "data\raw\finance\$n.xlsx" -OutDir "data\raw\finance\cells_$n" -AllSheets | Out-Null
}
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\extract_excel_cells.ps1 -Workbook "data\raw\finance\ctryprem.xlsx" -OutDir "data\raw\finance\cells_ctryprem" -AllSheets | Out-Null
