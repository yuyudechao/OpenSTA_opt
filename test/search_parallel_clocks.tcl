# Compare propagated clocks, filtered paths and slack across worker counts.
source helpers.tcl
read_liberty asap7_small.lib.gz
set path [make_result_file search_parallel_clocks.v]
set stream [open $path w]
puts $stream {module top(input clk, input din);}
# Distinct clock drivers force the clock and tag tables to grow concurrently.
for {set i 0} {$i < 512} {incr i} {
  puts $stream "wire c$i, q$i, d$i, out$i;
    BUFx2_ASAP7_75t_R cb$i (.A(clk), .Y(c$i));
    DFFHQx4_ASAP7_75t_R launch$i (.D(din), .CLK(c$i), .Q(q$i));
    BUFx2_ASAP7_75t_R b$i (.A(q$i), .Y(d$i));
    DFFHQx4_ASAP7_75t_R capture$i (.D(d$i), .CLK(clk), .Q(out$i));"
}
puts $stream endmodule
close $stream
read_verilog $path
link_design top
create_clock -period 10 clk
set_propagated_clock [get_clocks clk]

foreach n {1 4} {
  sta::network_changed_non_sdc
  sta::set_thread_count $n
  set report [make_result_file search_parallel_clocks_$n.rpt]
  sta::redirect_file_begin $report
  foreach i {511 7 511} {
    report_checks -through b$i/Y -path_delay min_max -digits 9 -fields {cap slew}
    foreach mm {min max} {
      set w [sta::worst_slack -$mm]
      set t [sta::total_negative_slack -$mm]
      lappend slacks($n) [binary format d* [list $w $t]]
    }
  }
  sta::redirect_file_end
  set stream [open $report]
  set output($n) [read $stream]
  close $stream
}
if {$output(1) ne $output(4) || $slacks(1) ne $slacks(4)
    || ![string match "*launch511*slack*launch7*slack*" $output(4)]} {
  error "parallel clock propagation mismatch"
}
puts "Propagated clocks, filtered paths and slacks matched"
