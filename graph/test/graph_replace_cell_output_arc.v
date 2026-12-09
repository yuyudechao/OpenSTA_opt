module top(input a, input b, output cr, output sr, output cl, output sl);
  HAxp5_ASAP7_75t_R dut (.A(a), .B(b), .CON(cr), .SN(sr));
  HAxp5_ASAP7_75t_L ref_lvt (.A(a), .B(b), .CON(cl), .SN(sl));
endmodule
