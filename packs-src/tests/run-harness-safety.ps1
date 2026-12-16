<#
  run-harness-safety.ps1 - the trusted way to run test-harness-safety.ps1 (Linux, PowerShell 7.3 or later).

    pwsh -NoProfile -File packs-src/tests/run-harness-safety.ps1              # check, then run the harness
    pwsh -NoProfile -File packs-src/tests/run-harness-safety.ps1 -CheckOnly   # check only

  Before anything runs, the launcher checks four files STATICALLY (P0-S rules): test-harness-safety.ps1, the files it
  dot-sources (windows-compat/VoidCompat.Helpers.ps1, ../app/LioEngine.ps1) and the file those dot-source
  (lib/IsolationGuard.ps1). Every finding must match one reviewed exception in the table below by file, rule, enclosing
  function and the SHA-256 of the whole statement, and every exception must match exactly the number of times it lists;
  the pinned conditions (P1 Invoke-Tool, P2 racer) must hold. Anything else, a parse error or a missing file: REFUSED,
  exit code 3, and nothing is run.

  The harness is then run IN THIS PROCESS from the object that was checked (Get-Command ... -CommandType ExternalScript,
  whose ScriptBlock.Ast is what the rules read and what runs), never re-read by name. The launcher's own variables are
  private and its rule functions exist only while the check runs. The harness's exit code is passed through
  (0 all passed, 1 a test failed, 2 stopped).

  Limitations (also in the release decisions doc):
  - STATIC only. The rules read the code; they do not watch it run. Routes the rules do not see are not covered.
  - The dot-sourced files are re-read BY PATH when the harness loads them, after the check. Their hashes are compared
    again immediately before the launch, but a change between that comparison and the harness's own dot-source is NOT
    detected (no loader hook).
  - The run-time wrappers (P0-R) are not implemented here; Invoke-Tool keeps its documented check-to-use race.
  - Child processes the harness starts (the exceptions F7, P2) and code it compiles at run time (P-11 exceptions) are not
    checked by the launcher.
