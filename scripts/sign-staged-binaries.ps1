param([Parameter(Mandatory = $true)][string]$Stage)
$ErrorActionPreference = 'Stop'
if (-not $env:NEKODROP_CODESIGN_PFX) { return }
$tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$pfxPath = Join-Path $tempRoot ('nekodrop-codesign-' + [Guid]::NewGuid().ToString('N') + '.pfx')
[IO.File]::WriteAllBytes($pfxPath, [Convert]::FromBase64String($env:NEKODROP_CODESIGN_PFX))
$imported = $null
try {
  $password = ConvertTo-SecureString -String $env:NEKODROP_CODESIGN_PFX_PASSWORD -AsPlainText -Force
  $imported = Import-PfxCertificate -FilePath $pfxPath -CertStoreLocation Cert:\CurrentUser\My -Password $password
  $signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName | Select-Object -Last 1
  if (-not $signtool) { throw 'signtool.exe not found' }
  $files = Get-ChildItem -LiteralPath $Stage -Recurse -File | Where-Object { $_.Extension -in '.exe', '.dll' }
  foreach ($file in $files) {
    $relative = $file.FullName.Substring($Stage.Length + 1)
    $current = Get-AuthenticodeSignature -LiteralPath $file.FullName
    if ($current.Status -eq 'Valid' -and $current.SignerCertificate -and
        $current.SignerCertificate.Thumbprint -ne $imported.Thumbprint) {
      "skip (already signed by $($current.SignerCertificate.Subject)): $relative"
      continue
    }
    & $signtool.FullName sign /sha1 $imported.Thumbprint /fd SHA256 /d 'nekodrop' $file.FullName
    if ($LASTEXITCODE -ne 0) { throw "signtool sign failed for $relative ($LASTEXITCODE)" }
    $after = Get-AuthenticodeSignature -LiteralPath $file.FullName
    if (-not $after.SignerCertificate -or $after.SignerCertificate.Thumbprint -ne $imported.Thumbprint) {
      throw "signature check failed for $relative"
    }
    "signed: $relative"
  }
} finally {
  Remove-Item -LiteralPath $pfxPath -Force -ErrorAction SilentlyContinue
  if ($imported) { Remove-Item -LiteralPath ("Cert:\CurrentUser\My\" + $imported.Thumbprint) -ErrorAction SilentlyContinue }
}
