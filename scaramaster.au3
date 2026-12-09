#NoTrayIcon
#AutoIt3Wrapper_UseX64=n
#include <GUIConstantsEx.au3>
#include <WindowsConstants.au3>
#include <ProgressConstants.au3>
#include <GUIEdit.au3>
#include <FileConstants.au3>
#include <MsgBoxConstants.au3>
#include <Misc.au3>
#include "scaramaster_comm.au3"
#include "scaramaster_protocol.au3"

; All instrument operations run on the same GUI thread. The window is not an E-stop.
Global Const $APP = @ScriptDir, $INPUT = $APP & "\input.tmp", $OUTPUT = $APP & "\output.tmp"
Global Const $ACK_MS = 10000, $MOVE_MS = 120000, $HOME_MS = 60000, $E_HOME_MS = 400000
Global Const $AXES[5] = ["X", "Y", "E", "Z", "G"]
Global $gPos[5], $gInputs[5], $gJog[5][6], $gDelta[6] = [-10, -1, -0.1, 0.1, 1, 10]
Global $gHomed = False, $gFault = False, $gBusy = False, $gPortOpen = False, $gLog = -1
Global $gRx = "", $gEHit = False, $gStatus = "", $gMain, $gDraft, $gEdit, $gHome, $gGo, $gRun, $gDraftButton, $gSave, $gSnap, $gCloseDraft, $gLabel, $gProgress
Global $gCamera = Number(IniRead($APP & "\default.cfg", "general", "webcam_snap", "1")) <> 0