#>
[CmdletBinding()]
param([switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$private:launchCheckOnly = [bool]$CheckOnly
Remove-Variable -Name CheckOnly
$private:launchHere = $PSScriptRoot
$private:launchFiles = [ordered]@{
    'test-harness-safety.ps1' = 'test-harness-safety.ps1'
    'VoidCompat.Helpers.ps1'  = 'windows-compat/VoidCompat.Helpers.ps1'
    'LioEngine.ps1'           = '../app/LioEngine.ps1'
    'IsolationGuard.ps1'      = 'lib/IsolationGuard.ps1'
}
# The reviewed exceptions: File | Rule | enclosing function scope | SHA-256 of the whole statement | count | why
$private:launchExceptions = @(
    , @('X1',  'test-harness-safety.ps1', 'P-4',  '<script>',                            'eece05bdf1b17e5c4ff69eb26367e4bc78544bb585653fa12e40d13f7b8fb699', 1,  'Import-Module -Assembly of the already-loaded LocalAccounts assembly (fake Windows cmdlets for H2/H7)')
    , @('X2',  'test-harness-safety.ps1', 'P-5r', '<script>/R3-Canonical',               '2466bd8e0608e075fa2f3a5484d2c3aad041a4202ea8bde94f9008ca1d87748b', 1,  'R3 resolves an alias name to read its definition; runs nothing')
    , @('X3',  'test-harness-safety.ps1', 'P-5r', '<script>/Test-R3BareTool',            '508f5415aaba7a6392967bf94da27f73e2ee6d20481a08d83e96cef7602c934b', 1,  'R3 looks a bare tool name up to classify it; runs nothing')
    , @('X4',  'test-harness-safety.ps1', 'P-5r', '<script>/Get-R3Opaque',               'cebbbbf58e69dc024b439b1b068e2faabd43e1a8c17e73f92c7f3e078939fd71', 1,  'R3b looks invoked names up to classify them; runs nothing')
    , @('X5',  'test-harness-safety.ps1', 'P-8',  '<script>/Test-R3FileTypeIL',          '27d3bbdb4bd3894d20088f90269f9c0b46ea41fd31af68660305d9cfd1283e75', 1,  'R3d resolves an IL token through the reflection Module of a reviewed type; invokes nothing')
    , @('X6',  'test-harness-safety.ps1', 'P-8',  '<script>/Get-R3ILText',               '123faea637474cda41bc8dc86dda3c67121cae7ab00a68a39fb9a7df42bc4855', 1,  'R3d reads the reflection Module of a method to name IL operands; invokes nothing')
    , @('X7',  'test-harness-safety.ps1', 'P-10', '<script>/Get-R3AcceleratorMap',       'd7d46fa97caea30b37d51cb5c1e0f290430d0754a63b54dcb7713a79b56b9894', 1,  'R3d reads the type accelerator table (to check type names); changes nothing')
    , @('X9a', 'test-harness-safety.ps1', 'K1',   '<script>',                            'cf2ccb4feb9178c7f7c4c7b50d1a0d4fff6953ed372556ab6991281ed127b2dd', 10, 'H3 Marshal SizeOf/OffsetOf of the helper''s structures (layout check)')
    , @('X9b', 'test-harness-safety.ps1', 'K3',   '<script>',                            'cf2ccb4feb9178c7f7c4c7b50d1a0d4fff6953ed372556ab6991281ed127b2dd', 10, 'the same statement: [type] conversions of the structure types')
    , @('X9c', 'test-harness-safety.ps1', 'P-9r', '<script>',                            'cf2ccb4feb9178c7f7c4c7b50d1a0d4fff6953ed372556ab6991281ed127b2dd', 10, 'the same statement: [type] values')
    , @('X10a','test-harness-safety.ps1', 'K2',   '<script>/Test-R3TypeIdentityOnce',    '434cef15a6c1ff403ef1ab6bc26ee9f79822eaf3c56ea74744b5ed0f899bb3ff', 1,  'R3d resolves a recorded type name (-as [type]) to check its identity; constructs nothing')
    , @('X10b','test-harness-safety.ps1', 'P-9r', '<script>/Test-R3TypeIdentityOnce',    '434cef15a6c1ff403ef1ab6bc26ee9f79822eaf3c56ea74744b5ed0f899bb3ff', 1,  'the same statement')
    , @('X11', 'test-harness-safety.ps1', 'P-8',  '<script>/Test-R3CompilerTypeShape',   '6fb75423605ab010c9794f5c540c372ebed655168d0b66eb35624c05ecc121a1', 1,  'R3d (7.3.12 compiler types) resolves the constructor''s call token through the reflection Module; invokes nothing')
    , @('X12', 'test-harness-safety.ps1', 'P-8',  '<script>/Test-R3CompilerTypeShape',   'e13a4ed224b98be5023f1f5580958cd3fe410cedb53862b0f369c0c0d4e72858', 1,  'the same, for the Version field token; reads nothing else')
    , @('X13', 'test-harness-safety.ps1', 'P-11', '<script>/Invoke-Run',                 '7f3dc343c4f4a6f16162e26f0b14db52db1f6657c1a603ab460d6aaf94a47b4a', 1,  'the generated report proxy (route R5): NOT checked by the launcher')
    , @('X14', 'test-harness-safety.ps1', 'P-11', '<script>/Convert-GhIf',               '8a4b38b534c389a60491c6b16c419033bcf1436b06797efe6aabc1172d739499', 1,  'a workflow condition compiled from restricted characters: NOT checked by the launcher')
    , @('P1a', 'test-harness-safety.ps1', 'P-9',  '<script>/Invoke-Tool',                '975faff5dcae7ba21d1758562f070cb3394720feba96ef4027fb6b37e1e8947c', 1,  'Invoke-Tool: the ProcessStartInfo of an allowlisted tool (whole function pinned, condition C1)')
    , @('P1b', 'test-harness-safety.ps1', 'P-9',  '<script>/Invoke-Tool',                '41f8f77857a824a18133998039362b41434251533525018a562a6799dc0253b1', 1,  'Invoke-Tool: Process.Start of that tool (condition C1)')
    , @('P2a', 'test-harness-safety.ps1', 'P-9',  '<script>',                            'a16c709c6458829b9483b76c35680b647177e373d212dd43e213a5cf40b96466', 1,  'L6 racer: ProcessStartInfo of /usr/bin/bash (conditions C2, C3)')
    , @('P2b', 'test-harness-safety.ps1', 'P-9',  '<script>',                            '1f9cbcd619aebbe59635f806bf250d5edd113b28ef55a1c2af35215ac9094d3c', 1,  'L6 racer: Process.Start of it (conditions C2, C3)')
    , @('F7a', 'test-harness-safety.ps1', 'P-9',  '<script>',                            '708e8a1297c5a546d509b40061f40cc939b9d09b94d3f7339c956d6dd33a5899', 1,  'a child pwsh ($Pwsh, this PowerShell): its ProcessStartInfo; the child is NOT checked by the launcher')
    , @('F7b', 'test-harness-safety.ps1', 'P-9',  '<script>',                            '4b3b08e96dcb8d1572ef4fabe16914c4cd7a47d6bf1daf2f79473fe695b6ee1d', 1,  'that child pwsh: Process.Start')
    , @('F7c', 'test-harness-safety.ps1', 'P-9',  '<script>/Invoke-GateRun',             '708e8a1297c5a546d509b40061f40cc939b9d09b94d3f7339c956d6dd33a5899', 1,  'a child pwsh for a gate run: ProcessStartInfo (child NOT checked)')
    , @('F7d', 'test-harness-safety.ps1', 'P-9',  '<script>/Invoke-GateRun',             '4b3b08e96dcb8d1572ef4fabe16914c4cd7a47d6bf1daf2f79473fe695b6ee1d', 1,  'that child: Process.Start')
    , @('F7e', 'test-harness-safety.ps1', 'P-9',  '<script>/Invoke-RunBlock',            '708e8a1297c5a546d509b40061f40cc939b9d09b94d3f7339c956d6dd33a5899', 1,  'a child pwsh for a workflow block: ProcessStartInfo (child NOT checked)')
    , @('F7f', 'test-harness-safety.ps1', 'P-9',  '<script>/Invoke-RunBlock',            '4b3b08e96dcb8d1572ef4fabe16914c4cd7a47d6bf1daf2f79473fe695b6ee1d', 1,  'that child: Process.Start')
    , @('H1',  'VoidCompat.Helpers.ps1',  'P-12', '<script>/Invoke-VoidV1Validate',      '5c6bbd6670477cab7dff37e841d31381c5bb00a19a22319b91dd0987dbe2bf60', 1,  'the v1 validator in Windows PowerShell (Windows only; NOT TESTED; never reached on Linux)')
)
# Dot-sources: every one in the four files must be one of these (file | scope | statement SHA-256)
$private:launchDotSources = @(
    , @('test-harness-safety.ps1', '<script>',            '2793930ab1ad0bfd573a97e056be6384c06399116c58b297f472d183cb0237db', '. (Join-Path $here ''../app/LioEngine.ps1'')')
    , @('test-harness-safety.ps1', '<script>',            '3a43d44fe92bd8a814631030ec116eee2f8843f9afd315a3bc1f9d292598c8c4', '. $helpers (windows-compat/VoidCompat.Helpers.ps1)')
    , @('test-harness-safety.ps1', '<script>/Invoke-Run', '7f3dc343c4f4a6f16162e26f0b14db52db1f6657c1a603ab460d6aaf94a47b4a', 'the report proxy (X13)')
    , @('VoidCompat.Helpers.ps1',  '<script>',            'b3fbc4e0c3eb2837d572a8ad078621c7dfd062dbb2d7c4ad01c1166619aa37f1', '. lib/IsolationGuard.ps1')
)
# Pinned conditions
$private:launchInvokeToolSha = '61bf1f2dd6b965222072b4821ca29e3d0344ee5b0ae834946d8e4091b080159d'   # C1: the whole Invoke-Tool function
$private:launchRacerArgsSha  = 'b51ed896add71fa2f87ce52cc52f48ece3b59ff19866c408a2f2d050df44f555'                                                            # C2: the argument loop right after P2a
$private:launchRacerTextSha  = 'f369f493f0b3527b9575b0809c86f1491ddeb13e489d50d1a7783669167f020c'   # C3: $racerText, a script-level statement

$private:launchResult = & {
    param($Here, $Files, $Exceptions, $DotSources, $InvokeToolSha, $RacerArgsSha, $RacerTextSha)
    # ======================= P0-S rule engine (reviewed; exists only while this check runs) (every rule returns findings with the statement and scope they sit in) ===============
    $L = 'System.Management.Automation.Language'
    $P0Deny = @('Import-Module', 'New-Module', 'Get-Module', 'Remove-Module', 'Test-ModuleManifest', 'Invoke-Expression', 'Start-Job',
        'Start-ThreadJob', 'Invoke-Command', 'New-PSSession', 'Enter-PSSession', 'Import-PSSession', 'Set-Alias', 'New-Alias', 'Get-Alias',
        'Import-Alias', 'New-PSDrive', 'Start-Process')
    # P-5r: a Get-Command name may not resolve to one of these (the denied commands, the item cmdlets and readers that the run-time
    # design wraps, and PowerShell itself)
    $P5Protected = @($P0Deny + @('Set-Item', 'New-Item', 'Copy-Item', 'Move-Item', 'Rename-Item', 'Clear-Item', 'Get-Item', 'Get-ChildItem',
        'Get-Command', 'pwsh', 'powershell', 'pwsh.exe', 'powershell.exe'))
    $P8Members = '^(SessionState|SessionStateProxy|PSVariable|InvokeCommand|Runspace|RunspacePool|GetScriptBlock|NewBoundScriptBlock|NewScriptBlock|InvokeScript|InvokeWithContext|ResolvedCommand|ReferencedCommand|CreateInstance|InvokeMember|Module|NestedModules|ExportedCommands|ExportedCmdlets)$'
    $P9Types = @('System.Management.Automation.PowerShell', 'System.Management.Automation.PSModuleInfo', 'System.Management.Automation.Runspaces.*',
        'System.Management.Automation.RunspaceFactory', 'System.Management.Automation.SessionState', 'System.Management.Automation.EngineIntrinsics',
        'System.Management.Automation.CommandInvocationIntrinsics', 'System.Activator', 'System.Management.Automation.CmdletInfo',
        'System.Management.Automation.AliasInfo', 'System.Management.Automation.FunctionInfo', 'System.Management.Automation.CommandInfo',
        'System.Diagnostics.Process', 'System.Diagnostics.ProcessStartInfo')
    $P9rRun = '^(Invoke|InvokeMember|InvokeReturnAsIs|InvokeWithContext|CreateInstance|CreateInstanceFrom|CreateInstanceAndUnwrap|SetValue|DynamicInvoke|CreateDelegate|GetFunctionPointer|GetDelegateForFunctionPointer|Load|LoadFrom|LoadFile|UnsafeLoadFrom|LoadWithPartialName|ReflectionOnlyLoad|ReflectionOnlyLoadFrom|LoadFromAssemblyPath|LoadFromAssemblyName|LoadFromStream|LoadFromNativeImagePath|DefineDynamicAssembly|DefineDynamicModule|DefineType|DefineMethod|GetILGenerator|Emit|InvokeScript|SetField|SetProperty)$'
    $P10Strings = '(?i)System\.Management\.Automation\.PowerShell|PSModuleInfo|RunspaceFactory|\.Runspaces\.|InitialSessionState|TypeAccelerators|CmdletInfo'
    $P0Alias = @{}; foreach ($a in Get-Alias) { $P0Alias[$a.Name.ToLowerInvariant()] = ([string]$a.Definition -replace '^.*\\', '') }

    function Resolve-P0Name([string]$n) {
        if (-not $n) { return $null }; $b = $n -replace '^.*\\', ''; $hop = 0
        while ($P0Alias.ContainsKey($b.ToLowerInvariant()) -and $hop++ -lt 8) { $b = $P0Alias[$b.ToLowerInvariant()] }; $b
    }
    function Resolve-P0Type([string]$tn) { try { [System.Management.Automation.PSTypeName]::new($tn).Type } catch { $null } }
    function Get-P0TypeParts($tn) {   # a type name and everything inside it: array element types, generic base and arguments, recursively
        if ($null -eq $tn) { return }; $tn
        if ($tn -is [System.Management.Automation.Language.ArrayTypeName]) { Get-P0TypeParts $tn.ElementType }
        elseif ($tn -is [System.Management.Automation.Language.GenericTypeName]) { Get-P0TypeParts $tn.TypeName; foreach ($g in $tn.GenericArguments) { Get-P0TypeParts $g } }
    }
    function Test-P0Scalar($tn) { $tn -isnot [System.Management.Automation.Language.ArrayTypeName] -and $tn -isnot [System.Management.Automation.Language.GenericTypeName] }
    function Get-P0LeafNames($tn) { foreach ($p in Get-P0TypeParts $tn) { if (Test-P0Scalar $p) { $t = Resolve-P0Type $p.FullName; if ($t) { $t.FullName } else { $p.FullName } } } }
    function Test-P0SystemType($tn) { foreach ($n in Get-P0LeafNames $tn) { if ($n -match '^(System\.)?Type$') { return $true } }; $false }
    function Test-P0Reflection($tn) { foreach ($n in Get-P0LeafNames $tn) { if ($n -match '^(System\.)?Type$' -or $n -like 'System.Reflection.*') { return $true } }; $false }
    function Get-P0Listed($tn) { foreach ($n in Get-P0LeafNames $tn) { foreach ($b in $P9Types) { if ($n -like $b) { return $n } } }; $null }
    function Test-P0ConstName($x) { $x -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $x.StringConstantType -ne 'BareWord' -and $x.Value -notmatch ',' }
    function Test-P0Flags($x) { $x -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $x.StringConstantType -ne 'BareWord' -and $x.Value.Trim() -and @($x.Value -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -notin 'Public', 'NonPublic', 'Instance', 'Static', 'DeclaredOnly' }).Count -eq 0 }
    function Get-P0Scope($n) { $s = @(); $p = $n.Parent; while ($p) { if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $s = @($p.Name) + $s }; $p = $p.Parent }; '<script>' + $(if ($s) { '/' + ($s -join '/') }) }
    function Get-P0Stmt($n) { $p = $n; while ($p -and -not ($p -is [System.Management.Automation.Language.StatementAst] -and ($p.Parent -is [System.Management.Automation.Language.StatementBlockAst] -or $p.Parent -is [System.Management.Automation.Language.NamedBlockAst]))) { $p = $p.Parent }; if ($p) { $p } else { $n } }
    function Get-P0Sha([string]$s) { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($s))).ToLowerInvariant() }

    function Get-P0Findings($Ast, [string]$File) {
        $out = [System.Collections.Generic.List[object]]::new()
        $add = { param($rule, $node, $what) $st = Get-P0Stmt $node; $out.Add([pscustomobject]@{ File = $File; Rule = $rule; What = $what; Line = $node.Extent.StartLineNumber; Scope = (Get-P0Scope $node); Stmt = $st; Node = $node }) }
        foreach ($sb in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ScriptBlockAst] }, $true)) {
            if ($sb.UsingStatements.Count) { & $add 'P-2' $sb.UsingStatements[0] 'a using statement' }
            if ($sb.ScriptRequirements) { & $add 'P-3' $sb '#Requires' } }
        foreach ($td in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TypeDefinitionAst] }, $true)) { & $add 'P-2b' $td "a class or enum definition ($($td.Name))" }
        foreach ($c in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $nm = $c.GetCommandName(); $r = Resolve-P0Name $nm
            if ($r) {
                if ($P0Deny -contains $r) { & $add 'P-4' $c "prohibited command $r" }
                if ($r -eq 'ForEach-Object' -and @($c.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName.Length -ge 2 -and 'Parallel'.StartsWith($_.ParameterName, 'OrdinalIgnoreCase') }).Count) { & $add 'P-4' $c 'ForEach-Object -Parallel' }
                if ($r -in 'pwsh', 'powershell', 'pwsh.exe', 'powershell.exe') { & $add 'P-12' $c 'a PowerShell process by name' }
                if ($r -eq 'Get-Command') { $why = Test-P0GetCommand $c; if ($why) { & $add 'P-5r' $c "Get-Command: $why" } }
                if ($r -eq 'New-Object') { $tn = @($c.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] })[0]
                    if ($tn -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { & $add 'P-9' $c 'New-Object with a computed type' }
                    else { $tt = Resolve-P0Type $tn.Value; $full = if ($tt) { $tt.FullName } else { $tn.Value }
                        if (@($P9Types | Where-Object { $full -like $_ }).Count -or $full -match '^(System\.)?Type$' -or $full -like 'System.Reflection.*' -or $full -eq 'System.Management.Automation.ScriptBlock') { & $add 'P-9' $c "New-Object $full" } } }
                if ($r -in 'ForEach-Object') { $why = Test-P0ForEachMember $c; if ($why) { & $add 'P-9r' $c $why } } }
            foreach ($x in $c.CommandElements) { if ($x -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $x.Value -match '(?i)^(Microsoft\.PowerShell\.Core\\)?alias::|^alias:') { & $add 'P-7' $x 'an Alias provider path' } } }
        foreach ($m in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] }, $true)) {
            if ($m.Member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { & $add 'P-8' $m 'a computed member name'; continue }
            $mv = $m.Member.Value
            if ($mv -match $P8Members) { & $add 'P-8' $m "member .$mv" }
            if ($mv -match $P9rRun) { & $add 'P-9r' $m "member .$mv runs, creates or loads code" }
            if ($m -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $mv -in 'ForEach', 'Where' -and @($m.Arguments).Count -and $m.Arguments[0] -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) { & $add 'P-9r' $m ".$mv by member name" }
            if ($m.Static -and $m.Expression -isnot [System.Management.Automation.Language.TypeExpressionAst]) { & $add 'K1' $m 'a static member of a computed type' }
            if ($m.Static -and $m.Expression -is [System.Management.Automation.Language.TypeExpressionAst] -and $mv -eq 'Create' -and (Resolve-P0Type $m.Expression.TypeName.FullName) -eq [scriptblock]) { & $add 'P-11' $m '[scriptblock]::Create' } }
        foreach ($v in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -match '(?i)^(global:|script:|local:)?ExecutionContext$' }, $true)) { & $add 'P-8' $v '$ExecutionContext' }
        foreach ($t in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TypeExpressionAst] -or $n -is [System.Management.Automation.Language.TypeConstraintAst] }, $true)) {
            $tn = $t.TypeName; $p = $t.Parent
            $listed = Get-P0Listed $tn; if ($listed) { & $add 'P-9' $t "type $listed" }
            if (Test-P0Reflection $tn) {
                $scalar = Test-P0Scalar $tn; $ok = $false
                if ($p -is [System.Management.Automation.Language.BinaryExpressionAst] -and [object]::ReferenceEquals($p.Right, $t) -and $p.Operator -in 'Is', 'IsNot') { $ok = $true }
                elseif ($scalar -and $t -is [System.Management.Automation.Language.TypeConstraintAst] -and $p -is [System.Management.Automation.Language.ConvertExpressionAst] -and (Resolve-P0Type $tn.FullName) -eq [System.Reflection.BindingFlags] -and (Test-P0Flags $p.Child)) { $ok = $true }
                elseif ($scalar -and $t -is [System.Management.Automation.Language.TypeExpressionAst] -and (Resolve-P0Type $tn.FullName) -eq [System.Reflection.Emit.OpCodes] -and $p -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and -not $p.Static -and [object]::ReferenceEquals($p.Expression, $t) -and $p.Member.Value -ceq 'GetFields' -and @($p.Arguments).Count -eq 1 -and $p.Arguments[0] -is [System.Management.Automation.Language.ConvertExpressionAst] -and (Resolve-P0Type $p.Arguments[0].Type.TypeName.FullName) -eq [System.Reflection.BindingFlags] -and (Test-P0Flags $p.Arguments[0].Child)) { $ok = $true }
                elseif ($scalar -and $p -is [System.Management.Automation.Language.BinaryExpressionAst] -and [object]::ReferenceEquals($p.Right, $t) -and $p.Operator -eq 'As' -and (Test-P0ConstName $p.Left)) { $ok = $true }
                if (-not $ok) { & $add 'P-9r' $t "reflection type [$($tn.FullName)] outside the allowed forms" } }
            # K3: a conversion to (or a constraint of) a System.Type form, unless a plain [type] of a constant, comma-free name
            if ($t -is [System.Management.Automation.Language.TypeConstraintAst] -and (Test-P0SystemType $tn)) {
                if ($p -is [System.Management.Automation.Language.ConvertExpressionAst]) { if (-not ((Test-P0Scalar $tn) -and (Test-P0ConstName $p.Child))) { & $add 'K3' $p "conversion to [$($tn.FullName)]" } }
                else { & $add 'K3' $t "a [$($tn.FullName)] type constraint" } } }
        # K2: -as to a System.Type form, unless a plain [type] with a constant, comma-free name on the left
        foreach ($b in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.BinaryExpressionAst] -and $n.Operator -eq 'As' }, $true)) {
            if ($b.Right -isnot [System.Management.Automation.Language.TypeExpressionAst]) { & $add 'K2' $b '-as with a computed type'; continue }
            if ((Test-P0SystemType $b.Right.TypeName) -and -not ((Test-P0Scalar $b.Right.TypeName) -and (Test-P0ConstName $b.Left))) { & $add 'K2' $b "-as [$($b.Right.TypeName.FullName)]" } }
        foreach ($s in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -match $P10Strings }, $true)) { & $add 'P-10' $s 'a string naming a PowerShell API type' }
        return $out
    }
    function Test-P0GetCommand($c) {   # P-5r; returns the reasons, or $null
        $why = [System.Collections.Generic.List[string]]::new(); $els = @($c.CommandElements | Select-Object -Skip 1); $names = @(); $ct = $null
        if ($c.Parent -is [System.Management.Automation.Language.PipelineAst] -and $c.Parent.PipelineElements.IndexOf($c) -gt 0) { $why.Add('names from the pipeline') }
        $known = 'Name', 'CommandType', 'Module', 'FullyQualifiedModule', 'Verb', 'Noun', 'ParameterName', 'ParameterType', 'ListImported', 'All', 'ShowCommandInfo', 'TotalCount', 'Syntax', 'ArgumentList', 'ErrorAction', 'ErrorVariable', 'OutVariable', 'OutBuffer', 'UseFuzzyMatching', 'UseAbbreviationExpansion', 'FuzzyMinimumDistance'
        $refused = 'Module', 'FullyQualifiedModule', 'Verb', 'Noun', 'ParameterName', 'ParameterType', 'ListImported', 'All', 'ShowCommandInfo', 'UseFuzzyMatching', 'UseAbbreviationExpansion', 'FuzzyMinimumDistance'
        for ($q = 0; $q -lt $els.Count; $q++) { $x = $els[$q]
            if ($x -is [System.Management.Automation.Language.VariableExpressionAst] -and $x.Splatted) { $why.Add('splatting'); continue }
            if ($x -is [System.Management.Automation.Language.CommandParameterAst]) {
                $full = @($known | Where-Object { $_.StartsWith($x.ParameterName, 'OrdinalIgnoreCase') })
                if ($full.Count -ne 1) { $why.Add("parameter -$($x.ParameterName)"); continue }
                $arg = $x.Argument; $sw = $full[0] -in 'ListImported', 'All', 'ShowCommandInfo', 'Syntax', 'UseFuzzyMatching', 'UseAbbreviationExpansion'
                if (-not $arg -and -not $sw) { $arg = $els[$q + 1]; $q++ }
                if ($full[0] -eq 'Name') { $names += , $arg }
                elseif ($full[0] -eq 'CommandType') { $ct = $arg; if ($arg -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or $arg.Value -notin 'Function', 'Filter', 'Application', 'Cmdlet') { $why.Add('a -CommandType other than one constant Function, Filter, Application or Cmdlet') } }
                elseif ($full[0] -in $refused) { $why.Add("-$($full[0])") } }
            elseif ($names.Count -eq 0) { $names += , $x } else { $why.Add('an extra positional argument') } }
        if ($names.Count -eq 0 -and -not ($ct -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $ct.Value -in 'Function', 'Filter')) { $why.Add('no name') }
        foreach ($n in $names) { foreach ($v in $(if ($n -is [System.Management.Automation.Language.ArrayLiteralAst]) { @($n.Elements) } else { @($n) })) {
            if ($v -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { $why.Add('a computed name'); continue }
            if ($v.Value -match '[*?\[\]/]') { $why.Add('a wildcard or path in the name'); continue }
            if ($P5Protected -contains (Resolve-P0Name $v.Value)) { $why.Add("a protected command ($($v.Value))") } } }
        if ($why.Count) { ($why | Select-Object -Unique) -join '; ' } else { $null }
    }
    function Test-P0ForEachMember($c) {   # P-9r-3: ForEach-Object with a member name that is computed or runs code
        $els = @($c.CommandElements | Select-Object -Skip 1); $mn = $null
        for ($i = 0; $i -lt $els.Count; $i++) { $e = $els[$i]
            if ($e -is [System.Management.Automation.Language.CommandParameterAst]) {
                if ($e.ParameterName.Length -ge 1 -and 'MemberName'.StartsWith($e.ParameterName, 'OrdinalIgnoreCase')) { $mn = if ($e.Argument) { $e.Argument } else { $els[$i + 1] }; break }
                if (-not $e.Argument -and $e.ParameterName -match '^(ArgumentList|InputObject|ThrottleLimit|TimeoutSeconds|Begin|Process|End|RemainingScripts)$') { $i++ }
                continue }
            if ($e -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) { $mn = $e }; break }
        if (-not $mn) { return $null }
        if ($mn -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { return 'ForEach-Object with a computed member name' }
        if ($mn.Value -match $P9rRun) { return "ForEach-Object member $($mn.Value) runs code" }
        $null
    }

    $refuse = [System.Collections.Generic.List[string]]::new(); $hashes = [ordered]@{}; $info = $null; $asts = [ordered]@{}
    foreach ($k in $Files.Keys) {
        $p = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($Here, $Files[$k]))
        if (-not [System.IO.File]::Exists($p)) { $refuse.Add("${k}: $p does not exist"); continue }
        if ($k -eq 'test-harness-safety.ps1') {
            # the object that will run: loaded once; its Ast is what is checked and what runs
            try { $info = Get-Command -Name $p -CommandType ExternalScript -ErrorAction Stop } catch { $refuse.Add("${k}: could not be loaded ($($_.Exception.Message))"); continue }
            try { $ast = $info.ScriptBlock.Ast } catch { $refuse.Add("${k}: could not be parsed ($($_.Exception.Message))"); continue }
            $text = $ast.Extent.Text
        } else {
            $text = [System.IO.File]::ReadAllText($p); $pe = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$pe)
            if ($pe.Count) { $refuse.Add("${k}: $($pe.Count) parse error(s), first: line $($pe[0].Extent.StartLineNumber) $($pe[0].Message)"); continue }
        }
        $hashes[$k] = @{ Path = $p; Sha = (Get-P0Sha $text) }; $asts[$k] = $ast
    }
    if ($refuse.Count) { return @{ Ok = $false; Refuse = $refuse; Accepted = @(); Hashes = $hashes } }
    $seen = @{}; $accepted = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $asts.Keys) {
        foreach ($f in @(Get-P0Findings $asts[$k] $k)) {
            $sha = Get-P0Sha $f.Stmt.Extent.Text
            $m = @($Exceptions | Where-Object { $_[1] -ceq $k -and $_[2] -ceq $f.Rule -and $_[3] -ceq $f.Scope -and $_[4] -ceq $sha })
            if ($m.Count -ne 1) { $refuse.Add("$k line $($f.Line) $($f.Rule) in $($f.Scope): $($f.What) (statement sha256 $sha) is not a reviewed exception"); continue }
            $seen[$m[0][0]] = 1 + [int]$seen[$m[0][0]]
        }
        foreach ($c in $asts[$k].FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.InvocationOperator -eq 'Dot' }, $true)) {
            $sh = Get-P0Sha (Get-P0Stmt $c).Extent.Text; $sc = Get-P0Scope $c
            if (@($DotSources | Where-Object { $_[0] -ceq $k -and $_[1] -ceq $sc -and $_[2] -ceq $sh }).Count -ne 1) { $refuse.Add("$k line $($c.Extent.StartLineNumber): a dot-source that is not reviewed ($($c.Extent.Text))") }
        }
    }
    foreach ($e in $Exceptions) {
        $n = [int]$seen[$e[0]]
        if ($n -ne $e[5]) { $refuse.Add("exception $($e[0]) ($($e[1]) $($e[2]) in $($e[3])) matched $n time(s), reviewed for exactly $($e[5])") } else { $accepted.Add("$($e[0]) x$n $($e[2]) $($e[3]): $($e[6])") }
    }
    # C1: the whole Invoke-Tool function, exactly once
    $h = $asts['test-harness-safety.ps1']
    $it = @($h.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Tool' }, $true))
    if ($it.Count -ne 1 -or (Get-P0Sha $it[0].Extent.Text) -cne $InvokeToolSha) { $refuse.Add("C1: Invoke-Tool is not the reviewed function (sha256 $InvokeToolSha, exactly one definition)") }
    # C2: the statement right after P2a is the reviewed argument loop; C3: $racerText is the reviewed script-level statement
    $p2aSha = ''; foreach ($e in $Exceptions) { if ($e[0] -ceq 'P2a') { $p2aSha = $e[4] } }
    $p2a = @($h.FindAll({ param($n) $n -is [System.Management.Automation.Language.StatementAst] -and (Get-P0Sha $n.Extent.Text) -ceq $p2aSha }, $true))
    $nx = if ($p2a.Count -eq 1 -and $p2a[0].Parent -is [System.Management.Automation.Language.StatementBlockAst]) { $i = $p2a[0].Parent.Statements.IndexOf($p2a[0]); if ($i -ge 0 -and $i + 1 -lt $p2a[0].Parent.Statements.Count) { $p2a[0].Parent.Statements[$i + 1] } }
    if (-not $nx -or (Get-P0Sha $nx.Extent.Text) -cne $RacerArgsSha) { $refuse.Add('C2: the statement after P2a is not the reviewed racer argument loop') }
    if (@($h.EndBlock.Statements | Where-Object { (Get-P0Sha $_.Extent.Text) -ceq $RacerTextSha }).Count -ne 1) { $refuse.Add('C3: $racerText is not exactly one reviewed script-level statement') }
    return @{ Ok = ($refuse.Count -eq 0); Refuse = $refuse; Accepted = $accepted; Hashes = $hashes; Info = $info }
} $private:launchHere $private:launchFiles $private:launchExceptions $private:launchDotSources $private:launchInvokeToolSha $private:launchRacerArgsSha $private:launchRacerTextSha

