#include "PitchAnalysis.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>
#include <multimedia/player_framework/native_avdemuxer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avsource.h>
#include <napi/native_api.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <stdexcept>

namespace {

constexpr int MAX_SECONDS = 61; // Includes codec padding on a 60-second recording.
constexpr auto DECODER_TIMEOUT = std::chrono::seconds(12);

void Check(OH_AVErrCode status, const char* operation)
{
    if (status != AV_ERR_OK) {
        throw std::runtime_error(std::string(operation) + ": " + std::to_string(status));
    }
}

struct PcmFormat {
    int32_t rate = 0;
    int32_t channels = 0;
    int32_t sampleFormat = SAMPLE_S16LE;

    void Update(OH_AVFormat* format)
    {
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUD_SAMPLE_RATE, &rate);
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUD_CHANNEL_COUNT, &channels);
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &sampleFormat);
    }
};

struct Pcm {
    std::vector<float> mono;
    int rate = 0;

    void Append(OH_AVBuffer* buffer, const OH_AVCodecBufferAttr& attr, const PcmFormat& format)
    {
        if (attr.size == 0) {
            return;
        }
        if (format.rate < 8000 || format.rate > 192000 || format.channels < 1 || format.channels > 8 ||
            (rate != 0 && rate != format.rate)) {
            throw std::runtime_error("Unsupported sample rate or channel count");
        }
        rate = format.rate;
        const int width = format.sampleFormat == SAMPLE_S16LE ? 2 : 4;
        if (format.sampleFormat != SAMPLE_S16LE && format.sampleFormat != SAMPLE_F32LE &&
            format.sampleFormat != SAMPLE_S32LE) {
            throw std::runtime_error("Unsupported decoded PCM format");
        }
        const uint8_t* bytes = OH_AVBuffer_GetAddr(buffer);
        const int capacity = OH_AVBuffer_GetCapacity(buffer);
        const int stride = width * format.channels;
        if (!bytes || attr.offset < 0 || attr.size < 0 || attr.offset > capacity ||
            attr.size > capacity - attr.offset || attr.size % stride != 0) {
            throw std::runtime_error("Invalid decoded PCM buffer");
        }
        const int frames = attr.size / stride;
        if (mono.size() + frames > static_cast<size_t>(rate) * MAX_SECONDS) {
            throw std::runtime_error("AUDIO_TOO_LONG");
        }
        bytes += attr.offset;
        for (int frame = 0; frame < frames; ++frame) {
            float sum = 0;
            for (int channel = 0; channel < format.channels; ++channel, bytes += width) {
                if (format.sampleFormat == SAMPLE_S16LE) {
                    int16_t value;
                    std::memcpy(&value, bytes, sizeof(value));
                    sum += value / 32768.0f;
                } else if (format.sampleFormat == SAMPLE_S32LE) {
                    int32_t value;
                    std::memcpy(&value, bytes, sizeof(value));
                    sum += static_cast<float>(value / 2147483648.0);
                } else {
                    float value;
                    std::memcpy(&value, bytes, sizeof(value));
                    sum += std::isfinite(value) ? std::clamp(value, -1.0f, 1.0f) : 0.0f;
                }
            }
            mono.push_back(sum / format.channels);
        }
    }
};

struct CodecBuffer {
    uint32_t index;
    OH_AVBuffer* data;
    PcmFormat format;
};

struct CodecEvents {
    std::mutex mutex;
    std::condition_variable ready;
    std::deque<CodecBuffer> input;
    std::deque<CodecBuffer> output;
    PcmFormat format;
    int32_t error = 0;
};

void OnError(OH_AVCodec*, int32_t error, void* data)
{
    auto& events = *static_cast<CodecEvents*>(data);
    std::lock_guard<std::mutex> lock(events.mutex);
    events.error = error;
    events.ready.notify_one();
}

void OnFormat(OH_AVCodec*, OH_AVFormat* format, void* data)
{
    auto& events = *static_cast<CodecEvents*>(data);
    std::lock_guard<std::mutex> lock(events.mutex);
    events.format.Update(format);
}

void OnInput(OH_AVCodec*, uint32_t index, OH_AVBuffer* buffer, void* data)
{
    auto& events = *static_cast<CodecEvents*>(data);
    std::lock_guard<std::mutex> lock(events.mutex);
    events.input.push_back({index, buffer, {}});
    events.ready.notify_one();
}

