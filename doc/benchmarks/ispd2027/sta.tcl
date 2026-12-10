# Run from a fresh standalone sta process with ISPD_ROOT and ISPD_DESIGN set.
set design $::env(ISPD_DESIGN)
set base $::env(ISPD_ROOT)
set bench [file join $base benchmarks $design]
set routed [file join $base runs ${design}_official_20261117_baseline]
set ::env(PLATFORM_DIR) [file join $base platform asap7]
set top [dict get {nyuzi NyuziProcessor coralnpu CoralNPUChiselSubsystem} $design]
set corners {TC BC WC}
source [file join $bench mcmm.tcl]
source [file join $::env(PLATFORM_DIR) util libraries.tcl]
set macros [lsort [glob [file join $bench macros lib *.lib]]]
proc mark {name} {
  set now [clock microseconds]
  puts "STAGE $name [expr {$now - $::previous}]"
  flush stdout
  set ::previous $now
}
set start [clock microseconds]
set previous $start
foreach corner $corners {
  foreach lib $corner_libs($corner) { read_liberty $lib }
}
foreach lib $macros { read_liberty $lib }
mark liberty
read_verilog [file join $routed evaluated.v]
link_design $top
mark netlist
foreach corner $corners {
  set mode $scenario_mode($corner)
  read_sdc -mode $mode $scenario_sdc($corner)
  set_mode $mode
  foreach clk [all_clocks] {
    if {![get_property $clk is_virtual]} { set_propagated_clock $clk }
  }
  read_spef -name rc_$corner [file join $routed parasitics_${corner}.spef]
  define_scene $corner -mode $mode -liberty [concat $corner_libs($corner) $macros] -spef rc_$corner
  mark inputs_$corner
}
set_scene TC
puts BEGIN_REPORT
report_checks -path_delay min_max -digits 9 -fields {slew fanout capacitance}
mark first
foreach corner $corners {
  report_checks -scenes $corner -path_delay min_max -group_path_count 5 -digits 9 -fields {slew fanout capacitance}
  foreach mm {max min} {
    set w [sta::worst_slack -scene $corner -$mm]
    set t [sta::total_negative_slack -scene $corner -$mm]
    puts "QOR $corner $mm $w $t [binary encode hex [binary format d* [list $w $t]]]"
  }
}
mark reports
puts "FLOW [expr {[clock microseconds] - $start}]"
puts END_REPORT
foreach corner $corners {
  set_mode $scenario_mode($corner)
  foreach clk [all_clocks] {
    puts [list CLK $corner [get_full_name $clk] [get_property $clk period] [get_property $clk is_propagated]]
  }
  puts "ANNOTATION $corner"
  report_parasitic_annotation -name rc_$corner
}
puts "CELLS [sta::network_leaf_instance_count]"
puts FINISHED
if {[info exists ::env(ISPD_ENDPOINTS)]} {
  set file [open $::env(ISPD_ENDPOINTS) w]
  foreach corner $corners {
    foreach mm {max min} {
      set rows {}
      set violations [dict create]
      foreach p [find_timing_paths -scenes $corner -path_delay $mm -group_path_count 2000000 -endpoint_path_count 1] {
        set name [get_full_name [$p pin]]
        set slack [$p slack]
        if {$slack < 0} { dict set violations $name 1 }
        set packed [binary format f* [list [$p data_arrival_time] [$p data_required_time] $slack]]
        lappend rows [list $name [binary encode hex $packed]]
      }
      puts $file "SECTION $corner $mm [llength $rows]"
      foreach row [lsort -ascii $rows] { puts $file $row }
      puts "ENDPOINTS $corner $mm [llength $rows] [dict size $violations]"
    }
  }
  close $file
  puts AUDITED
}
if {[info exists ::env(ISPD_SCORE_COUNTS)]} {
  set_scene TC
  foreach corner $corners {
    foreach mm {max min} {
      set endpoints [dict create]
      foreach p [find_timing_paths -scenes $corner -path_delay $mm \
                   -group_path_count 1000000 -endpoint_path_count 1 -slack_max 0] {
        dict set endpoints [get_full_name [$p pin]] 1
      }
      puts "SCORE_COUNT $corner $mm [dict size $endpoints]"
    }
  }
}

if {$design eq "coralnpu" && [info exists ::env(ISPD_CANDIDATES_PREFIX)]} {
  source [file join [file dirname [info script]] endpoint-candidates.tcl]
}

if {[info exists ::env(ISPD_STATES)]} {
  source [file join [file dirname [info script]] endpoint-states.tcl]
}
