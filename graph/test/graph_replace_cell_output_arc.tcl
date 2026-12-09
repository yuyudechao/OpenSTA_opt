# Swapping half-adder VT must rebind the CON-to-SN arcs to the new Liberty cell.
suppress_msg 1212
foreach vt {RVT LVT} {
  read_liberty ../../test/asap7/asap7sc7p5t_SIMPLE_${vt}_FF_nldm_211120.lib.gz
}
read_verilog graph_replace_cell_output_arc.v
link_design top
create_clock -name v -period 100
set_input_delay -clock v 20 [all_inputs]
set_output_delay -clock v 30 [all_outputs]
set_input_transition 10 [all_inputs]
set_load 2 [all_outputs]

proc half_adder_timing {inst sum_port cell} {
  set carry [get_pins $inst/CON]
  set sum [get_pins $inst/SN]
  set slacks {}
  foreach delay {min max} {
    set paths [find_timing_paths -from [get_ports a] -through $carry -through $sum \
                   -to [get_ports $sum_port] -path_delay $delay]
    if {[llength $paths] != 1} { error "missing $delay path through $inst/CON and SN" }
    lappend slacks [[lindex $paths 0] slack]
  }

  set delays {}
  foreach edge [get_timing_edges -from $carry -to $sum] {
    foreach arc [$edge timing_arcs] {
      set owner [get_name [[$arc from] cell]]
      if {$owner ne $cell} { error "$inst/CON -> SN uses $owner, expected $cell" }
      lappend delays [list [$arc sdf_cond] [$arc from_edge_name] [$arc to_edge_name] \
                           [$edge arc_delays $arc]]
    }
  }
  if {![llength $delays]} { error "missing output arcs on $inst" }
  return [list [lsort $delays] $slacks]
}

set rvt HAxp5_ASAP7_75t_R
set lvt HAxp5_ASAP7_75t_L
set ref_r [half_adder_timing dut sr $rvt]
set ref_l [half_adder_timing ref_lvt sl $lvt]
if {[lindex $ref_r 0] eq [lindex $ref_l 0]} { error "expected distinct VT arc delays" }
foreach cell [list $lvt $rvt] reference [list $ref_l $ref_r] {
  if {![replace_cell dut $cell]} { error "failed to replace dut with $cell" }
  if {[half_adder_timing dut sr $cell] ne $reference} {
    error "output arc delays or path slacks differ from cold $cell"
  }
  puts "$cell matches cold timing"
}
