# Examine the CoralNPU endpoints where asking for a single path picked a near tie.
set prefix $::env(ISPD_CANDIDATES_PREFIX)
set tagfile [open "${prefix}.states" w]
set candfile [open "${prefix}.candidates" w]
set selectedfile [open "${prefix}.selected" w]
sta::find_requireds
set names [list {instantiatedModules_1_2.read_data_buffer_sram_ext.Memory[55][46]$_DFFE_PP_/D} {instantiatedModules_1_2.read_data_buffer_sram_ext.Memory[34][116]$_DFFE_PP_/D} {instantiatedModules_1_2.read_data_buffer_sram_ext.Memory[248][126]$_DFFE_PP_/D}]
foreach name $names corner {TC WC TC} {
  set pin {}
  foreach p [get_pins -quiet [list $name]] {
    if {[get_full_name $p] eq $name} { set pin $p }
  }
  if {$pin eq {}} {
    foreach p [sta::endpoints] {
      if {[get_full_name $p] eq $name} {set pin $p; break}
    }
  }
  if {$pin eq {}} {error "missing diagnostic endpoint $name"}
  set rows {}
  foreach v [$pin vertices] {
    foreach rf {rise fall} {
      foreach mm {min max} {
        set it [$v path_iterator $rf $mm]
        while {[$it has_next]} {
          set p [$it next]
          set tag [regsub {^[0-9]+ } [$p tag] {}]
          lappend rows [list $name $rf $mm $tag [binary encode hex [binary format f* [list [$p arrival] [$p required] [$p slack]]]]]
        }
        $it finish
      }
    }
  }
  foreach row [lsort -ascii $rows] {puts $tagfile $row}
  foreach edge {rise fall both} {
    set to [expr {$edge eq "both" ? "-to" : "-${edge}_to"}]
    set ends [find_timing_paths -scenes $corner $to $pin -path_delay max -group_path_count 48 -endpoint_path_count 16]
    set rows {}
    foreach p $ends {
      set tag [regsub {^[0-9]+ } [[$p path] tag] {}]
      set values [list [$p data_arrival_time] [$p data_required_time] [$p slack]]
      lappend rows [list $name $corner $edge $tag [binary encode hex [binary format f* $values]]]
    }
    foreach row [lsort -ascii $rows] { puts $candfile $row }
    foreach p [find_timing_paths -scenes $corner $to $pin -path_delay max -group_path_count 3 -endpoint_path_count 1] {
      puts $selectedfile [list $name $corner $edge [regsub {^[0-9]+ } [[$p path] tag] {}] [$p data_arrival_time] [$p data_required_time] [$p slack]]
    }
  }
}
close $tagfile
close $candfile
close $selectedfile
puts TIES_CHECKED
