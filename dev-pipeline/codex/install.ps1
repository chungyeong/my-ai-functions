# dev-pipeline Codex 설치 (Windows PowerShell): install.sh 동등물.
# 재실행 멱등: 기존 헌법 블록은 교체, 사용자 내용은 보존.
# 마커가 손상된 파일(BEGIN/END 짝 불일치 — 고아 BEGIN, 고아 END, 이중 BEGIN 포함)은 수정하지 않고 중단한다.
# install.sh 와 동일한 라인 단위 상태머신을 사용해 두 플랫폼의 동작을 일치시킨다.
# 오버라이드: CODEX_SKILLS_DIR, CODEX_AGENTS_FILE 환경변수 (검증은 경고로 강등)
$ErrorActionPreference = 'Stop'

$SrcDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$DefaultSkillsRoot = Join-Path $HOME '.agents\skills'
$SkillsRoot = if ($env:CODEX_SKILLS_DIR) { $env:CODEX_SKILLS_DIR } else { $DefaultSkillsRoot }
$AgentsFile = if ($env:CODEX_AGENTS_FILE) { $env:CODEX_AGENTS_FILE } else { Join-Path $HOME '.codex\AGENTS.md' }
$OverrideFile = Join-Path (Split-Path -Parent $AgentsFile) 'AGENTS.override.md'
if ((Split-Path -Leaf $AgentsFile) -eq 'AGENTS.md' -and (Test-Path -PathType Leaf $OverrideFile) -and
    -not [string]::IsNullOrWhiteSpace((Get-Content -Raw -Encoding utf8 $OverrideFile))) {
    $AgentsFile = $OverrideFile
}

$BeginPrefix = '<!-- BEGIN dev-pipeline constitution'
$EndPrefix = '<!-- END dev-pipeline constitution -->'

# install.sh 와 같은 마커 짝 검사를 설치 전에 수행한다.
$Content = if (Test-Path $AgentsFile) { Get-Content -Raw -Encoding utf8 $AgentsFile } else { '' }
$Kept = New-Object System.Collections.Generic.List[string]
$BlockKind = 0
foreach ($Line in ($Content -split "`r?`n")) {
    $BeginKind = 0
    $EndKind = 0
    if ($Line.StartsWith($BeginPrefix) -and ($Line -match '-->[ \t]*$')) { $BeginKind = 1 }
    elseif ($Line.TrimEnd() -ceq $EndPrefix) { $EndKind = 1 }
    elseif ($Line -cmatch '^<!-- BEGIN DEV-PIPELINE GLOBAL POLICY -->\s*$') { $BeginKind = 2 }
    elseif ($Line -cmatch '^<!-- END DEV-PIPELINE GLOBAL POLICY -->\s*$') { $EndKind = 2 }
    if ($BeginKind) {
        if ($BlockKind) { throw "오류: $AgentsFile 의 dev-pipeline 관리 블록이 겹칩니다." }
        $BlockKind = $BeginKind
    } elseif ($EndKind) {
        if ($BlockKind -ne $EndKind) { throw "오류: $AgentsFile 의 dev-pipeline 마커 짝이 잘못됐습니다." }
        $BlockKind = 0
    } elseif (-not $BlockKind) {
        $Kept.Add($Line)
    }
}
if ($BlockKind) { throw "오류: $AgentsFile 의 dev-pipeline 관리 블록이 닫히지 않았습니다." }
while ($Kept.Count -gt 0 -and $Kept[$Kept.Count - 1] -match '^\s*$') { $Kept.RemoveAt($Kept.Count - 1) }

# 1. 스킬 설치 — 유저 스킬 루트는 ~/.agents/skills
# install.sh 와 같이 skills/*/ 전체를 순회한다. 하나를 하드코딩하면 새 스킬이
# 추가될 때 Windows 경로만 조용히 뒤처진다(설치는 1개, 검증은 OK 출력).
New-Item -ItemType Directory -Force -Path $SkillsRoot | Out-Null
$SkillNames = @(Get-ChildItem -Directory (Join-Path $SrcDir 'skills') | ForEach-Object { $_.Name })
foreach ($Name in $SkillNames) {
    $Dest = Join-Path $SkillsRoot $Name
    if (Test-Path $Dest) { Remove-Item -Recurse -Force $Dest }
    Copy-Item -Recurse (Join-Path (Join-Path $SrcDir 'skills') $Name) $Dest
    Write-Host "[1/3] 스킬 설치 완료: $Dest"
}

# 1b. 커스텀 프롬프트 설치 — ~/.codex/prompts/*.md 는 /이름 커맨드가 된다
$PromptsDir = if ($env:CODEX_PROMPTS_DIR) { $env:CODEX_PROMPTS_DIR } else { Join-Path $HOME '.codex\prompts' }
New-Item -ItemType Directory -Force -Path $PromptsDir | Out-Null
$PromptNames = @(Get-ChildItem -File -Filter '*.md' (Join-Path $SrcDir 'prompts') | ForEach-Object { $_.Name })
foreach ($Name in $PromptNames) {
    Copy-Item -Force (Join-Path (Join-Path $SrcDir 'prompts') $Name) (Join-Path $PromptsDir $Name)
}
Write-Host "[1b/3] 프롬프트 설치 완료: $PromptsDir ($($PromptNames -join ', '))"

# 2. AGENTS.md 헌법 병합 — 기존 managed block 교체, 사용자 내용 보존
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $AgentsFile) | Out-Null
$Block = Get-Content -Raw -Encoding utf8 (Join-Path $SrcDir 'AGENTS.md')
$NewContent = if ($Kept.Count -gt 0) { ($Kept -join "`n") + "`n`n" + $Block } else { $Block }
[System.IO.File]::WriteAllText($AgentsFile, $NewContent, [System.Text.UTF8Encoding]::new($false))
Write-Host "[2/3] 헌법 병합 완료: $AgentsFile"

# 3. 검증 — 설치한 **모든** 스킬이 등록됐는지 개별 확인. 하나만 확인하면 나머지가
#    미인식돼도 통과하고, 그게 이 주석이 경고하는 조용한 실패다(install.sh 와 동일).
$CodexCmd = Get-Command codex -ErrorAction SilentlyContinue
if ($CodexCmd) {
    $Out = & codex debug prompt-input 2>$null | Out-String
    $Missing = @($SkillNames | Where-Object { $Out -notmatch ("{0}[\\/]SKILL\.md" -f [regex]::Escape($_)) })
    if ($Missing.Count -eq 0) {
        Write-Host "[3/3] 검증 OK: Codex가 모든 dev-pipeline 스킬을 등록했습니다 ($($SkillNames -join ', '))"
    } elseif ($SkillsRoot -ne $DefaultSkillsRoot) {
        Write-Warning "[3/3] 검증 강등: 비표준 스킬 루트($SkillsRoot)는 Codex 스캔 경로가 아닐 수 있습니다. 미등록: $($Missing -join ', ')"
    } else {
        Write-Error "[3/3] 검증 실패: Codex 스킬 목록에 다음이 없습니다 — $($Missing -join ', '). 'codex debug prompt-input' 출력의 Skill roots/skills 섹션을 확인하세요."
        exit 1
    }
} else {
    Write-Host "[3/3] 검증 생략: codex CLI 미발견 — 설치 후 'codex debug prompt-input' 출력에서 각 스킬의 SKILL.md 를 확인하세요"
}

Write-Host "완료. 새 Codex 세션에서 일반 작업과 H 작업의 실행 경로를 확인하세요."
