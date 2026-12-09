#include-once

; Protocol parsing and command construction are independent of the GUI and COM DLL.
; Axis order is the historical X;Y;E;Z;G order, not Marlin's XYZE order.
Global Const $SCARA_AXIS_COUNT = 5, $SCARA_WAIT_MAX = 2147483647
Global Const $SCARA_HOME_Z = 165
Global Const $SCARA_FAST_FEED = 30000, $SCARA_Z_FEED = 3000

Func _ScaraNumber($s)
    ; Reject empty fields, implicit zero coercion and G-code injection.
    If StringLen($s) > 16 Then Return False
    If Not StringRegExp($s, "^[+-]?(?:[0-9]+(?:\.[0-9]{0,6})?|\.[0-9]{1,6})$") Then Return False
    ; Parser sanity ceiling only, NOT the physical workspace limit.
    Return Abs(Number($s)) <= 1000000
EndFunc

Func _ScaraFormat($n)
    Local $s = StringRegExpReplace(StringFormat("%.6f", $n), "0+$", "")
    If StringRight($s, 1) = "." Then $s = StringTrimRight($s, 1)
    If $s == "-0" Then $s = "0"
    Return $s
EndFunc

Func _ScaraG($n)
    Return $n >= 0 And $n <= 180
EndFunc

; Rows: kind, X, Y, E, Z, G (WAIT duration uses column 1).
; Validate the entire sequence before any physical action.
Func _ScaraParse($sText)
    Local $aLines = StringSplit(StringRegExpReplace($sText, "\r\n?|\n", @LF), @LF, 2)
    Local $aRows[UBound($aLines)][6], $n = 0
    For $i = 0 To UBound($aLines) - 1
        Local $sLine = StringStripWS($aLines[$i], 3)
        If $sLine = "" Then ContinueLoop
        If $sLine = "HOME" Then
            $aRows[$n][0] = "HOME"
        ElseIf StringRegExp($sLine, "(?i)^WAIT[ \t]+[0-9]+$") Then
            Local $sWait = StringRegExpReplace($sLine, "(?i)^WAIT[ \t]+", "")
            If StringLen($sWait) > 10 Or Number($sWait) > $SCARA_WAIT_MAX Then Return SetError(1, $i + 1, 0)
            $aRows[$n][0] = "WAIT"
            $aRows[$n][1] = Number($sWait)
        Else
            Local $aFields = StringSplit($sLine, ";", 2)
            If UBound($aFields) <> $SCARA_AXIS_COUNT Then Return SetError(1, $i + 1, 0)
            For $j = 0 To $SCARA_AXIS_COUNT - 1
                Local $sValue = StringStripWS($aFields[$j], 3)
                If Not _ScaraNumber($sValue) Then Return SetError(1, $i + 1, 0)
                $aRows[$n][$j + 1] = Number($sValue)
            Next
            If Not _ScaraG($aRows[$n][5]) Then Return SetError(1, $i + 1, 0)
            $aRows[$n][0] = "MOVE"
        EndIf
        $n += 1
    Next
    If $n = 0 Then Return SetError(1, 0, 0)
    ReDim $aRows[$n][6]
    Return $aRows
EndFunc

; Preserve the original ordering: gripper, Z, combined XY, E.
; These are requested coordinates, not measured physical positions.
Func _ScaraMoveCommands(ByRef $aOld, ByRef $aNew)
    Local $aCmd[4], $n = 0, $sXY = ""
    If $aNew[4] <> $aOld[4] Then
        $aCmd[$n] = "M280 P0 S" & Int($aNew[4])
        $n += 1
    EndIf
    If $aNew[3] <> $aOld[3] Then
        $aCmd[$n] = "G0 Z" & _ScaraFormat($aNew[3]) & " F" & $SCARA_Z_FEED
        $n += 1
    EndIf
    If $aNew[0] <> $aOld[0] Then $sXY &= " X" & _ScaraFormat($aNew[0])
    If $aNew[1] <> $aOld[1] Then $sXY &= " Y" & _ScaraFormat($aNew[1])
    If $sXY <> "" Then
        $aCmd[$n] = "G0" & $sXY & " F" & $SCARA_FAST_FEED
        $n += 1
    EndIf
    If $aNew[2] <> $aOld[2] Then
        $aCmd[$n] = "G0 E" & _ScaraFormat($aNew[2]) & " F" & $SCARA_FAST_FEED
        $n += 1
    EndIf
    ReDim $aCmd[$n + 1]
    $aCmd[$n] = "M400"
    Return $aCmd
EndFunc

; Marlin-for-SPENSER writes RDY without a newline, then ok_to_send writes ok + LF.
; Also accept RDY on a separate complete line, followed by ok.
Func _ScaraAck($sLine, ByRef $bReady)
    If $sLine == "RDY" Then
        $bReady = True
        Return False
    EndIf
    If StringRegExp($sLine, "^RDYok(?:[ \t].*)?$") Then
        $bReady = True
        Return True
    EndIf
    Return StringRegExp($sLine, "^ok(?:[ \t].*)?$") = 1
EndFunc

Func _ScaraErrorLine($sLine)
    Return StringRegExp($sLine, "(?i)^(?:error:|!!|resend:|rs[ \t]|start$|echo:[ \t]*unknown command)|cold extrusion prevented|too long extrusion prevented|homing failed") = 1
EndFunc

Func _ScaraEndstopLine($sLine)
    If Not StringRegExp($sLine, "(?i)^echo:[ \t]*endstops hit:") Then Return 0
    If StringRegExp($sLine, "(?:^|[ \t])[XYZF]:") Then Return 2
    If StringRegExp($sLine, "(?:^|[ \t])E:") Then Return 1
    Return 2
EndFunc

Func _ScaraHomeReport($sLine, $sAxis, $nExpected)
    If Not StringRegExp($sLine, "^X:[+-]?[0-9]+(?:\.[0-9]+)? Y:") Then Return False
    Local $aMatch = StringRegExp($sLine, "(?:^| )" & $sAxis & ":([+-]?[0-9]+(?:\.[0-9]+)?)(?: |$)", 1)
    If Not IsArray($aMatch) Then Return False
    Return Abs(Number($aMatch[0]) - $nExpected) < 0.01
EndFunc
