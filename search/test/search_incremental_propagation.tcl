# Compare incremental and rebuilt timing after a port load edit on GCD with SPEF.
set design ../../examples
read_liberty $design/sky130hd_tt.lib.gz
suppress_msg 198
read_verilog $design/gcd_sky130hd.v.gz
link_design gcd
read_sdc $design/gcd_sky130hd.sdc
read_spef $design/gcd_sky130hd.spef.gz
set_propagated_clock [all_clocks]

proc timing_state {} {
  sta::find_requireds
  set state {}
  set vertices [sta::vertex_iterator]
  while {[$vertices has_next]} {
    set vertex [$vertices next]
    set values {}
    foreach rf {rise fall} {
      foreach mm {min max} {
        lappend values [$vertex slew $rf $mm]
        set paths [$vertex path_iterator $rf $mm]
        while {[$paths has_next]} {
          set path [$paths next]
          lappend values [$path arrival] [$path required] [$path slack]
        }
        $paths finish
      }
    }
    set edges [$vertex out_edge_iterator]
    while {[$edges has_next]} {
      set edge [$edges next]
      foreach arc [$edge timing_arcs] {
        lappend values {*}[$edge arc_delays $arc]
      }
    }
    $edges finish
    set key [list [get_full_name [$vertex pin]] [$vertex is_bidirect_driver]]
    dict set state $key [binary format f* $values]
  }
  $vertices finish
  return $state
}

set initial [timing_state]
set_load 0.05 [all_outputs]
set incremental [timing_state]
sta::delays_invalid
set rebuilt [timing_state]
if {$initial eq $rebuilt} { error "port load edit did not change timing" }
dict for {vertex values} $rebuilt {
  if {$values ne [dict get $incremental $vertex]} {
    error "incremental timing differs at $vertex"
  }
}
puts "Incremental timing matches rebuilt timing."
