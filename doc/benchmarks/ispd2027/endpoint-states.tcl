# Compare full endpoint timing states independently of which path wins a report tie.
sta::find_requireds
set fp [open $::env(ISPD_STATES) w]
fconfigure $fp -buffersize 262144
set pins {}
foreach pin [sta::endpoints] {
  lappend pins [list [get_full_name $pin] $pin]
}
set state_count 0
foreach entry [lsort -ascii -index 0 $pins] {
  lassign $entry name pin
  set rows {}
  foreach vertex [$pin vertices] {
    set side [$vertex is_bidirect_driver]
    foreach rf {rise fall} {
      foreach mm {min max} {
        set it [$vertex path_iterator $rf $mm]
        while {[$it has_next]} {
          set path [$it next]
          # Parallel tag allocation may assign a different numeric identifier.
          set tag [regsub {^[0-9]+ } [$path tag] {}]
          set times [list [$path arrival] [$path required] [$path slack]]
          lappend rows [list $side $tag [binary encode hex [binary format f* $times]]]
          incr state_count
        }
        $it finish
      }
    }
  }
  puts $fp [list $name [lsort -ascii $rows]]
}
close $fp
puts "STATES [llength $pins] $state_count"
