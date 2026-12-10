# Extract cached values and formulas of the sheets of an xlsx workbook into CSV files (columns: cell, value, formula), without Excel.
# Run:    powershell -NoProfile -File scripts\extract_excel_cells.ps1 -Workbook <file.xlsx> -OutDir <folder> [-Sheets "A","B"] [-AllSheets] [-List]
# Output: one CSV per sheet plus MANIFEST.txt with the SHA-256 of the workbook.

param(
    [Parameter(Mandatory = $true)][string]$Workbook,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string[]]$Sheets = @(),
    [switch]$List,                       # only list the sheet names (and sizes) of the workbook
    [switch]$AllSheets                   # extract every sheet
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = (Get-Location).Path
$wb = Join-Path $root $Workbook
$out = Join-Path $root $OutDir
New-Item -ItemType Directory -Force $out | Out-Null
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("xlsx_" + [guid]::NewGuid().ToString("N"))
[System.IO.Compression.ZipFile]::ExtractToDirectory($wb, $tmp)
try {
    $ns = @{ m = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"; r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships" }
    [xml]$wbx = Get-Content (Join-Path $tmp "xl\workbook.xml") -Raw -Encoding UTF8
    [xml]$rels = Get-Content (Join-Path $tmp "xl\_rels\workbook.xml.rels") -Raw -Encoding UTF8
    $ssx = New-Object System.Xml.XmlDocument; $ssx.Load((Join-Path $tmp "xl\sharedStrings.xml"))
    $strs = @(); foreach ($si in $ssx.sst.si) { $strs += (($si.SelectNodes(".//*[local-name()='t']") | ForEach-Object { $_.InnerText }) -join "") }

    if ($List) { $wbx.workbook.sheets.sheet | ForEach-Object { $_.name }; return }
    if ($AllSheets) { $Sheets = @($wbx.workbook.sheets.sheet | ForEach-Object { $_.name }) }
    foreach ($name in $Sheets) {
        $sheet = $wbx.workbook.sheets.sheet | Where-Object { $_.name -eq $name }
        if (-not $sheet) { throw "sheet '$name' not found" }
        $rid = $sheet.GetAttribute("id", $ns.r)
        $target = ($rels.Relationships.Relationship | Where-Object { $_.Id -eq $rid }).Target
        $x = New-Object System.Xml.XmlDocument; $x.Load((Join-Path $tmp ("xl\" + ($target -replace "^/?(xl/)?", ""))))
        $rows = New-Object System.Collections.Generic.List[object]
        foreach ($c in $x.SelectNodes("//*[local-name()='c']")) {
            $v = $c.SelectSingleNode("*[local-name()='v']"); $f = $c.SelectSingleNode("*[local-name()='f']")
            if ($null -eq $v -and $null -eq $f) { continue }
            $val = if ($null -ne $v) { $v.InnerText } else { "" }
            if ($c.GetAttribute("t") -eq "s" -and $val -ne "") { $val = $strs[[int]$val] }
            $rows.Add([pscustomobject]@{ cell = $c.GetAttribute("r"); value = $val; formula = if ($null -ne $f) { $f.InnerText } else { "" } })
        }
        $file = Join-Path $out (($name -replace "\s+", "_") + ".csv")
        $rows | Export-Csv -Path $file -NoTypeInformation -Encoding UTF8
        "{0,-14} {1,6} cells -> {2}" -f $name, $rows.Count, $file
    }
    $hash = (Get-FileHash $wb -Algorithm SHA256).Hash
    "workbook: $Workbook`nsha256:   $hash`nextracted: $(Get-Date -Format s)" | Set-Content (Join-Path $out "MANIFEST.txt") -Encoding UTF8
} finally {
    Remove-Item -Recurse -Force $tmp
}