void OnOutput(OH_AVCodec*, uint32_t index, OH_AVBuffer* buffer, void* data)
{
    auto& events = *static_cast<CodecEvents*>(data);
    std::lock_guard<std::mutex> lock(events.mutex);
    events.output.push_back({index, buffer, events.format});
    events.ready.notify_one();
}

Pcm DecodeCompressed(OH_AVDemuxer* demuxer, uint32_t track, OH_AVFormat* config, const char* mime)
{
    CodecEvents events;
    events.format.Update(config);
    events.format.sampleFormat = SAMPLE_S16LE;
    OH_AVFormat_SetIntValue(config, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE);

    // Destroy the codec before the callback state goes out of scope.
    std::unique_ptr<OH_AVCodec, decltype(&OH_AudioCodec_Destroy)> codec(
        OH_AudioCodec_CreateByMime(mime, false), OH_AudioCodec_Destroy);
    if (!codec) {
        throw std::runtime_error("Unsupported audio codec");
    }
    Check(OH_AudioCodec_RegisterCallback(codec.get(), {OnError, OnFormat, OnInput, OnOutput}, &events),
        "Register decoder");
    Check(OH_AudioCodec_Configure(codec.get(), config), "Configure decoder");
    Check(OH_AudioCodec_Prepare(codec.get()), "Prepare decoder");
    Check(OH_AudioCodec_Start(codec.get()), "Start decoder");

    Pcm pcm;
    bool inputEnded = false;
    const auto deadline = std::chrono::steady_clock::now() + DECODER_TIMEOUT;
    while (std::chrono::steady_clock::now() < deadline) {
        std::unique_lock<std::mutex> lock(events.mutex);
        if (!events.ready.wait_until(lock, deadline, [&] {
            return events.error || !events.output.empty() || (!inputEnded && !events.input.empty());
        })) {
            break;
        }
        if (events.error) {
            throw std::runtime_error("Decode error: " + std::to_string(events.error));
        }
        const bool outputReady = !events.output.empty();
        auto& queue = outputReady ? events.output : events.input;
        const auto buffer = queue.front();
        queue.pop_front();
        lock.unlock();

        OH_AVCodecBufferAttr attr{};
        if (outputReady) {
            Check(OH_AVBuffer_GetBufferAttr(buffer.data, &attr), "Get PCM buffer");
            pcm.Append(buffer.data, attr, buffer.format);
            Check(OH_AudioCodec_FreeOutputBuffer(codec.get(), buffer.index), "Release PCM buffer");
            if (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) {
                Check(OH_AudioCodec_Stop(codec.get()), "Stop decoder");
                return pcm;
            }
        } else {
            Check(OH_AVDemuxer_ReadSampleBuffer(demuxer, track, buffer.data), "Read audio packet");
            Check(OH_AVBuffer_GetBufferAttr(buffer.data, &attr), "Get audio packet");
            inputEnded = (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
            Check(OH_AudioCodec_PushInputBuffer(codec.get(), buffer.index), "Send audio packet");
        }
    }
    throw std::runtime_error("Audio decoder timed out");
}

Pcm DecodePcm(OH_AVDemuxer* demuxer, uint32_t track, OH_AVFormat* config)
{
    PcmFormat format;
    format.Update(config);
    std::unique_ptr<OH_AVBuffer, decltype(&OH_AVBuffer_Destroy)> buffer(
        OH_AVBuffer_Create(1024 * 1024), OH_AVBuffer_Destroy);
    if (!buffer) {
        throw std::runtime_error("Cannot allocate PCM buffer");
    }
    const auto deadline = std::chrono::steady_clock::now() + DECODER_TIMEOUT;
    Pcm pcm;
    while (std::chrono::steady_clock::now() < deadline) {
        OH_AVCodecBufferAttr attr{};
        Check(OH_AVDemuxer_ReadSampleBuffer(demuxer, track, buffer.get()), "Read PCM packet");
        Check(OH_AVBuffer_GetBufferAttr(buffer.get(), &attr), "Get PCM packet");
        pcm.Append(buffer.get(), attr, format);
        if (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) {
            return pcm;
        }
    }
    throw std::runtime_error("PCM reader timed out");
}

Pcm Decode(int fd, int64_t size)
{
    using FormatPtr = std::unique_ptr<OH_AVFormat, decltype(&OH_AVFormat_Destroy)>;
    std::unique_ptr<OH_AVSource, decltype(&OH_AVSource_Destroy)> source(
        OH_AVSource_CreateWithFD(fd, 0, size), OH_AVSource_Destroy);
    if (!source) {
        throw std::runtime_error("Unsupported audio file");
    }
    FormatPtr metadata(OH_AVSource_GetSourceFormat(source.get()), OH_AVFormat_Destroy);
    int32_t count = 0;
    if (!metadata || !OH_AVFormat_GetIntValue(metadata.get(), OH_MD_KEY_TRACK_COUNT, &count)) {
        throw std::runtime_error("Cannot read audio metadata");
    }
    int64_t duration = 0;
    if (OH_AVFormat_GetLongValue(metadata.get(), OH_MD_KEY_DURATION, &duration) &&
        duration > MAX_SECONDS * 1000000LL) {
        throw std::runtime_error("AUDIO_TOO_LONG");
    }

    for (int32_t track = 0; track < count; ++track) {
        FormatPtr config(OH_AVSource_GetTrackFormat(source.get(), track), OH_AVFormat_Destroy);
        int32_t type = -1;
        const char* mime = nullptr;
        if (!config || !OH_AVFormat_GetIntValue(config.get(), OH_MD_KEY_TRACK_TYPE, &type) ||
            type != MEDIA_TYPE_AUD || !OH_AVFormat_GetStringValue(config.get(), OH_MD_KEY_CODEC_MIME, &mime) || !mime) {
            continue;
        }
        const std::string audioMime(mime);
        std::unique_ptr<OH_AVDemuxer, decltype(&OH_AVDemuxer_Destroy)> demuxer(
            OH_AVDemuxer_CreateWithSource(source.get()), OH_AVDemuxer_Destroy);
        if (!demuxer) {
            throw std::runtime_error("Cannot open audio demuxer");
        }
        Check(OH_AVDemuxer_SelectTrackByID(demuxer.get(), track), "Select audio track");
        if (audioMime == "audio/raw") {
            return DecodePcm(demuxer.get(), track, config.get());
        }
        return DecodeCompressed(demuxer.get(), track, config.get(), audioMime.c_str());
    }
    throw std::runtime_error("No audio track");
}

struct AnalysisJob {
    int32_t fd = -1;
    int64_t size = 0;
    std::optional<double> firstBeat;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string result;
    std::string error;
};

void AnalyzeOnWorker(napi_env, void* data)
{
    auto& job = *static_cast<AnalysisJob*>(data);
    try {
        const auto pcm = Decode(job.fd, job.size);
        if (pcm.mono.empty()) {
            throw std::runtime_error("Empty audio");
        }
        job.result = practice::AnalyzePitch(pcm.mono, pcm.rate, job.firstBeat);
    } catch (const std::exception& error) {
        job.error = error.what();
    }
}

void CompleteAnalysis(napi_env env, napi_status status, void* data)
{
    std::unique_ptr<AnalysisJob> job(static_cast<AnalysisJob*>(data));
    napi_value value;
    if (status == napi_ok && job->error.empty() &&
        napi_create_string_utf8(env, job->result.c_str(), job->result.size(), &value) == napi_ok) {
        napi_resolve_deferred(env, job->deferred, value);
    } else {
        napi_value message;
        napi_create_string_utf8(env, job->error.empty() ? "Audio analysis failed" : job->error.c_str(),
            NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &value);
        napi_reject_deferred(env, job->deferred, value);
    }
    napi_delete_async_work(env, job->work);
}

napi_value AnalyzeAudio(napi_env env, napi_callback_info info)
{
    size_t argc = 3;
    napi_value args[3];
    auto job = std::make_unique<AnalysisJob>();
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2 ||
        napi_get_value_int32(env, args[0], &job->fd) != napi_ok || job->fd < 0 ||
        napi_get_value_int64(env, args[1], &job->size) != napi_ok || job->size <= 0) {
        napi_throw_type_error(env, nullptr, "Expected a readable audio descriptor and file size");
        return nullptr;
    }
    if (argc == 3) {
        double firstBeat = 0;
        if (napi_get_value_double(env, args[2], &firstBeat) != napi_ok || !std::isfinite(firstBeat) ||
            firstBeat < 0 || firstBeat > MAX_SECONDS) {
            napi_throw_type_error(env, nullptr, "Expected a first-beat offset in seconds");
            return nullptr;
        }
        job->firstBeat = firstBeat;
    }
    napi_value promise;
    napi_value name;
    if (napi_create_promise(env, &job->deferred, &promise) != napi_ok ||
        napi_create_string_utf8(env, "AnalyzeAudio", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_async_work(env, nullptr, name, AnalyzeOnWorker, CompleteAnalysis, job.get(), &job->work) !=
        napi_ok || napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work) {
            napi_delete_async_work(env, job->work);
        }
        napi_throw_error(env, nullptr, "Could not start audio analysis");
        return nullptr;
    }
    job.release();
    return promise;
}

