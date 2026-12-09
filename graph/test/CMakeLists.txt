sta_module_tests("graph"
  TESTS
    advanced
    bidirect
    delay_corners
    delete_modify
    disconnect_load
    incremental
    modify
    operations
    parallel_build
    replace_cell_output_arc
    timing_edges
    vertex_edge_ops
    wire_inst_edges
)

add_subdirectory(cpp)
