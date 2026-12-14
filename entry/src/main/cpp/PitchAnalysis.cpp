#include "PitchAnalysis.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <iomanip>
#include <limits>
#include <locale>
#include <sstream>

namespace practice {
namespace {

constexpr int SAMPLE_RATE = 12000;
constexpr int HOP = 120;
constexpr double STEP = static_cast<double>(HOP) / SAMPLE_RATE;
constexpr double BEAT = 60.0 / 80.0;
constexpr float VOICED_RMS = 0.0032f; // About -50 dBFS, above the supplied room-noise sample.
constexpr int YIN_WINDOW = 360;
constexpr int YIN_MAX_LAG = 185;
constexpr double PI = 3.141592653589793;
constexpr std::array<int, 8> SCALE{0, 2, 4, 5, 7, 9, 11, 12};

struct Frame {
    double time;
    double hz;
    float rms;
    float flux;
};

struct Onset {
    double time;
    double hz;
    float strength;
};

struct Alignment {
    double cost = std::numeric_limits<double>::infinity();
    int rootMidi = 60;
    std::vector<int> matches;
};

double Midi(double hz)
{
    return 69.0 + 12.0 * std::log2(hz / 440.0);
}

std::vector<float> Resample(const std::vector<float>& input, int inputRate)
{
    if (inputRate == SAMPLE_RATE) {
        return input;
    }
    const double step = static_cast<double>(inputRate) / SAMPLE_RATE;
    const auto count = static_cast<size_t>(input.size() / step);
    std::vector<float> result(count);
    for (size_t i = 0; i < count; ++i) {
        const double from = i * step;
        const double to = (i + 1) * step;
        double total = 0;
        for (size_t j = static_cast<size_t>(from); j < input.size() && j < to; ++j) {
            const double overlap = std::min(to, j + 1.0) - std::max(from, static_cast<double>(j));
            total += input[j] * overlap;
        }
        result[i] = static_cast<float>(total / step);
    }
    return result;
}

PitchEstimate Yin(const float* samples)
{
    constexpr int MIN_LAG = 12;  // 1000 Hz
    constexpr float THRESHOLD = 0.20f;
    std::array<float, YIN_MAX_LAG + 1> normalized{};
    normalized[0] = 1;
    float total = 0;
    for (int lag = 1; lag <= YIN_MAX_LAG; ++lag) {
        float difference = 0;
        for (int i = 0; i < YIN_WINDOW; ++i) {
            const float delta = samples[i] - samples[i + lag];
            difference += delta * delta;
        }
        total += difference;
        normalized[lag] = total > 0 ? difference * lag / total : 1;
    }

    for (int lag = MIN_LAG; lag < YIN_MAX_LAG; ++lag) {
        if (normalized[lag] >= THRESHOLD) {
            continue;
        }
        while (lag < YIN_MAX_LAG && normalized[lag + 1] < normalized[lag]) {
            ++lag;
        }
        if (lag == YIN_MAX_LAG) {
            return {};
        }
        const double before = normalized[lag - 1];
        const double at = normalized[lag];
        const double after = normalized[lag + 1];
        const double curvature = before - 2 * at + after;
        const double offset = curvature > 0 ? 0.5 * (before - after) / curvature : 0;
        return {SAMPLE_RATE / (lag + std::clamp(offset, -0.5, 0.5)), 1.0 - at};
    }
    return {};
}

class SpectralFlux {
public:
    float Measure(const float* samples)
    {
        std::array<std::complex<float>, SIZE> bins{};
        for (int i = 0, j = 0; i < SIZE; ++i) {
            bins[j] = samples[i] * window_[i];
            int bit = SIZE / 2;
            while (bit > 0 && (j & bit)) {
                j ^= bit;
                bit >>= 1;
            }
            j ^= bit;
        }
        for (int length = 2; length <= SIZE; length *= 2) {
            for (int start = 0; start < SIZE; start += length) {
                for (int k = 0; k < length / 2; ++k) {
                    const auto even = bins[start + k];
                    const auto odd = bins[start + k + length / 2] * roots_[k * SIZE / length];
                    bins[start + k] = even + odd;
                    bins[start + k + length / 2] = even - odd;
                }
            }
        }
        float flux = 0;
        for (int k = 2; k < SIZE / 2; ++k) {
            const float magnitude = std::log1p(40 * std::abs(bins[k]));
            flux += std::max(0.0f, magnitude - previous_[k]);
            previous_[k] = magnitude;
        }
        return flux;
    }

