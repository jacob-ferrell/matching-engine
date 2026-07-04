# Sources are added here as each milestone lands (see ../PLAN.md).
#
# Target layout the plan builds toward:
#
#   add_library(engine_lib
#       order_book.cpp          # M2 — price-time priority book (intrusive FIFO levels)
#       matching.cpp            # M3 — cross detection + match loop + order types
#       object_pool.cpp         # M1 — pre-allocated Order pool / free list
#       flat_hash_map.cpp       # M2 — order_id -> Order* index
#       exec_report.cpp         # M4 — private execution reports
#       market_data.cpp         # M5 — publish deltas in feed-handler binary format
#       mpsc_ring_buffer.cpp    # M6 — lock-free multi-producer ingress
#   )
#   target_include_directories(engine_lib PUBLIC ${PROJECT_SOURCE_DIR}/src)
#   add_executable(matching_engine main.cpp)
#   target_link_libraries(matching_engine PRIVATE engine_lib pthread)
#
# For now: a minimal buildable stub so the target exists and the scripts work.
add_executable(matching_engine main.cpp)
target_link_libraries(matching_engine PRIVATE pthread)
