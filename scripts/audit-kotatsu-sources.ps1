param(
	[Parameter(Mandatory = $true)]
	[string]$ParserRoot,
	[Parameter(Mandatory = $true)]
	[string]$OutputCsv
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Join-Path $ParserRoot 'src/main/kotlin'
if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container)) {
	throw "Parser source directory not found: $sourceRoot"
}

$annotationPattern = [regex]::new(
	'@MangaSourceParser\s*\(\s*"(?<id>[^"]+)"\s*,\s*"(?<title>[^"]+)"(?<rest>[\s\S]*?)\)',
	[System.Text.RegularExpressions.RegexOptions]::Multiline
)
$brokenPattern = [regex]::new(
	'@Broken\s*(?:\(\s*"(?<reason>[^"]*)"\s*\))?(?:\s*//\s*(?<comment>[^\r\n]*))?\s*$',
	[System.Text.RegularExpressions.RegexOptions]::Singleline
)
$domainPattern = [regex]::new('ConfigKey\.Domain\s*\(\s*"(?<domain>[^"]+)"')

$rows = foreach ($file in Get-ChildItem -LiteralPath $sourceRoot -Filter '*.kt' -File -Recurse) {
	$content = Get-Content -LiteralPath $file.FullName -Raw
	$relativePath = $file.FullName.Substring($ParserRoot.Length).TrimStart('\', '/').Replace('\', '/')
	$siteMarker = '/parsers/site/'
	$siteIndex = $relativePath.IndexOf($siteMarker, [StringComparison]::OrdinalIgnoreCase)
	$pathParts = if ($siteIndex -ge 0) {
		$relativePath.Substring($siteIndex + $siteMarker.Length).Split('/')
	} else {
		@('unknown')
	}
	$firstPart = $pathParts[0]
	$family = if ($firstPart -in @('all', 'ar', 'be', 'de', 'en', 'es', 'fr', 'id', 'it', 'ja', 'ko', 'pl', 'pt', 'ru', 'th', 'tr', 'uk', 'vi', 'zh')) {
		'custom'
	} else {
		$firstPart
	}
	$domains = @($domainPattern.Matches($content) | ForEach-Object { $_.Groups['domain'].Value } | Sort-Object -Unique)

	foreach ($match in $annotationPattern.Matches($content)) {
		$windowStart = [Math]::Max(0, $match.Index - 500)
		$prefix = $content.Substring($windowStart, $match.Index - $windowStart)
		$brokenMatch = $brokenPattern.Match($prefix)
		$isBroken = $brokenMatch.Success
		$brokenReason = if ($isBroken) {
			$reason = $brokenMatch.Groups['reason'].Value.Trim()
			if ($reason) { $reason } else { $brokenMatch.Groups['comment'].Value.Trim() }
		} else {
			''
		}
		$reasonLower = $brokenReason.ToLowerInvariant()
		$brokenCategory = if (-not $isBroken) {
			''
		} elseif ($reasonLower -match 'closed|no longer available|original site closed') {
			'CLOSED_OR_REMOVED'
		} elseif ($reasonLower -match 'redirect') {
			'REDIRECT_OR_REPLACED'
		} elseif ($reasonLower -match 'template|structure') {
			'TEMPLATE_CHANGED'
		} elseif ($reasonLower -match 'cloudflare') {
			'PROTECTED_OR_CHALLENGED'
		} elseif ($reasonLower -match 'domain|down|connection refused') {
			'DOMAIN_OR_CONNECTIVITY'
		} elseif ([string]::IsNullOrWhiteSpace($brokenReason)) {
			'UNSPECIFIED'
		} else {
			'PARSER_DEFECT_OR_OTHER'
		}
		$rest = $match.Groups['rest'].Value
		$localeMatch = [regex]::Match($rest, '^\s*,\s*"(?<locale>[^"]+)"|locale\s*=\s*"(?<locale>[^"]+)"')
		$contentTypeMatch = [regex]::Match($rest, 'ContentType\.(?<type>[A-Z_]+)')
		[pscustomobject][ordered]@{
			source_id = $match.Groups['id'].Value
			title = $match.Groups['title'].Value
			locale = if ($localeMatch.Success) { $localeMatch.Groups['locale'].Value } else { 'all' }
			content_type = if ($contentTypeMatch.Success) { $contentTypeMatch.Groups['type'].Value } else { 'DEFAULT' }
			parser_family = $family
			literal_domains_in_source_file = $domains -join ';'
			static_status = if ($isBroken) { 'STATIC_BROKEN' } else { 'REGISTERED' }
			broken_category = $brokenCategory
			broken_reason = $brokenReason
			has_auth_code = [bool]($content -match 'AuthProvider|authorizationProvider|authorization\.provider')
			has_cloudflare_code = [bool]($content -match 'CloudFlare|Cloudflare|CLOUDFLARE')
			live_status = 'UNTESTED'
			source_file = $relativePath
		}
	}
}

$rows = @($rows | Sort-Object source_id)
if ($rows.Count -lt 1000) {
	throw "Static parser extraction returned only $($rows.Count) rows; refusing incomplete audit output"
}
$duplicates = @($rows | Group-Object source_id | Where-Object Count -gt 1)
if ($duplicates.Count -gt 0) {
	throw "Duplicate source IDs found: $($duplicates.Name -join ', ')"
}

$generatedEnum = Join-Path $ParserRoot 'build/generated/ksp/main/kotlin/org/koitharu/kotatsu/parsers/model/MangaSource.kt'
$generatedValidation = 'SKIPPED_NOT_BUILT'
if (Test-Path -LiteralPath $generatedEnum -PathType Leaf) {
	$generated = foreach ($line in Get-Content -LiteralPath $generatedEnum) {
		if ($line -match '^\s*(?<id>[A-Z0-9_]+)\(.*?, (?<broken>true|false)\),?$') {
			[pscustomobject]@{ id = $Matches['id']; broken = $Matches['broken'] -eq 'true' }
		}
	}
	$rowMap = @{}
	foreach ($row in $rows) { $rowMap[$row.source_id] = $row }
	$missing = @($generated | Where-Object { -not $rowMap.ContainsKey($_.id) })
	$brokenMismatch = @(
		$generated | Where-Object {
			($rowMap[$_.id].static_status -eq 'STATIC_BROKEN') -ne $_.broken
		}
	)
	if ($generated.Count -ne $rows.Count -or $missing.Count -gt 0 -or $brokenMismatch.Count -gt 0) {
		throw "Generated enum validation failed: generated=$($generated.Count), rows=$($rows.Count), missing=$($missing.Count), broken mismatch=$($brokenMismatch.Count)"
	}
	$generatedValidation = 'PASS'
}

$outputDirectory = Split-Path -Parent $OutputCsv
if ($outputDirectory) {
	New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
}
$csv = ($rows | ConvertTo-Csv -NoTypeInformation) -join "`n"
[System.IO.File]::WriteAllText(
	[System.IO.Path]::GetFullPath($OutputCsv),
	$csv + "`n",
	[System.Text.UTF8Encoding]::new($false)
)

$brokenRows = @($rows | Where-Object static_status -eq 'STATIC_BROKEN')
[pscustomobject]@{
	total_sources = $rows.Count
	static_broken = $brokenRows.Count
	registered_not_static_broken = $rows.Count - $brokenRows.Count
	with_literal_domain = @($rows | Where-Object literal_domains_in_source_file).Count
	without_literal_domain = @($rows | Where-Object { -not $_.literal_domains_in_source_file }).Count
	parser_families = @($rows.parser_family | Sort-Object -Unique).Count
	generated_enum_validation = $generatedValidation
	output = (Resolve-Path -LiteralPath $OutputCsv).Path
} | Format-List