    SpectralFlux()
    {
        for (int i = 0; i < SIZE; ++i) {
            window_[i] = static_cast<float>(0.5 - 0.5 * std::cos(2 * PI * i / (SIZE - 1)));
        }
        for (int k = 0; k < SIZE / 2; ++k) {
            roots_[k] = std::polar(1.0f, static_cast<float>(-2 * PI * k / SIZE));
        }
    }

private:
    static constexpr int SIZE = 256;
    std::array<float, SIZE> window_{};
    std::array<std::complex<float>, SIZE / 2> roots_{};
    std::array<float, SIZE / 2> previous_{};
};

std::vector<Frame> ExtractFrames(const std::vector<float>& input)
{
    constexpr int HALF_WINDOW = 273;
    std::vector<float> padded(input.size() + 2 * HALF_WINDOW, 0);
    std::copy(input.begin(), input.end(), padded.begin() + HALF_WINDOW);
    std::vector<Frame> frames;
    SpectralFlux flux;
    for (size_t center = 0; center < input.size(); center += HOP) {
        float energy = 0;
        for (int i = 0; i < HALF_WINDOW * 2; ++i) {
            const float value = padded[center + i];
            energy += value * value;
        }
        const float rms = std::sqrt(energy / (HALF_WINDOW * 2));
        const double hz = rms >= VOICED_RMS ? Yin(padded.data() + center).hz : 0;
        frames.push_back({static_cast<double>(center) / SAMPLE_RATE, hz, rms,
            flux.Measure(padded.data() + center + HALF_WINDOW - 128)});
    }
    return frames;
}

double MedianPitch(const std::vector<Frame>& frames, size_t from, size_t to)
{
    std::vector<double> pitches;
    for (size_t i = from; i < to; ++i) {
        if (frames[i].hz > 0) {
            pitches.push_back(frames[i].hz);
        }
    }
    if (pitches.size() < 7) {
        return 0;
    }
    auto middle = pitches.begin() + pitches.size() / 2;
    std::nth_element(pitches.begin(), middle, pitches.end());
    return *middle;
}

std::vector<Onset> DetectOnsets(const std::vector<Frame>& frames)
{
    std::vector<Onset> notes;
    if (frames.empty()) {
        return notes;
    }
    const float strongest = std::max_element(frames.begin(), frames.end(),
        [](const Frame& a, const Frame& b) { return a.flux < b.flux; })->flux;
    for (size_t i = 0; i < frames.size(); ++i) {
        const size_t from = i > 12 ? i - 12 : 0;
        const size_t to = std::min(i + 13, frames.size());
        const auto peak = std::max_element(frames.begin() + from, frames.begin() + to,
            [](const Frame& a, const Frame& b) { return a.flux < b.flux; });
        if (peak != frames.begin() + i || frames[i].flux < std::max(4.0f, strongest * 0.08f)) {
            continue;
        }
        const double hz = MedianPitch(frames, std::min(i + 5, frames.size()), std::min(i + 23, frames.size()));
        if (hz == 0) {
            continue;
        }
        const float beforeRms = frames[i > 5 ? i - 5 : 0].rms;
        const float afterRms = frames[std::min(i + 4, frames.size() - 1)].rms;
        if (afterRms < VOICED_RMS || (afterRms < 0.95f * beforeRms && frames[i].flux < strongest * 0.30f)) {
            continue;
        }
        if (!notes.empty()) {
            const double gap = frames[i].time - notes.back().time;
            const double change = std::abs(Midi(hz) - Midi(notes.back().hz));
            // In this scale exercise a much stronger attack at the same pitch shortly
            // after a quiet preview is the onset to align against the reference.
            if (gap < 0.45 && change < 0.45 && afterRms > notes.back().strength * 2.5f) {
                notes.back() = {frames[i].time, hz, afterRms};
                continue;
            }
            if (gap < 0.13 || (change < 0.45 && afterRms < beforeRms * 1.35f)) {
                continue;
            }
        }
        notes.push_back({frames[i].time, hz, afterRms});
    }

    // A soft attack can still be the first note even when the spectral threshold misses it.
    if (notes.empty()) {
        for (size_t i = 0; i + 14 < frames.size(); ++i) {
            const double hz = MedianPitch(frames, i, i + 14);
            if (hz > 0) {
                notes.push_back({frames[i].time, hz, frames[i].rms});
                break;
            }
        }
    }
    return notes;
}

Alignment Align(const std::vector<Onset>& notes, int root, size_t count, double origin)
{
    // DTW with separate penalties for the horizontal and vertical moves. Diagonal moves
    // are the one-to-one matches. The input times themselves are never warped.
    constexpr double GAP = 2.0;
    constexpr int DIAGONAL = 1;
    constexpr int EXTRA = 2;
    constexpr int MISSING = 3;
    struct Cell {
        double cost;
        int move;
    };
    const size_t columns = count + 1;
    std::vector<Cell> grid((notes.size() + 1) * columns);
    for (size_t j = 1; j <= count; ++j) {
        grid[j] = {GAP * j, MISSING};
    }
    for (size_t i = 1; i <= notes.size(); ++i) {
        grid[i * columns] = {GAP * i, EXTRA};
        for (size_t j = 1; j <= count; ++j) {
            const auto& note = notes[i - 1];
            const double pitch = std::abs(Midi(note.hz) - root - SCALE[j - 1]);
            const double time = std::abs(note.time - origin - (j - 1) * BEAT);
            const double local = pitch + std::min(0.6, time * 0.35);
            auto& cell = grid[i * columns + j];
            cell = {grid[(i - 1) * columns + j - 1].cost + local, DIAGONAL};
            const double stretch = GAP + std::min(0.6, local * 0.2);
            const double extra = grid[(i - 1) * columns + j].cost + stretch;
            const double missing = grid[i * columns + j - 1].cost + stretch;
            if (extra < cell.cost) {
                cell = {extra, EXTRA};
            }
            if (missing < cell.cost) {
                cell = {missing, MISSING};
            }
        }
    }
    Alignment result{grid.back().cost, root, std::vector<int>(count, -1)};
    size_t i = notes.size();
    size_t j = count;
    while (i > 0 || j > 0) {
        const int move = grid[i * columns + j].move;
        if (move == DIAGONAL) {
            result.matches[j - 1] = static_cast<int>(i - 1);
            --i;
            --j;
        } else if (move == EXTRA) {
            --i;
        } else {
            --j;
        }
    }
    return result;
}

Alignment MatchScale(const std::vector<Onset>& notes, double origin)
{
    Alignment best;
    for (int root = 36; root <= 72; root += 12) {
        for (size_t count : {7, 8}) {
            auto candidate = Align(notes, root, count, origin);
            if (candidate.cost < best.cost) {
                best = std::move(candidate);
            }
        }
    }
    return best;
}

std::string MakeJson(double duration, const std::vector<Frame>& frames, const std::vector<Onset>& onsets,
    std::optional<double> firstBeat)
{
    std::ostringstream out;
    out.imbue(std::locale::classic());
    out << std::fixed << std::setprecision(4) << "{\"duration\":" << duration
        << ",\"guided\":" << (firstBeat ? "true" : "false") << ",\"points\":[";
    bool first = true;
    for (const auto& frame : frames) {
        if (frame.hz > 0) {
            out << (first ? "" : ",") << "{\"time\":" << frame.time << ",\"hz\":" << frame.hz << '}';
            first = false;
        }
    }
    out << "],\"onsets\":[";
    for (size_t i = 0; i < onsets.size(); ++i) {
        out << (i ? "," : "") << onsets[i].time;
    }
    out << "],\"notes\":[";
    size_t unmatched = onsets.size();
    if (!onsets.empty()) {
        double origin = firstBeat.value_or(onsets.front().time);
        const auto match = MatchScale(onsets, origin);
        if (!firstBeat) {
            for (size_t j = 0; j < match.matches.size(); ++j) {
                if (match.matches[j] >= 0) {
                    origin = onsets[match.matches[j]].time - j * BEAT;
                    break;
                }
            }
        }
        for (size_t j = 0; j < match.matches.size(); ++j) {
            const int index = match.matches[j];
            const int midi = match.rootMidi + SCALE[j];
            const double expected = origin + j * BEAT;
            out << (j ? "," : "") << "{\"midi\":" << midi << ",\"expected\":" << expected;
            if (index >= 0) {
                const auto& note = onsets[index];
                out << ",\"actual\":" << note.time << ",\"hz\":" << note.hz
                    << ",\"cents\":" << 100 * (Midi(note.hz) - midi);
                --unmatched;
            }
            out << '}';
        }
    }
    out << "],\"unmatchedOnsets\":" << unmatched << '}';
    return out.str();
}

} // namespace

PitchEstimate EstimateLivePitch(const std::vector<float>& samples, int sampleRate)
{
    const auto pcm = Resample(samples, sampleRate);
    if (pcm.size() < YIN_WINDOW + YIN_MAX_LAG) {
        return {};
    }
    // Check the newest 16 ms so a quiet tail cannot keep drawing a previous note.
    constexpr size_t TAIL = SAMPLE_RATE * 16 / 1000;
    float sum = 0;
    float squared = 0;
    for (auto it = pcm.end() - TAIL; it != pcm.end(); ++it) {
        sum += *it;
        squared += *it * *it;
    }
    const float mean = sum / TAIL;
    if (squared / TAIL - mean * mean < VOICED_RMS * VOICED_RMS) {
        return {};
    }
    return Yin(pcm.data());
}

std::string AnalyzePitch(const std::vector<float>& samples, int sampleRate, std::optional<double> firstBeat)
{
    auto frames = ExtractFrames(Resample(samples, sampleRate));
    const auto voicedFrames = std::count_if(frames.begin(), frames.end(), [](const Frame& frame) {
        return frame.hz > 0;
    });
    if (voicedFrames < 15) {
        // Short periodic noises such as a click or a mechanical hum can briefly pass YIN.
        frames.clear();
    }
    return MakeJson(static_cast<double>(samples.size()) / sampleRate, frames, DetectOnsets(frames), firstBeat);
}

} // namespace practice
