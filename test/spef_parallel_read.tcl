# Compare ordered SPEF updates and diagnostics across serial and parallel reads.
source helpers.tcl
read_liberty asap7_small.lib.gz
read_verilog reg1_asap7.v
link_design top
create_clock -name clk -period 500 {clk1 clk2 clk3}

set source [open reg1_asap7_u1z.spef]
set fixture [read $source]
close $source
set pos [string first {*D_NET} $fixture]
set header [string range $fixture 0 [expr {$pos - 1}]]
append header "*NAME_MAP\n*1 u1z\n*2 u1\n*3 u2\n"
set block "*D_NET *1 0\n*CAP\n1 *2:Y 0.006:1:2\n*END\n"
set batch [string repeat $block 7000]
set tail "*D_NET *1 0\n*CAP\n1 *3:B 1.5e-3\n*RES\n1 *2:Y *3:B 0.01\n*END\n"

foreach format {plain gzip comment reduced malformed} {
  set path [make_result_file spef_parallel_read.spef]
  set stream [open $path wb]
  if {$format eq "gzip"} {
    zlib push gzip $stream
    fconfigure $stream -translation crlf
  }
  puts -nonewline $stream $header$batch
  if {$format eq "comment"} {
    puts $stream "/*\n[string repeat "*END\n" 60000]*/"
  }
  puts -nonewline $stream $batch$batch
  puts $stream "*D_NET missing 0\n*END"
  if {$format eq "reduced"} {
    puts $stream "*R_NET *1 0
*DRIVER *2:Y
*CELL INV
*C2_R1_C1 1 2 3"
    puts $stream "*LOADS
*RC *3:B 0.125
*END"
  } elseif {$format eq "malformed"} {
    puts $stream "*D_NET *1 0
*RES
1 *2:Y *3:B invalid
*END"
  } else {
    puts -nonewline $stream $tail
  }
  close $stream
  foreach threads {1 4} {
    sta::set_thread_count $threads
    read_spef -replace reg1_asap7_u1z.spef
    set report [make_result_file spef_parallel_read_${threads}.rpt]
    sta::redirect_file_begin $report
    set code($threads) [catch { read_spef $path } message($threads)]
    report_checks -through u1/Y -fields {cap slew} -digits 9
    sta::redirect_file_end
    set input [open $report]
    set output($threads) [read $input]
    close $input
  }
  if {$code(1) != ($format eq "malformed") || $code(1) != $code(4)
      || $message(1) ne $message(4) || $output(1) ne $output(4)
      || ![string match "*1650*missing*" $output(1)]
      || ![string match "*slack*" $output(1)]} {
    error "SPEF report or diagnostic mismatch for $format"
  }
  puts "$format matched"
}
