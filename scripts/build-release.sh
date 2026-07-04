#!/bin/bash
cmake -B build-release -DCMAKE_BUILD_TYPE=Release && cmake --build build-release --target matching_engine
