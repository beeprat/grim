#include "audio/NdkAudioSource.h"

#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <media/NdkMediaFormat.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cstring>
#include <string>
#include <vector>

struct NdkAudioSource::State
{
    ma_data_source_base base{}; // must stay first: miniaudio casts the data source pointer to it

    int fd = -1;
    AMediaExtractor *extractor = nullptr;
    AMediaCodec *codec = nullptr;
    ma_uint32 channels = 0;
    ma_uint32 sampleRate = 0;
    bool floatOutput = false; // else 16-bit PCM
    ma_uint64 lengthFrames = 0;
    ma_uint64 cursor = 0;
    bool inputDone = false;
    bool outputDone = false;

    std::vector<float> pending;
    size_t pendingOffset = 0;
    bool trimAfterSeek = false;
    ma_uint64 seekTarget = 0;

    ~State()
    {
        if (codec) {
            AMediaCodec_stop(codec);
            AMediaCodec_delete(codec);
        }
        if (extractor)
            AMediaExtractor_delete(extractor);
        if (fd >= 0)
            close(fd);
    }

    void readFormat(AMediaFormat *format)
    {
        int32_t value = 0;
        if (AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &value))
            channels = static_cast<ma_uint32>(value);
        if (AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_SAMPLE_RATE, &value))
            sampleRate = static_cast<ma_uint32>(value);
        if (AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_PCM_ENCODING, &value))
            floatOutput = value == 4; // AudioFormat.ENCODING_PCM_FLOAT
    }

    void feed()
    {
        if (inputDone)
            return;
        const ssize_t index = AMediaCodec_dequeueInputBuffer(codec, 2000);
        if (index < 0)
            return;
        size_t capacity = 0;
        uint8_t *buffer = AMediaCodec_getInputBuffer(codec, index, &capacity);
        const ssize_t size = AMediaExtractor_readSampleData(extractor, buffer, capacity);
        if (size < 0) {
            inputDone = true;
            AMediaCodec_queueInputBuffer(codec, index, 0, 0, 0, AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
            return;
        }
        AMediaCodec_queueInputBuffer(codec, index, 0, size, AMediaExtractor_getSampleTime(extractor), 0);
        AMediaExtractor_advance(extractor);
    }

    // Decodes the next output buffer into `pending`. False at end of stream or on error.
    bool fill()
    {
        for (int tries = 0; tries < 200 && !outputDone; ++tries) {
            feed();
            AMediaCodecBufferInfo info{};
            const ssize_t index = AMediaCodec_dequeueOutputBuffer(codec, &info, 2000);
            if (index == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
                AMediaFormat *format = AMediaCodec_getOutputFormat(codec);
                readFormat(format);
                AMediaFormat_delete(format);
                continue;
            }
            if (index < 0)
                continue;
            if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)
                outputDone = true;
            size_t capacity = 0;
            const uint8_t *data = AMediaCodec_getOutputBuffer(codec, index, &capacity) + info.offset;
            if (floatOutput) {
                pending.assign(reinterpret_cast<const float *>(data),
                               reinterpret_cast<const float *>(data) + info.size / sizeof(float));
            } else {
                const auto *samples = reinterpret_cast<const int16_t *>(data);
                pending.resize(info.size / sizeof(int16_t));
                for (size_t i = 0; i < pending.size(); ++i)
                    pending[i] = samples[i] / 32768.0f;
            }
            AMediaCodec_releaseOutputBuffer(codec, index, false);
            pendingOffset = 0;
            if (trimAfterSeek) {
                trimAfterSeek = false;
                const auto frameStart = static_cast<ma_uint64>(std::max<int64_t>(0, info.presentationTimeUs))
                                        * sampleRate / 1000000;
                if (seekTarget > frameStart)
                    pendingOffset = std::min<size_t>((seekTarget - frameStart) * channels, pending.size());
            }
            if (!pending.empty())
                return true;
        }
        return false;
    }
};