If _Singleton("SCARAMaster", 1) = 0 Then Exit 1
OnAutoItExitRegister("_Cleanup")
Local $stamp = @YEAR & @MON & @MDAY & " " & @HOUR & @MIN & @SEC
$gLog = FileOpen($APP & "\log\" & $stamp & "-" & @AutoItPID & "\" & $stamp & " status.log", $FO_APPEND + $FO_CREATEPATH)
If $gLog = -1 Then
    MsgBox($MB_ICONERROR, "SCARA Master", "Cannot create status log.")
    Exit 1
EndIf
_BuildGui()
_Status("Initializing interface")
If Not _Connect() Then
    MsgBox($MB_ICONERROR, "SCARA Master", "Connection failed. Check the log and configured COM port.")
    Exit 1
EndIf
; Do not replay a pending request after a crash/restart.
If FileExists($INPUT) And StringStripWS(FileRead($INPUT), 3) <> "" Then
    _Status("Stale startup request rejected; submit again after inspection.")
    If Not _CompleteMailbox(False) Then Exit 1
Else
    If Not _WriteFile($INPUT, "") Then Exit 1
    If Not _WriteFile($OUTPUT, "") Then Exit 1
EndIf
_Status("Connected. Home the arm before moving.")
_Controls()
Local $poll = TimerInit()
While True
    Local $msg = GUIGetMsg(1)
    Switch $msg[0]
        Case $GUI_EVENT_CLOSE
            If $msg[1] = $gDraft Then
                GUISetState(@SW_HIDE, $gDraft)
            Else
                Exit
            EndIf
        Case $gHome
            If Not $gFault Then
                _Begin("Homing")
                _Home()
                _End()
            EndIf
        Case $gGo
            If $gHomed And Not $gFault Then _GoTo()
        Case $gRun
            If Not $gFault Then _RunFile()
        Case $gDraftButton
            GUICtrlSetData($gEdit, "HOME")
            GUISetState(@SW_SHOW, $gDraft)
        Case $gSave
            _SaveDraft()
        Case $gSnap
            If $gHomed And Not $gFault Then _Snap()
        Case $gCloseDraft
            GUISetState(@SW_HIDE, $gDraft)
        Case Else
            If $msg[0] > 0 And $gHomed And Not $gFault Then _Jog($msg[0])
    EndSwitch
    If TimerDiff($poll) >= 1000 Then
        $poll = TimerInit()
        _CheckMailbox()
    EndIf
    Sleep(20)
WEnd

Func _BuildGui()
    $gMain = GUICreate("SCARA Master", 511, 468, 233, 171)
    Local $aX[6] = [24, 88, 152, 224, 288, 352], $aY[5] = [24, 88, 152, 0, 216]
    Local $aZ[6] = [352, 288, 224, 152, 88, 24]
    For $i = 0 To 4
        For $j = 0 To 5
            Local $sDelta = StringReplace(String($gDelta[$j]), ".", ",")
            If $gDelta[$j] > 0 Then $sDelta = "+" & $sDelta
            Local $x = $aX[$j], $y = $aY[$i]
            If $i = 3 Then
                $x = 432
                $y = $aZ[$j]
            EndIf
            $gJog[$i][$j] = GUICtrlCreateButton($AXES[$i] & $sDelta, $x, $y, 49, 49)
        Next
        Local $inputX = 24 + 72 * $i
        If $i = 4 Then $inputX = 336
        GUICtrlCreateLabel($AXES[$i] & ":", $inputX, 312, 15, 17)
        $gInputs[$i] = GUICtrlCreateInput("-", $inputX + 16, 312, 49, 21)
    Next
    $gRun = GUICtrlCreateButton("Run move", 40, 352, 65, 49)
    $gDraftButton = GUICtrlCreateButton("Draft move", 136, 352, 65, 49)
    $gHome = GUICtrlCreateButton("Home", 240, 352, 65, 49)
    $gGo = GUICtrlCreateButton("Go To", 336, 352, 65, 49)
    $gLabel = GUICtrlCreateLabel("Initializing", 24, 413, 463, 20)
    $gProgress = GUICtrlCreateProgress(24, 437, 463, 12, $PBS_MARQUEE)
    GUICtrlSetState($gProgress, $GUI_HIDE)
    $gDraft = GUICreate("Draft move", 474, 361, 302, 218, -1, -1, $gMain)
    $gEdit = GUICtrlCreateEdit("HOME", 16, 16, 441, 265)
    $gSnap = GUICtrlCreateButton("Snap", 16, 304, 89, 41)
    $gSave = GUICtrlCreateButton("Save", 192, 304, 89, 41)
    $gCloseDraft = GUICtrlCreateButton("Close", 368, 304, 89, 41)
    GUISetState(@SW_HIDE, $gDraft)
    GUISetState(@SW_SHOW, $gMain)
    _Controls()
EndFunc

Func _Controls()
    Local $motion = $GUI_DISABLE, $home = $GUI_DISABLE
    If Not $gBusy And Not $gFault And $gPortOpen Then
        $home = $GUI_ENABLE
        If $gHomed Then $motion = $GUI_ENABLE
    EndIf
    For $i = 0 To 4
        For $j = 0 To 5
            GUICtrlSetState($gJog[$i][$j], $motion)
        Next
        GUICtrlSetState($gInputs[$i], $motion)
    Next
    GUICtrlSetState($gHome, $home)
    GUICtrlSetState($gRun, $home)
    GUICtrlSetState($gGo, $motion)
    GUICtrlSetState($gSnap, $motion)
    Local $draftState = $GUI_ENABLE
    If $gBusy Then $draftState = $GUI_DISABLE
    GUICtrlSetState($gDraftButton, $draftState)
    GUICtrlSetState($gSave, $draftState)
EndFunc

Func _Begin($s)
    $gBusy = True
    _Controls()
    _Status($s)
    GUICtrlSetState($gProgress, $GUI_SHOW)
    GUICtrlSendMsg($gProgress, 1034, 1, 50) ; PBM_SETMARQUEE
EndFunc

Func _End()
    GUICtrlSendMsg($gProgress, 1034, 0, 0)
    GUICtrlSetState($gProgress, $GUI_HIDE)
    $gBusy = False
    _Controls()
EndFunc

Func _Status($s)
    $gStatus = $s
    If $gLog <> -1 Then
        FileWriteLine($gLog, @YEAR & "/" & @MON & "/" & @MDAY & " " & @HOUR & ":" & @MIN & ":" & @SEC & ": " & $s)
        FileFlush($gLog)
    EndIf
    GUICtrlSetData($gLabel, $s)
EndFunc

Func _Fault($s)
    ; No automatic retry, additional motion, coordinate updates, or DONE after uncertainty.
    $gFault = True
    $gHomed = False
    For $i = 0 To 4
        GUICtrlSetData($gInputs[$i], "-")
    Next
    _Status("FAULT: " & $s & " (inspect hardware; restart required)")
    _Controls()
    Return False
EndFunc

Func _Connect()
    Local $sCom = IniRead($APP & "\default.cfg", "general", "comport", "1")
    If Not StringRegExp($sCom, "^[1-9][0-9]{0,3}$") Then Return _Fault("Invalid COM port")
    If _CommSetDllPath($APP & "\commg.dll") <> 1 Then Return _Fault("Missing commg.dll")
    Local $sError = ""
    _Status("Connecting to COM" & $sCom)
    ; Preserve legacy flow-control/RTS/DTR arguments for the installed interface.
    If _CommSetPort(Number($sCom), $sError, 9600, 8, 0, 1, 0) <> 1 Then Return _Fault($sError)
    $gPortOpen = True
    ; Serial open may reset an Arduino Mega. Flush only before the first command.
    Sleep(2000)
    _CommClearInputBuffer()
    $gRx = ""
    If Not _Barrier() Then Return False
    If Not _Exchange("G90", $ACK_MS) Then Return False
    Return True
EndFunc

; Collect complete LF-delimited lines, retaining fragments across DLL timeouts.
; @error=1 means transport failure, 2 means deadline without a full line.
Func _ReadLine($nMs)
    Local $t = TimerInit()
    While True
        Local $p = StringInStr($gRx, @LF)
        If $p Then
            Local $s = StringStripWS(StringLeft($gRx, $p - 1), 3)
            $gRx = StringTrimLeft($gRx, $p)
            Return SetError(0, 0, $s)
        EndIf
        Local $left = $nMs - TimerDiff($t)
        If $left <= 0 Then Return SetError(2, 0, "")
        Local $slice = Int($left)
        If $slice > 100 Then $slice = 100
        If $slice < 1 Then $slice = 1
        Local $sChunk = _CommGetLine(@LF, 0, $slice)
        Local $err = @error
        If $err <> 0 And $err <> -2 Then Return SetError(1, $err, "")
        $gRx &= $sChunk
        If StringLen($gRx) > 8192 Then Return SetError(1, 0, "")
    WEnd
EndFunc

Func _InspectLine($sLine, $bAllowE)
    If _ScaraErrorLine($sLine) Then Return _Fault($sLine)
    Local $nHit = _ScaraEndstopLine($sLine)
    If $nHit = 1 And $bAllowE Then
        $gEHit = True
    ElseIf $nHit <> 0 Then
        Return _Fault("Unexpected endstop: " & $sLine)
    EndIf
    Return True
EndFunc

; Exactly one command outstanding. G0 ack alone is not completion.
; M400 requires this fork's RDY plus the acknowledgement; no duplicate barriers.
Func _Exchange($sCommand, $nMs, $bAllowE = False, $sHomeAxis = "", $nHome = 0)
    If $gFault Then Return False
    _Status("> " & $sCommand)
    Local $sent = _CommSendString($sCommand & @LF, 1)
    Local $err = @error
    If $err <> 0 Or $sent <> 1 Then Return _Fault("Send failed: " & $sCommand)
    Local $t = TimerInit(), $bReady = False, $bHomeReport = False
    While TimerDiff($t) < $nMs
        Local $sLine = _ReadLine($nMs - TimerDiff($t))
        $err = @error
        If $err = 2 Then ExitLoop
        If $err Then Return _Fault("Read failed: " & $sCommand)
        If $sLine = "" Then ContinueLoop
        _Status("< " & $sLine)
        If Not _InspectLine($sLine, $bAllowE) Then Return False
        If $sHomeAxis <> "" Then
            If _ScaraHomeReport($sLine, $sHomeAxis, $nHome) Then $bHomeReport = True
        EndIf
        If _ScaraAck($sLine, $bReady) Then
            If $sCommand == "M400" And Not $bReady Then Return _Fault("M400 missing RDY; wrong firmware or lost response")
            If $sCommand <> "M400" And $bReady Then Return _Fault("Unexpected RDY for " & $sCommand)
            If $sHomeAxis <> "" And Not $bHomeReport Then Return _Fault("Unexpected home coordinate for " & $sHomeAxis)
            Return True
        EndIf
    WEnd
    Return _Fault("Response timeout: " & $sCommand)
EndFunc

Func _Barrier($bAllowE = False, $nMs = $MOVE_MS)
    If Not _Exchange("M400", $nMs, $bAllowE) Then Return False
    ; The fork reports hits from the main loop *after* processing a command.
    ; Give trailing asynchronous reports a bounded window; do not clear RX.
    Local $t = TimerInit()
    While TimerDiff($t) < 200
        Local $sLine = _ReadLine(200 - TimerDiff($t))
        Local $err = @error
        If $err = 2 Then ExitLoop
        If $err Then Return _Fault("Post-barrier read failed")
        If $sLine = "" Then ContinueLoop
        _Status("< " & $sLine)
        If Not _InspectLine($sLine, $bAllowE) Then Return False
        Local $ready = False
        If _ScaraAck($sLine, $ready) Or $ready Then Return _Fault("Unexpected acknowledgement after M400")
    WEnd
    If $gRx <> "" Then Return _Fault("Incomplete trailing response after M400")
    Return True
EndFunc

Func _AwaitEHit()
    ; endstops.report_state() runs in the main loop, so the report can follow RDYok.
    Local $t = TimerInit()
    While Not $gEHit And TimerDiff($t) < 2000
        Local $sLine = _ReadLine(2000 - TimerDiff($t))
        Local $err = @error
        If $err = 2 Then ExitLoop
        If $err Then Return _Fault("E endstop report read failed")
        _Status("< " & $sLine)
        If Not _InspectLine($sLine, True) Then Return False
        Local $ready = False
        If _ScaraAck($sLine, $ready) Or $ready Then Return _Fault("Unexpected acknowledgement during E homing")
    WEnd
    If Not $gEHit Then Return _Fault("E homing completed without E endstop report")
    Return True
EndFunc

Func _EnableEndstops()
    ; Keep the original triple M120 sequence and delay, but consume every acknowledgement.
    For $i = 1 To 3
        If Not _Exchange("M120", $ACK_MS) Then Return False
        If $i < 3 Then Sleep(100)
    Next
    Return True
EndFunc

Func _SeekE($sCommand, $nMs)
    $gEHit = False
    If Not _Exchange($sCommand, $ACK_MS, True) Then Return False
    If Not _Barrier(True, $nMs) Then Return False
    Return _AwaitEHit()
EndFunc

Func _Home()
    ; Original mechanical order: Z, X (preposition), E (two passes), Y, gripper.
    ; Do not replace with a generic G28: E is a custom endstop axis.
    $gHomed = False
    If Not _Exchange("G90", $ACK_MS) Then Return False
    If Not _Exchange("G28 Z", $HOME_MS, False, "Z", $SCARA_HOME_Z) Then Return False
    If Not _Exchange("G0 X400 F10000", $ACK_MS) Then Return False
    If Not _Exchange("G28 X", $HOME_MS, False, "X", 0) Then Return False
    If Not _Exchange("G91", $ACK_MS) Then Return False
    If Not _Exchange("G0 Y300 F10000", $ACK_MS) Then Return False
    If Not _Exchange("G0 E500 F10000", $ACK_MS) Then Return False
    If Not _Barrier() Then Return False
    If Not _Exchange("G91", $ACK_MS) Then Return False
    If Not _EnableEndstops() Then Return False
    If Not _SeekE("G0 E-2000 F10000", $E_HOME_MS) Then Return False
    If Not _Exchange("G0 E40 F10000", $ACK_MS) Then Return False
    If Not _Barrier() Then Return False
    If Not _EnableEndstops() Then Return False
    If Not _SeekE("G0 E-41 F1000", $HOME_MS) Then Return False
    If Not _Exchange("G92 E0", $ACK_MS) Then Return False
    If Not _Exchange("M121", $ACK_MS) Then Return False
    If Not _Exchange("G90", $ACK_MS) Then Return False
    If Not _Exchange("G28 Y", $HOME_MS, False, "Y", 0) Then Return False
    If Not _Exchange("M280 P0 S0", $ACK_MS) Then Return False
    ; Preserve the installed machine's legacy endstop policy. This is NOT collision protection.
    If Not _Exchange("M211 S0", $ACK_MS) Then Return False
    If Not _Exchange("M121", $ACK_MS) Then Return False
    If Not _Barrier() Then Return False
    Local $aHome[5] = [0, 0, 0, $SCARA_HOME_Z, 0]
    $gPos = $aHome
    $gHomed = True
    _ShowPosition()
    _Status("Homing sequence completed")
    Return True
EndFunc

Func _ShowPosition()
    For $i = 0 To 4
        GUICtrlSetData($gInputs[$i], $gPos[$i])
    Next
EndFunc

Func _Move(ByRef $aTarget)
    If Not $gHomed Or $gFault Then Return False
    For $i = 0 To 3
        If Abs($aTarget[$i]) > 1000000 Then
            _Status("Coordinate outside parser sanity range")
            Return False
        EndIf
    Next
    If Not _ScaraG($aTarget[4]) Then
        _Status("Gripper angle must be within 0-180 degrees")
        Return False
    EndIf
    Local $aCommands = _ScaraMoveCommands($gPos, $aTarget)
    For $i = 0 To UBound($aCommands) - 1
        If $aCommands[$i] == "M400" Then
            If Not _Barrier() Then Return False
        Else
            If Not _Exchange($aCommands[$i], $ACK_MS) Then Return False
        EndIf
    Next
    $gPos = $aTarget
    _ShowPosition()
    _Status("Movement queue drained (RDY)")
    Return True
EndFunc

Func _Jog($id)
    For $i = 0 To 4
        For $j = 0 To 5
            If $gJog[$i][$j] <> $id Then ContinueLoop
            Local $aTarget = $gPos
            $aTarget[$i] = Round($aTarget[$i] + $gDelta[$j], 6)
            _Begin("Jogging")
            _Move($aTarget)
            _End()
            Return
        Next
    Next
EndFunc

Func _GoTo()
    Local $aTarget[5]
    For $i = 0 To 4
        Local $s = StringStripWS(GUICtrlRead($gInputs[$i]), 3)
        If Not _ScaraNumber($s) Then
            _Status("Invalid " & $AXES[$i] & " coordinate")
            Return
        EndIf
        $aTarget[$i] = Number($s)
    Next
    _Begin("Moving")
    _Move($aTarget)
    _End()
EndFunc

Func _RunFile()
    Local $path = FileOpenDialog("Choose move file", $APP & "\protocols", "Text file (*.txt)", $FD_FILEMUSTEXIST)
    If @error Or $path = "" Then Return
    Local $s = FileRead($path)
    If @error Then
        _Status("Cannot read protocol: " & $path)
        Return
    EndIf
    _RunProtocol($s)
EndFunc

Func _RunProtocol($s)
    If $gFault Or $gBusy Then Return False
    Local $aRows = _ScaraParse($s)
    Local $err = @error, $line = @extended
    If $err Then
        _Status("Invalid or empty protocol; line " & $line)
        Return False
    EndIf
    ; Refuse an unreferenced move before any operation, including WAIT.
    Local $bReferenced = $gHomed
    For $i = 0 To UBound($aRows) - 1
        If $aRows[$i][0] == "HOME" Then $bReferenced = True
        If $aRows[$i][0] == "MOVE" And Not $bReferenced Then
            _Status("Protocol requires HOME before movement")
            Return False
        EndIf
    Next
    _Begin("Executing move")
    Local $bOk = True
    For $i = 0 To UBound($aRows) - 1
        Switch $aRows[$i][0]
            Case "HOME"
                $bOk = _Home()
            Case "WAIT"
                _Status("Wait for " & $aRows[$i][1] & " ms")
                Sleep($aRows[$i][1])
            Case "MOVE"
                Local $aTarget[5] = [$aRows[$i][1], $aRows[$i][2], $aRows[$i][3], $aRows[$i][4], $aRows[$i][5]]
                $bOk = _Move($aTarget)
        EndSwitch
        If Not $bOk Then ExitLoop
    Next
    If $bOk Then
        Sleep(200)
        _WebcamSnap()
        Sleep(500)
        _Status("Protocol completed")
    EndIf
    _End()
    Return $bOk
EndFunc

Func _Snap()
    _GUICtrlEdit_AppendText($gEdit, @CRLF & _ScaraFormat($gPos[0]) & ";" & _ScaraFormat($gPos[1]) & ";" & _ScaraFormat($gPos[2]) & ";" & _ScaraFormat($gPos[3]) & ";" & _ScaraFormat($gPos[4]))
EndFunc

Func _SaveDraft()
    Local $s = GUICtrlRead($gEdit)
    Local $aRows = _ScaraParse($s)
    If @error Then
        _Status("Invalid draft protocol")
        Return
    EndIf
    Local $path = FileSaveDialog("Save move", $APP & "\protocols", "Text file (*.txt)", $FD_PATHMUSTEXIST + $FD_PROMPTOVERWRITE)
    If @error Or $path = "" Then Return
    If StringRight($path, 4) <> ".txt" Then $path &= ".txt"
    If _WriteFile($path, $s) Then _Status("Protocol saved to " & $path)
EndFunc

Func _WriteFile($path, $s)
    Local $h = FileOpen($path, $FO_OVERWRITE + $FO_CREATEPATH)
    If $h = -1 Then
        _Status("Cannot open " & $path)
        Return False
    EndIf
    Local $ok = True
    If $s <> "" Then $ok = FileWrite($h, $s) = 1
    Local $closed = FileClose($h)
    If Not $ok Or Not $closed Then
        _Status("Cannot write " & $path)
        Return False
    EndIf
    Return True
EndFunc

Func _CompleteMailbox($bOk)
    ; Clear request first, then publish result. External producers must wait for the result.
    If Not _WriteFile($INPUT, "") Then Return _Fault("Cannot clear mailbox; result withheld")
    Local $s = "ERROR"
    If $bOk Then $s = "DONE"
    If Not _WriteFile($OUTPUT, $s) Then Return _Fault("Cannot publish mailbox result")
    Return True
EndFunc

Func _CheckMailbox()
    If $gBusy Or Not FileExists($INPUT) Then Return
    Local $s = FileRead($INPUT)
    If @error Or StringStripWS($s, 3) = "" Then Return
    If Not _WriteFile($OUTPUT, "") Then
        _Fault("Cannot clear previous mailbox result")
        Return
    EndIf
    Local $ok = _RunProtocol($s)
    _CompleteMailbox($ok)
EndFunc

Func _WebcamSnap()
    ; Retain historical optional Yawcam keyboard sequence; never send to a different active window.
    If Not $gCamera Then Return
    Local $h = WinGetHandle("Yawcam - Yet Another Webcam Software")
    If @error Then Return
    Local $previous = WinGetHandle("[ACTIVE]")
    WinActivate($h)
    If Not WinWaitActive($h, "", 2) Then Return
    For $i = 1 To 12
        If Not WinActive($h) Then ExitLoop
        Send("{SPACE}")
        If Not WinActive($h) Then ExitLoop
        Send("{TAB}")
        If $i < 12 Then Sleep(50)
    Next
    If $previous <> 0 And WinExists($previous) Then WinActivate($previous)
EndFunc

Func _Cleanup()
    ; Do not send a motion command on shutdown; the machine may still be moving after a fault.
    If $gPortOpen Then _CommClosePort(True)
    If $gLog <> -1 Then FileClose($gLog)
EndFunc