struct LivePitchJob {
    std::vector<int16_t> pcm;
    int32_t rate = 0;
    practice::PitchEstimate pitch;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
};

void EstimateOnWorker(napi_env, void* data)
{
    auto& job = *static_cast<LivePitchJob*>(data);
    std::vector<float> samples;
    samples.reserve(job.pcm.size());
    for (const int16_t sample : job.pcm) {
        samples.push_back(sample / 32768.0f);
    }
    job.pitch = practice::EstimateLivePitch(samples, job.rate);
}

void CompleteLivePitch(napi_env env, napi_status status, void* data)
{
    std::unique_ptr<LivePitchJob> job(static_cast<LivePitchJob*>(data));
    napi_value value;
    napi_value hz;
    napi_value confidence;
    if (status == napi_ok &&
        napi_create_object(env, &value) == napi_ok &&
        napi_create_double(env, job->pitch.hz, &hz) == napi_ok &&
        napi_create_double(env, job->pitch.confidence, &confidence) == napi_ok &&
        napi_set_named_property(env, value, "frequencyHz", hz) == napi_ok &&
        napi_set_named_property(env, value, "confidence", confidence) == napi_ok) {
        napi_resolve_deferred(env, job->deferred, value);
    } else {
        napi_value message;
        napi_create_string_utf8(env, "Live pitch analysis failed", NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &value);
        napi_reject_deferred(env, job->deferred, value);
    }
    napi_delete_async_work(env, job->work);
}