namespace {

NdkAudioSource::State *stateOf(ma_data_source *dataSource)
{
    return reinterpret_cast<NdkAudioSource::State *>(dataSource);
}

ma_result onRead(ma_data_source *dataSource, void *framesOut, ma_uint64 frameCount, ma_uint64 *framesRead)
{
    NdkAudioSource::State *state = stateOf(dataSource);
    auto *out = static_cast<float *>(framesOut);
    ma_uint64 done = 0;
    while (done < frameCount) {
        if (state->pendingOffset >= state->pending.size()) {
            if (!state->fill())
                break;
            continue;
        }
        const ma_uint64 available = (state->pending.size() - state->pendingOffset) / state->channels;
        const ma_uint64 count = std::min(frameCount - done, available);
        std::memcpy(out + done * state->channels, state->pending.data() + state->pendingOffset,
                    count * state->channels * sizeof(float));
        state->pendingOffset += count * state->channels;
        done += count;
    }
    state->cursor += done;
    if (framesRead)
        *framesRead = done;
    return done == 0 ? MA_AT_END : MA_SUCCESS;
}

ma_result onSeek(ma_data_source *dataSource, ma_uint64 frameIndex)
{
    NdkAudioSource::State *state = stateOf(dataSource);
    const auto timeUs = static_cast<int64_t>(frameIndex * 1000000 / state->sampleRate);
    if (AMediaExtractor_seekTo(state->extractor, timeUs, AMEDIAEXTRACTOR_SEEK_PREVIOUS_SYNC) != AMEDIA_OK)
        return MA_ERROR;
    AMediaCodec_flush(state->codec);
    state->inputDone = state->outputDone = false;
    state->pending.clear();
    state->pendingOffset = 0;
    state->cursor = frameIndex;
    state->seekTarget = frameIndex;
    state->trimAfterSeek = true;
    return MA_SUCCESS;
}

ma_result onGetDataFormat(ma_data_source *dataSource, ma_format *format, ma_uint32 *channels, ma_uint32 *sampleRate,
                          ma_channel *channelMap, size_t channelMapCap)
{
    const NdkAudioSource::State *state = stateOf(dataSource);
    if (format)
        *format = ma_format_f32;
    if (channels)
        *channels = state->channels;
    if (sampleRate)
        *sampleRate = state->sampleRate;
    if (channelMap)
        ma_channel_map_init_standard(ma_standard_channel_map_default, channelMap, channelMapCap, state->channels);
    return MA_SUCCESS;
}

ma_result onGetCursor(ma_data_source *dataSource, ma_uint64 *cursor)
{
    *cursor = stateOf(dataSource)->cursor;
    return MA_SUCCESS;
}

ma_result onGetLength(ma_data_source *dataSource, ma_uint64 *length)
{
    *length = stateOf(dataSource)->lengthFrames;
    return MA_SUCCESS;
}

ma_data_source_vtable kVtable = {onRead, onSeek, onGetDataFormat, onGetCursor, onGetLength, nullptr, 0};

} // namespace

bool NdkAudioSource::handles(const std::filesystem::path &file)
{
    std::string extension = file.extension().string();
    std::transform(extension.begin(), extension.end(), extension.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return extension == ".m4a" || extension == ".mp4" || extension == ".aac";
}

std::unique_ptr<NdkAudioSource> NdkAudioSource::open(const std::filesystem::path &file)
{
    auto state = std::make_unique<State>();
    state->fd = ::open(file.c_str(), O_RDONLY | O_CLOEXEC);
    struct stat info{};
    if (state->fd < 0 || fstat(state->fd, &info) != 0)
        return nullptr;
    state->extractor = AMediaExtractor_new();
    if (AMediaExtractor_setDataSourceFd(state->extractor, state->fd, 0, info.st_size) != AMEDIA_OK)
        return nullptr;

    const size_t trackCount = AMediaExtractor_getTrackCount(state->extractor);
    for (size_t i = 0; i < trackCount && !state->codec; ++i) {
        AMediaFormat *format = AMediaExtractor_getTrackFormat(state->extractor, i);
        const char *mime = nullptr;
        if (AMediaFormat_getString(format, AMEDIAFORMAT_KEY_MIME, &mime) && std::strncmp(mime, "audio/", 6) == 0) {
            AMediaExtractor_selectTrack(state->extractor, i);
            state->readFormat(format);
            state->floatOutput = false;
            int64_t durationUs = 0;
            if (AMediaFormat_getInt64(format, AMEDIAFORMAT_KEY_DURATION, &durationUs))
                state->lengthFrames = static_cast<ma_uint64>(durationUs) * state->sampleRate / 1000000;
            state->codec = AMediaCodec_createDecoderByType(mime);
            if (state->codec && (AMediaCodec_configure(state->codec, format, nullptr, nullptr, 0) != AMEDIA_OK
                                 || AMediaCodec_start(state->codec) != AMEDIA_OK)) {
                AMediaCodec_delete(state->codec);
                state->codec = nullptr;
            }
        }
        AMediaFormat_delete(format);
    }
    if (!state->codec || state->channels == 0 || state->sampleRate == 0)
        return nullptr;

    ma_data_source_config config = ma_data_source_config_init();
    config.vtable = &kVtable;
    if (ma_data_source_init(&config, &state->base) != MA_SUCCESS)
        return nullptr;
    return std::unique_ptr<NdkAudioSource>(new NdkAudioSource(std::move(state)));
}

NdkAudioSource::NdkAudioSource(std::unique_ptr<State> state)
    : m_state(std::move(state))
{
}

NdkAudioSource::~NdkAudioSource()
{
    ma_data_source_uninit(&m_state->base);
}

ma_data_source *NdkAudioSource::dataSource() const
{
    return &m_state->base;
}
