# board_link.tcl - reads the LEDs, buttons and switches of the DE10-Nano over the
# USB-Blaster and presses its virtual buttons. board_link.py starts it:
#
#   quartus_stp -t board_link.tcl
#
# It works with every design: the JTAG instruction SAMPLE copies the state of the
# FPGA's pins into the boundary scan register while the design keeps running, and
# drives nothing. Only the virtual buttons need the core virtual_buttons (ip/).
#
#   stderr  @ pins <configured> <leds> <keys> <switches>   whenever one changes
#           @ buttons <0|1>                                does the design have the core?
#   stdin   press <mask>                                   bit 0 is KEY0, 0 releases all
#           end of the stream                              releases the buttons and ends
#
# leds, keys and switches are bits, number 0 first; a 1 is a lit LED, a pin that
# is high (button not pressed), a switch that is up.

# Boundary scan cells of the 5CSEBA6U23. A pin has three: input, output enable
# (low active) and output, counted here from the end of the register that comes
# out first. The numbers were measured: the pins of a design that toggles them one
# after the other, see docs/explanation_live_view.md.
set LENGTH   1485
set LEDS     {969 963 966 957 999 996 978 960}
set KEYS     {1155 1152}
set SWITCHES {870 861 882 873}
set SAMPLE   5

set PERIOD 40 ;# ms between two samples

# Quartus keeps back what a script writes to stdout until the script ends.
proc say {args} { puts stderr "@ [join $args]" }

proc bits {register cells {offset 0}} {
  set text ""
  # Tcl shows the bit that came out last at the left.
  foreach cell $cells { append text [string index $register end-[expr {$cell + $offset}]] }
  return $text
}

proc find_board {} {
  if {[catch get_hardware_names names]} { set names {} }
  foreach hardware $names {
    if {[catch {get_device_names -hardware_name $hardware} devices]} { continue }
    foreach device $devices {
      if {[string match "*5CSEBA6*" $device]} { return [list $hardware $device] }
    }
  }
  puts stderr "Error: no DE10-Nano on the JTAG chain."
  exit 1
}

proc sample {} {
  global hardware device LENGTH LEDS KEYS SWITCHES SAMPLE
  open_device -hardware_name $hardware -device_name $device
  set failed [catch {
    device_lock -timeout 2000
    device_ir_shift -ir_value $SAMPLE -no_captured_ir_value
    set register [device_dr_shift -length $LENGTH -dr_value [string repeat 0 $LENGTH]]
    device_unlock
  } message]
  close_device
  if {$failed} { error $message }

  # The LED pins are outputs in every design here, and inputs without a design.
  set configured [string equal [bits $register $LEDS 1] 00000000]
  set leds 00000000 ;# not with expr, which would read the bits as a number
  if {$configured} { set leds [bits $register $LEDS] }
  return [list $configured $leds [bits $register $KEYS] [bits $register $SWITCHES]]
}

# Number of the instance BTNS, empty if the design does not have it.
proc find_buttons {} {
  global hardware device
  if {[catch {get_insystem_source_probe_instance_info -hardware_name $hardware -device_name $device} found]} { return "" }
  foreach instance $found {
    if {[lindex $instance 3] eq "BTNS"} { return [lindex $instance 0] }
  }
  return ""
}

proc press {mask} {
  global hardware device buttons
  if {$buttons eq ""} { return }
  start_insystem_source_probe -hardware_name $hardware -device_name $device
  if {[catch {write_source_data -instance_index $buttons -value [format %X $mask] -value_in_hex} m]} { puts stderr "Error: $m" }
  end_insystem_source_probe
}

lassign [find_board] hardware device
fconfigure stdin -blocking 0
set shown ""
set buttons ""
set configured 0

while {1} {
  while {[gets stdin line] >= 0} {
    if {[regexp {^press ([0-3])$} $line -> mask]} { press $mask }
  }
  if {[eof stdin]} { break }

  set pins [sample]
  if {[lindex $pins 0] != $configured || $shown eq ""} {
    set configured [lindex $pins 0]
    set buttons ""
    if {$configured} { set buttons [find_buttons] }
    say buttons [expr {$buttons ne ""}]
  }
  if {$pins ne $shown} { say pins {*}$pins; set shown $pins }
  after $PERIOD
}
press 0
