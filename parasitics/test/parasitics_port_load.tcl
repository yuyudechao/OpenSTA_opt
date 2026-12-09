# Compare a port load edit with a fresh reduction of the same detailed SPEF.
read_liberty ../../test/asap7_small.lib.gz
read_verilog ../../test/reg1_asap7.v
link_design top
create_clock -name clk -period 1000 [get_ports {clk1 clk2 clk3}]
set_output_delay -clock clk 0 [get_ports out]
set spef ../../test/reg1_asap7.spef
read_spef $spef

proc output_slacks {} {
  set slacks {}
  foreach delay {min max} {
    set paths [find_timing_paths -to [get_ports out] -path_delay $delay]
    if {[llength $paths] != 1} { error "missing $delay path to out" }
    lappend slacks [[lindex $paths 0] slack]
  }
  return $slacks
}

foreach type {pin_load wire_load} {
  set before [output_slacks]
  set_load -$type 5 [get_ports out]
  set incremental [output_slacks]
  read_spef -replace $spef
  set fresh [output_slacks]
  if {$incremental ne $fresh || $before eq $fresh} {
    error "$type: before $before incremental $incremental fresh $fresh"
  }
  puts "$type matches fresh reduction"
}

proc output_elmore {} {
  return [sta::find_elmore [get_pins r3/Q] [sta::get_port_pin [get_ports out]] rise max]
}

foreach model {annotated reduced_at_read} {
  if {$model eq "annotated"} {
    sta::set_pi_model r3/Q 10 10 10
    sta::set_elmore r3/Q out 3
  } else {
    read_spef -reduce -replace $spef
  }
  set before [output_elmore]
  set load [expr {$model eq "annotated" ? 2 : 1}]
  set_load -pin_load $load [get_ports out]
  output_slacks
  if {$before <= 0 || $before ne [output_elmore]} {
    error "$model: Elmore delay changed from $before to [output_elmore]"
  }
  puts "$model preserved"
}
