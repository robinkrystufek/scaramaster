# SCARAMaster

Windows control interface for a four-axis SCARA robot with a servo-operated microplate gripper. It provides manual jogging, absolute positioning, homing, recording and replay of movement sequences, and a file-based automation bridge.

Originally developed to transfer PCR microplates between an Agilent Bravo liquid-handling robot and a Biometra T-Gradient thermal cycler in the ToRNAdo workcell. The controller communicates with an Arduino Mega running [Marlin-for-SPENSER](https://github.com/robinkrystufek/Marlin-for-SPENSER).

## Hardware

![Original ToRNAdo workcell photograph and SCARA gripper design](docs/figure-22.png)

*Figure 22 from Robin Kryštůfek, Development of instrumentation and high-throughput
screening methods for peptide ligand discovery and validation, Charles University,
2021, section 3.8.1, pp. 44–45, http://hdl.handle.net/20.500.11956/128315. Original image extracted from the thesis without
redrawing or modifying the photograph or dimensions.*

- Commercial four-axis SCARA (RGD460), driven by 42BYGH47-401A stepper motors.
- Arduino Mega (ATmega2560), RAMPS 1.4 driver board and modified Marlin 1.1.
- CL-2 gripper mechanism with an MG996R servo, custom 2 mm Al6005 jaws, 1 mm EPDM lining and M3×8 mm locating screws spaced 53.8 mm apart. The screws engage the openings on the long sides of the PCR plate (Roche 04729692001) for repeatable handling.
- Serial communication isolated using two 6N137 optocouplers.
- Agilent VWorks invokes stored SCARA movement sequences through the host interface as part of the workcell. The T-Gradient has a separate controller, [tgradientCMD](https://github.com/robinkrystufek/tgradientCMD).

## Firmware and machine-specific configuration

The reviewed firmware is the [`1.1.x` branch at 9138e62`](https://github.com/robinkrystufek/Marlin-for-SPENSER/tree/9138e62b53f90877753f944f86ede793c352a00d).
It differs from standard Marlin in two important respects:

- [`M400`](https://github.com/robinkrystufek/Marlin-for-SPENSER/blob/9138e62b53f90877753f944f86ede793c352a00d/Marlin/Marlin_main.cpp#L9186) synchronizes the stepper planner, yielding a distinct marker on the serial line.
- The fork's [RAMPS pin mapping](https://github.com/robinkrystufek/Marlin-for-SPENSER/blob/9138e62b53f90877753f944f86ede793c352a00d/Marlin/pins_RAMPS.h#L83) defines `E_MIN_PIN` as Arduino pin 15 (the RAMPS Y_MAX connector). Its [endstop implementation](https://github.com/robinkrystufek/Marlin-for-SPENSER/blob/9138e62b53f90877753f944f86ede793c352a00d/Marlin/endstops.cpp#L525) checks E-axis movement and reports E hits, enabling host-controlled homing.

## Installation and use

1. Install AutoIt 3 (the historical version was 3.3.14.5). Use the x86 interpreter or compile `scaramaster.au3` for x86 because the legacy DLL is 32-bit.
2. This implementaion uses Martin Gibson's original [Serial port / COM port UDF DLL](https://www.autoitscript.com/forum/topic/128546-serial-port-com-port-udf/) (original download link no longer works, so the dll is included in the repo).
3. Set `[general] comport` in `default.cfg` to the actual controller COM number
   (e.g. `7` for COM7), serial settings 9600, 8 data bits, no parity, one stop bit and the original flow/RTS/DTR options.
4. Start the application. It checks the fork-specific `M400` response without issuing a movement command. After inspecting the workcell, use Home before jogging or running a sequence with movement.
5. Use jog buttons or Go To for manual movement. Draft move opens the sequence
   editor; Snap appends the last acknowledged requested coordinates; Save writes
   the protocol. Run move replays a saved file. No helper binary is required by
   the main application. Logs are written directly to a timestamped directory
   under `log/` (PID suffix avoids simultaneous timestamp collisions).

Optional: set `webcam_snap=0` to disable the historical Yawcam snapshot sequence. The default remains enabled, with an active-window check before simulated keys. The GUI is synchronous while a move/sequence is executing and is not an E-stop. A fault latches motion controls off until restart after inspection.

## Movement files

One command per line, with CRLF, LF or CR endings. Blank lines are ignored. `HOME` references the arm; `WAIT <milliseconds>` delays execution; a waypoint contains exactly five absolute coordinates in the historical **X;Y;E;Z;G** order. For example, the following is a format illustration:

```text
HOME
50;500;0;165;0
WAIT 100
50;500;0;105;40
```

The complete file is parsed before executing any step. Coordinates must be finite decimal numbers with at most six decimal places; the gripper command must be 0–180 and WAIT a nonnegative integer no larger than 2147483647. No arbitrary raw G-code, scientific notation or implicit missing-field zeroes.

## External automation (VWorks / file mailbox)

The executable is a resident GUI application, which uses `input.tmp` and `output.tmp` in the application directory. For integration, use this contract:

1. Wait until the previous request has completed; clear stale `output.tmp`.
2. Publish a complete protocol to `input.tmp` (prefer writing a temporary file in the same directory and renaming it into place; never write it in pieces while the GUI is polling).
3. The application polls approximately once per second, prevalidates the request, then executes it sequentially. Do not submit another request before completion.
4. After execution the host clears `input.tmp` and writes `DONE` only after success or `ERROR` on rejected/failed execution. A failure to clear/write the mailbox is logged and latches a fault; a producer must have its own finite timeout and treat missing completion as failure, not retry automatically.
5. Stop the upstream workflow on `ERROR` or timeout. Inspect the workcell before issuing further motion. An unconsumed startup request is rejected, not replayed.

## Source layout

- `scaramaster.au3`: GUI, serialized COM exchanges, homing, movement, mailbox, log.
- `scaramaster_protocol.au3`: pure parsing, command construction and reply helpers.
- `scaramaster_comm.au3`: unmodified third-party serial UDF.

## Reference

Robin Kryštůfek (2021). *Development of instrumentation and high-throughput screening methods for peptide ligand discovery and validation.* Diploma thesis, http://hdl.handle.net/20.500.11956/128315, Charles University, Faculty of Science, section 3.8.1, pp. 43–45, Figure 22.
