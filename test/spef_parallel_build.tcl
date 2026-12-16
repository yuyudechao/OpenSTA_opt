# Compare RC networks, timing checks and endpoint slacks after parallel SPEF reads.
source helpers.tcl
read_liberty asap7_small.lib.gz
set verilog [make_result_file spef_parallel_build.v]
set spef [make_result_file spef_parallel_build.spef]
set v [open $verilog w]
set sp [open $spef w]
set input [open reg1_asap7_u1z.spef]
set fixture [read $input]
close $input
puts $sp [string range $fixture 0 [expr {[string first "*D_NET" $fixture] - 1}]]
puts $v {module top(clk, din);
  input clk, din;
  wire src;
  DFFHQx4_ASAP7_75t_R launch(.D(din), .CLK(clk), .Q(src));}
# Exceed one 256 KiB reader chunk with distinct nets and internal nodes.
for {set i 0} {$i < 2048} {incr i} {
  puts $v "wire n$i, q$i;
    BUFx2_ASAP7_75t_R b$i (.A(src), .Y(n$i));
    DFFHQx4_ASAP7_75t_R r$i (.D(n$i), .CLK(clk), .Q(q$i));"
  puts $sp "*D_NET n$i 6.0
*CONN
*I b${i}:Y O
*I r${i}:D I
*CAP
1 b${i}:Y 1.0
2 n${i}:1 2.0
3 r${i}:D 3.0
*RES
1 b${i}:Y n${i}:1 0.1
2 n${i}:1 r${i}:D 0.2
*END"
}
puts $v "endmodule"
close $v
close $sp
read_verilog $verilog
link_design top
create_clock -period 10 clk

foreach n {1 4} {
  sta::network_changed_non_sdc
  sta::set_thread_count $n
  set report [make_result_file spef_parallel_build_$n.rpt]
  sta::redirect_file_begin $report
  foreach options {{} {} {-replace}} {
    read_spef {*}$options $spef
    report_net n2047
    report_checks -through b2047/Y -digits 9 -fields {cap slew}
    foreach mm {min max} {
      set w [sta::worst_slack -$mm]
      set t [sta::total_negative_slack -$mm]
      lappend slacks($n) [binary format d* [list $w $t]]
    }
  }
  sta::redirect_file_end
  set input [open $report]
  set output($n) [read $input]
  close $input
}
if {$output(1) ne $output(4) || $slacks(1) ne $slacks(4)
    || ![string match "*Wire capacitance: 6.00*slack*12.00*slack*6.00*slack*" $output(4)]} {
  error "Inconsistent SPEF build, incremental annotation or timing"
}
puts "Parallel RC networks and timing matched"
