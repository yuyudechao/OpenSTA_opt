# Resolve a child net named in a top-level SPEF to the network used by its driver.
source helpers.tcl
read_liberty asap7_small.lib.gz
read_verilog spef_hier_reduce.v
link_design top

set spef [make_result_file spef_hier_top.spef]
set input [open spef_hier_reduce.spef]
set header [read $input]
close $input
set output [open $spef w]
puts $output [string range $header 0 [expr {[string first "*PORTS" $header] - 1}]]
puts $output {*D_NET sub1/out 4.0
*CONN
*I sub1/u1:Y O
*I u2:A I
*CAP
1 sub1/u1:Y 1
2 u2:A 3
*RES
1 sub1/u1:Y u2:A 0.1
*END}
close $output

foreach mode {detailed reduced} {
  if {$mode eq "detailed"} {
    read_spef $spef
  } else {
    read_spef -replace -reduce $spef
  }
  set report [make_result_file spef_hier_top.rpt]
  sta::redirect_file_begin $report
  report_net n1
  report_parasitic_annotation
  sta::redirect_file_end
  set input [open $report]
  set result($mode) [read $input]
  close $input
}
if {$result(detailed) ne $result(reduced)
    || ![string match "*Wire capacitance: 4.00*" $result(detailed)]
    || ![string match "*Found 2 unannotated drivers.*" $result(detailed)]} {
  error "Incorrect parasitics on the parent net n1"
}
puts -nonewline $result(detailed)
