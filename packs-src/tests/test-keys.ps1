# Test helper: plays the part of a user pressing Ctrl+Alt+Shift+F11 when the app's self-test asks.
# Runs only on the GitHub Windows test machines.
$dir = 'C:\LioTestKeys'; $step = Join-Path $dir 'step.txt'
Add-Type -Name K -Namespace LioTestKeys -MemberDefinition '[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);'
function Press { foreach ($k in 0x11, 0x12, 0x10, 0x7A) { [LioTestKeys.K]::keybd_event([byte]$k, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 30 }
                 foreach ($k in 0x7A, 0x10, 0x12, 0x11) { [LioTestKeys.K]::keybd_event([byte]$k, 0, 2, [UIntPtr]::Zero); Start-Sleep -Milliseconds 30 } }
$end = (Get-Date).AddMinutes(25)
while ((Get-Date) -lt $end) {
    $s = Get-Content $step -Raw -ErrorAction SilentlyContinue
    if ($s -match 'press:(\d+)') { $n = $Matches[1]; Press; Set-Content $step "done:$n"; Add-Content (Join-Path $dir 'sender.log') "$(Get-Date -Format s) pressed for step $n" }
    Start-Sleep -Milliseconds 200
}
