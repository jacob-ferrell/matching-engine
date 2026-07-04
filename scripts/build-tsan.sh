#!/bin/bash
cmake -B build-tsan -DCMAKE_BUILD_TYPE=TSan && cmake --build build-tsan --target matching_engine
