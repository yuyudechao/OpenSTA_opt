# Compare serial and parallel Liberty model construction and diagnostics.
source helpers.tcl

proc read_bytes {path} {
  set stream [open $path rb]
  set bytes [read $stream]
  close $stream
  return $bytes
}

set original [zlib gunzip [read_bytes asap7_small.lib.gz]]
set cell "cell (AND2x2_ASAP7_75t_R)"
# Cross multiple batches before encountering any exceptional syntax.
set prefix ""
for {set i 0} {$i < 100} {incr i} {
  append prefix "cell (filler_$i) { area : 0.1; }\n  "
}
foreach variant {gzip warning comment interleaved variable empty malformed} {
  set extra ""
  switch $variant {
    gzip {
      # Force a scanner refill inside a string, then read a short quoted name.
      set long_name "long_[string repeat q 32768]_end"
      set extra "cell (\"$long_name\") { area : 0.2; }\n  cell (\"short\") {}"
    }
    warning { set extra "cell () {}" }
    comment { set extra "/*\ncell (fake) {}\n*/" }
    interleaved { set extra "default_max_transition : 2.25;" }
    variable { set extra "my_area = 0.4;\n  cell (custom) { area : my_area; }" }
    empty { set extra "cell (custom) { custom_attr (); define (); }" }
    malformed { set extra "cell (bad) { area : ; }" }
  }
  set text [string map [list $cell "$prefix$extra\n  $cell"] $original]
  set path [make_result_file liberty_parallel_read.lib]
  set log [make_result_file liberty_parallel_read.messages]
  set dump [make_result_file liberty_parallel_read.dump]
  foreach threads {1 4} {
    sta::set_thread_count $threads
    set name test_${variant}_$threads
    set data [string map [list asap7_small $name] $text]
    set stream [open $path wb]
    if {$variant eq "gzip"} { set data [zlib gzip $data] }
    puts -nonewline $stream $data
    close $stream

    sta::redirect_file_begin $log
    set code [catch {read_liberty $path} msg]
    sta::redirect_file_end
    if {$code != ($variant eq "malformed")} { error "unexpected result $msg" }
    set result [list $code $msg [read_bytes $log]]
    if {!$code} {
      if {$variant eq "gzip"} {
        foreach cell_name [list $long_name short] {
          if {[llength [get_lib_cells $name/$cell_name]] != 1} {
            error "lost quoted cell name"
          }
        }
      }
      sta::write_liberty_cmd [lindex [get_libs $name] 0] $dump
      lappend result [read_bytes $dump]
    }
    set output($threads) [string map [list $name asap7_small] $result]
  }
  if {$output(1) ne $output(4)} { error "$variant differs with 4 threads" }
  if {$variant eq "warning" && ![string match "*cell missing name*" $output(1)]} {
    error "missing diagnostic"
  }
  puts "$variant matched"
}
