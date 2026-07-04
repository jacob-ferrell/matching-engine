# Tooling is added here as milestones land (see ../PLAN.md).
#
# Planned:
#   add_executable(generate_orders generate_orders.cpp)   # M8 — synthesize order flow
#   add_executable(replay          replay.cpp)            # deterministic order replay
#   target_include_directories(generate_orders PRIVATE ${CMAKE_SOURCE_DIR}/src)
#
# timestamp_utils (RDTSC calibration) can be reused from ../../market-data-feed/tools.
