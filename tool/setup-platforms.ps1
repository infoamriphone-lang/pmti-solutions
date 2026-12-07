[CmdletBinding()]
param([string]$Flutter = 'flutter')
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
Push-Location $project
try {
  $manifest = Join-Path $project 'android/app/src/main/AndroidManifest.xml'
  if (!(Test-Path -LiteralPath $manifest) -or !(Test-Path -LiteralPath (Join-Path $project 'windows/CMakeLists.txt'))) {
    & $Flutter create --no-pub --empty --platforms=android,windows --org com.pmtisolutions --project-name pmti_solutions .
    if ($LASTEXITCODE -ne 0) { throw 'Flutter platform generation failed.' }
  }

  $document = [System.Xml.XmlDocument]::new()
  $document.PreserveWhitespace = $true
  $document.Load($manifest)
  $androidNs = 'http://schemas.android.com/apk/res/android'
  $ns = [System.Xml.XmlNamespaceManager]::new($document.NameTable)
  $ns.AddNamespace('android', $androidNs)
  function Set-AndroidAttribute($Element, $Name, $Value) {
    $attribute = $document.CreateAttribute('android', $Name, $androidNs)
    $attribute.Value = $Value
    $null = $Element.Attributes.SetNamedItem($attribute)
  }

  $app = $document.SelectSingleNode('/manifest/application', $ns)
  Set-AndroidAttribute $app 'label' 'PMTI Solutions'
  Set-AndroidAttribute $app 'allowBackup' 'false'
  Set-AndroidAttribute $app 'usesCleartextTraffic' 'false'
  if (!$document.SelectSingleNode('/manifest/uses-permission[@android:name="android.permission.INTERNET"]', $ns)) {
    $permission = $document.CreateElement('uses-permission')
    Set-AndroidAttribute $permission 'name' 'android.permission.INTERNET'
    $null = $app.ParentNode.InsertBefore($permission, $app)
  }

  $activity = $app.SelectSingleNode('activity[@android:name=".MainActivity"]', $ns)
  if (!$activity) { throw 'The generated Android MainActivity entry is missing.' }
  $deepLink = $activity.SelectSingleNode('meta-data[@android:name="flutter_deeplinking_enabled"]', $ns)
  if (!$deepLink) {
    $deepLink = $document.CreateElement('meta-data')
    Set-AndroidAttribute $deepLink 'name' 'flutter_deeplinking_enabled'
    $null = $activity.AppendChild($deepLink)
  }
  Set-AndroidAttribute $deepLink 'value' 'false'
  if (!$activity.SelectSingleNode('intent-filter[data/@android:scheme="com.pmtisolutions.app"]', $ns)) {
    $filter = $document.CreateElement('intent-filter')
    foreach ($entry in @(
      @('action', 'android.intent.action.VIEW'),
      @('category', 'android.intent.category.DEFAULT'),
      @('category', 'android.intent.category.BROWSABLE')
    )) {
      $child = $document.CreateElement($entry[0])
      Set-AndroidAttribute $child 'name' $entry[1]
      $null = $filter.AppendChild($child)
    }
    $data = $document.CreateElement('data')
    Set-AndroidAttribute $data 'scheme' 'com.pmtisolutions.app'
    Set-AndroidAttribute $data 'host' 'login-callback'
    $null = $filter.AppendChild($data)
    $null = $activity.AppendChild($filter)
  }
  $settings = [System.Xml.XmlWriterSettings]::new()
  $settings.Indent = $true
  $settings.Encoding = [System.Text.UTF8Encoding]::new($false)
  $document.PreserveWhitespace = $false
  $formatted = [System.Xml.XmlDocument]::new()
  $formatted.LoadXml($document.OuterXml)
  $writer = [System.Xml.XmlWriter]::Create($manifest, $settings)
  try { $formatted.Save($writer) } finally { $writer.Dispose() }

  $runner = Join-Path $project 'windows/runner/main.cpp'
  if (Test-Path -LiteralPath $runner) {
    $source = [System.IO.File]::ReadAllText($runner).Replace('L"pmti_solutions"','L"PMTI Solutions"')
    [System.IO.File]::WriteAllText($runner, $source)
  }
} finally {
  Pop-Location
}
