cmake_minimum_required(VERSION 3.5)
project(practice_pitch LANGUAGES CXX)

add_library(pitchanalysis SHARED PitchAnalysis.cpp AudioAnalysisModule.cpp)
target_compile_features(pitchanalysis PRIVATE cxx_std_17)
target_link_libraries(pitchanalysis PRIVATE libace_napi.z.so libnative_media_acodec.so
    libnative_media_avsource.so libnative_media_avdemuxer.so libnative_media_core.so
    libnative_media_codecbase.so)