napi_value AnalyzePitchFrame(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value args[2];
    void* pcm = nullptr;
    size_t bytes = 0;
    auto job = std::make_unique<LivePitchJob>();
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2 ||
        napi_get_value_int32(env, args[1], &job->rate) != napi_ok ||
        (job->rate != 16000 && job->rate != 48000) ||
        napi_get_arraybuffer_info(env, args[0], &pcm, &bytes) != napi_ok ||
        !pcm || bytes != static_cast<size_t>(job->rate * 48 / 1000) * sizeof(int16_t)) {
        napi_throw_type_error(env, nullptr, "Expected 48 ms of mono PCM16 at 16 or 48 kHz");
        return nullptr;
    }
    job->pcm.resize(bytes / sizeof(int16_t));
    std::memcpy(job->pcm.data(), pcm, bytes);
    napi_value promise;
    napi_value name;
    if (napi_create_promise(env, &job->deferred, &promise) != napi_ok ||
        napi_create_string_utf8(env, "AnalyzePitchFrame", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_async_work(env, nullptr, name, EstimateOnWorker, CompleteLivePitch, job.get(), &job->work) !=
        napi_ok || napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work) {
            napi_delete_async_work(env, job->work);
        }
        napi_throw_error(env, nullptr, "Could not start live pitch analysis");
        return nullptr;
    }
    job.release();
    return promise;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_value function;
    napi_create_function(env, "analyzeAudio", NAPI_AUTO_LENGTH, AnalyzeAudio, nullptr, &function);
    napi_set_named_property(env, exports, "analyzeAudio", function);
    napi_create_function(env, "analyzePitchFrame", NAPI_AUTO_LENGTH, AnalyzePitchFrame, nullptr, &function);
    napi_set_named_property(env, exports, "analyzePitchFrame", function);
    return exports;
}

napi_module module = {
    1, 0, nullptr, Init, "pitchanalysis", nullptr, {nullptr}
};

} // namespace

extern "C" __attribute__((constructor)) void RegisterPitchAnalysis()
{
    napi_module_register(&module);
}
