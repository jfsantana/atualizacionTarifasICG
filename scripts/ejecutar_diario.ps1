<#
 Archivo : scripts\ejecutar_diario.ps1
 Autor   : Jesus Santana
 Fecha   : 2026-12-21
 Que hace: Lo lanza el Programador de tareas (00:01 y al encender el equipo). Ejecuta
           GH_SP_TARIFAS_EJECUTAR_DIARIO con autenticacion Windows y, si termina en ERROR
           (o no puede conectar), AVISA: correo SMTP si esta configurado, y siempre Visor
           de eventos (origen GH_Tarifas) + archivo %ProgramData%\GH_Tarifas\avisos.log.
 Seguridad: sin secretos en el repositorio. La configuracion SMTP vive FUERA del repo, en
           %ProgramData%\GH_Tarifas\smtp.json  {"host":"","port":587,"ssl":true,"from":"","usuario":""}
           y la clave (si hace falta) en %ProgramData%\GH_Tarifas\smtp.cred (Export-Clixml, cifrada
           por Windows para la cuenta que corre la tarea). Destinatarios: UPDATE_TARIFA_CONFIG.CORREO_DESTINATARIOS.
 Codigos de salida: 0 OK / ya ejecutada | 1 ERROR | 2 omitida (otra corrida en curso) | 9 no se pudo conectar.
#>
param(
    [string]$Servidor = 'localhost\SQL_LOCAL_JSANTA',
    [string]$Base     = 'GESTION_RECREO',
    [ValidateSet('','PROGRAMADO','RECUPERACION','MANUAL')][string]$Disparo = ''
)
$ErrorActionPreference = 'Stop'
$dirAv = Join-Path $env:ProgramData 'GH_Tarifas'
New-Item -ItemType Directory -Force $dirAv | Out-Null
$logAv = Join-Path $dirAv 'avisos.log'

function Invoke-Sql([string]$q) {
    $r = & sqlcmd -S $Servidor -E -C -d $Base -h -1 -W -b -f 65001 -Q "SET NOCOUNT ON; $q" 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($r | Out-String) }
    ($r | Out-String).Trim()
}

function Send-Aviso([string]$asunto, [string]$cuerpo) {
    Add-Content -Path $logAv -Value ("{0:s} | {1} | {2}" -f (Get-Date), $asunto, ($cuerpo -replace '\s+', ' ')) -Encoding UTF8
    try {
        if (-not [System.Diagnostics.EventLog]::SourceExists('GH_Tarifas')) { New-EventLog -LogName Application -Source 'GH_Tarifas' }
        Write-EventLog -LogName Application -Source 'GH_Tarifas' -EntryType Error -EventId 5001 -Message ($asunto + "`n" + $cuerpo)
    } catch { }   # crear el origen requiere administrador; el archivo de avisos siempre queda
    try {
        $cfgF = Join-Path $dirAv 'smtp.json'
        if (-not (Test-Path $cfgF)) { return }
        $cfg = Get-Content $cfgF -Raw | ConvertFrom-Json
        $para = (Invoke-Sql "SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'CORREO_DESTINATARIOS'") -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        if (-not $para -or -not $cfg.host) { return }
        $p = @{ SmtpServer = $cfg.host; Port = [int]$cfg.port; From = $cfg.from; To = $para; Subject = $asunto; Body = $cuerpo; Encoding = [Text.Encoding]::UTF8 }
        if ($cfg.ssl) { $p.UseSsl = $true }
        $credF = Join-Path $dirAv 'smtp.cred'
        if (Test-Path $credF) { $p.Credential = Import-Clixml $credF }
        Send-MailMessage @p
    } catch { Add-Content -Path $logAv -Value ("{0:s} | no se pudo enviar el correo: {1}" -f (Get-Date), $_.Exception.Message) -Encoding UTF8 }
}

try {
    $arg = if ($Disparo) { "'$Disparo'" } else { 'NULL' }
    $sal = Invoke-Sql "DECLARE @id int, @rc int; EXEC @rc = dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO @Disparo = $arg, @IdEjecucion = @id OUTPUT; SELECT CONCAT(@rc, '|', ISNULL(@id, 0));"
    $rc, $id = ($sal.Split("`n")[-1]).Trim().Split('|')
    $rc = [int]$rc; $id = [int]$id
} catch {
    Send-Aviso "GH Tarifas: NO SE PUDO EJECUTAR el proceso diario" ("No se pudo conectar o ejecutar en $Servidor/$Base. Detalle: " + $_.Exception.Message)
    exit 9
}

if ($rc -eq 1) {
    $det = Invoke-Sql "SELECT CONCAT(FECHA_OPERACION, ' | modo ', MODO, ' | fase ', ISNULL(FASE, '?'), ' | ', ISNULL(MENSAJE, ''), ' | ', ISNULL(FASE_DETALLE, '')) FROM dbo.GH_V_EJECUCION_ERROR WHERE IDEJECUCION = $id"
    Send-Aviso "GH Tarifas: ERROR en la actualizacion diaria (ejecucion $id)" "La actualizacion de tarifas termino en ERROR y el ICG quedo como estaba (si fallo en escritura se deshizo). Detalle: $det"
} elseif ($rc -eq 2) {
    Add-Content -Path $logAv -Value ("{0:s} | omitida: otra ejecucion estaba en curso" -f (Get-Date)) -Encoding UTF8
}
if ($rc -eq 3) { $rc = 0 }   # 3 = ya ejecutada hoy: es correcto
exit $rc
