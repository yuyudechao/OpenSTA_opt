# Check timing on the remaining fanout after removing a load from a net.
read_liberty ../../test/nangate45/Nangate45_typ.lib
read_verilog graph_test2.v
link_design graph_test2
create_clock -name clk -period 1 [get_ports clk]
set_input_delay -clock clk 0 [get_ports {d1 d2}]
set_input_transition 0.01 [get_ports {d1 d2}]

proc path_slacks {} {
  set slacks {}
  foreach port {d1 d2} {
    foreach delay {min max} {
      set paths [find_timing_paths -from [get_ports $port] -to [get_pins reg2/D] \
                     -path_delay $delay]
      if {[llength $paths] != 1} {
        error "expected one $delay path from $port to reg2/D"
      }
      lappend slacks [[lindex $paths 0] slack]
    }
  }
  return $slacks
}

set baseline [path_slacks]
foreach edit {disconnect move delete} {
  switch $edit {
    disconnect { disconnect_pin n4 reg1/D }
    move {
      disconnect_pin n4 reg1/D
      connect_pin n2 reg1/D
    }
    delete { delete_instance reg1 }
  }
  set incremental [path_slacks]
  sta::network_changed_non_sdc
  set rebuilt [path_slacks]
  if {$rebuilt eq $baseline || $incremental ne $rebuilt} {
    error "$edit: baseline $baseline incremental $incremental rebuilt $rebuilt"
  }
  puts "$edit matches rebuilt timing"

  if {$edit ne "delete"} {
    if {$edit eq "move"} { disconnect_pin n2 reg1/D }
    connect_pin n4 reg1/D
    if {[path_slacks] ne $baseline} { error "failed to restore baseline" }
  }
}
