# Compare graph levels and ordered fanin/fanout after serial and parallel builds.
read_liberty ../../test/nangate45/Nangate45_typ.lib

proc graph_snapshot {} {
  set vertices [sta::vertex_iterator]
  set data {}
  while {[$vertices has_next]} {
    set vertex [$vertices next]
    set entry [list [get_full_name [$vertex pin]] \
                    [$vertex is_bidirect_driver] [$vertex level]]
    foreach direction {in_edge_iterator out_edge_iterator} {
      set iter [$vertex $direction]
      set adjacent {}
      while {[$iter has_next]} {
        set edge [$iter next]
        lappend adjacent [$edge to_string]
      }
      $iter finish
      lappend entry $adjacent
    }
    lappend data $entry
  }
  $vertices finish
  return $data
}

foreach variant {single multidriver bidirect} {
  set stream [file tempfile netlist]
  puts $stream {module slice(a,b,clk,q);
    input a,b,clk; output q; wire n1,n2;
    BUF_X1 buf1(.A(a),.Z(n1));
    AND2_X1 and1(.A1(n1),.A2(b),.ZN(n2));
    DFF_X1 ff1(.D(n2),.CK(clk),.Q(q));
  endmodule}
  if {$variant eq "bidirect"} {
    puts $stream {module top(a,b,clk,q); inout a; input b,clk; output q;}
  } else {
    puts $stream {module top(a,b,clk,q); input a,b,clk; output q;}
  }
  puts $stream {wire src; BUF_X1 driver(.A(a),.Z(src));}
  if {$variant eq "multidriver"} {
    puts $stream {BUF_X1 other(.A(b),.Z(src));}
  }
  for {set i 0} {$i < 320} {incr i} {
    puts $stream "wire q$i; slice s${i}(.a(src),.b(b),.clk(clk),.q(q$i));"
  }
  puts $stream {assign q = q0; endmodule}
  close $stream

  sta::set_thread_count 1
  read_verilog $netlist
  file delete $netlist
  link_design top
  set reference [graph_snapshot]
  sta::network_changed_non_sdc
  sta::set_thread_count 4
  if {[graph_snapshot] ne $reference} {
    error "parallel graph differs for $variant"
  }
  puts "$variant [llength $reference] vertices"
}
