#pragma once

#include <string>
#include <vector>
#include <optional>

namespace practice {

struct PitchEstimate {
    double hz = 0;
    double confidence = 0;
};

PitchEstimate EstimateLivePitch(const std::vector<float>& samples, int sampleRate);

// The samples are mono PCM normalized to [-1, 1]. Timestamps are in the original clip's seconds.
std::string AnalyzePitch(const std::vector<float>& samples, int sampleRate,
    std::optional<double> firstBeat = std::nullopt);

}