foreach ($private:k in $private:launchResult.Hashes.Keys) { Write-Host ("launcher: {0,-24} sha256 {1}" -f $private:k, $private:launchResult.Hashes[$private:k].Sha) }
if (-not $private:launchResult.Ok) {
    foreach ($private:r in $private:launchResult.Refuse) { Write-Host "launcher: REFUSED  $private:r" }
    Write-Host 'launcher: REFUSED - nothing was run.'
    exit 3
}
foreach ($private:a in $private:launchResult.Accepted) { Write-Host "launcher: exception $private:a" }
Write-Host "launcher: ACCEPTED - $(@($private:launchResult.Accepted).Count) reviewed exceptions, each matched exactly; conditions C1-C3 hold."
if ($private:launchCheckOnly) { exit 0 }
# the dot-sourced files once more, immediately before the launch (a change after this is NOT detected; see Limitations)
foreach ($private:k in $private:launchResult.Hashes.Keys) {
    if ($private:k -eq 'test-harness-safety.ps1') { continue }
    $private:h = $private:launchResult.Hashes[$private:k]
    $private:now = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes([System.IO.File]::ReadAllText($private:h.Path)))).ToLowerInvariant()
    if ($private:now -cne $private:h.Sha) { Write-Host "launcher: REFUSED  $private:k changed after it was checked - nothing was run."; exit 3 }
}
$private:launchInfo = $private:launchResult.Info
Remove-Variable -Name launchResult, launchExceptions, launchDotSources, launchFiles -Scope Private
& $private:launchInfo
exit $LASTEXITCODE
