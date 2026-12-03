#include "audio/AppleAudioSource.h"

#include <AudioToolbox/ExtendedAudioFile.h>
#include <CoreFoundation/CoreFoundation.h>

#include <algorithm>
#include <cctype>
#include <string>

struct AppleAudioSource::State
{
    ma_data_source_base base{}; // must stay first: miniaudio casts the data source pointer to it

    ExtAudioFileRef file = nullptr;
    ma_uint32 channels = 0;
    ma_uint32 sampleRate = 0;
    ma_uint64 lengthFrames = 0;
    ma_uint64 cursor = 0;

    ~State()
    {
        if (file)
            ExtAudioFileDispose(file);
    }
};

namespace {

AppleAudioSource::State *stateOf(ma_data_source *dataSource)
{
    return reinterpret_cast<AppleAudioSource::State *>(dataSource);
}

ma_result onRead(ma_data_source *dataSource, void *framesOut, ma_uint64 frameCount, ma_uint64 *framesRead)
{
    AppleAudioSource::State *state = stateOf(dataSource);
    ma_uint64 done = 0;
    while (done < frameCount) {
        UInt32 frames = static_cast<UInt32>(std::min<ma_uint64>(frameCount - done, 1u << 16));
        AudioBufferList buffers;
        buffers.mNumberBuffers = 1;
        buffers.mBuffers[0].mNumberChannels = state->channels;
        buffers.mBuffers[0].mDataByteSize = frames * state->channels * sizeof(float);
        buffers.mBuffers[0].mData = static_cast<float *>(framesOut) + done * state->channels;
        if (ExtAudioFileRead(state->file, &frames, &buffers) != noErr || frames == 0)
            break;
        done += frames;
    }
    state->cursor += done;
    if (framesRead)
        *framesRead = done;
    return done == 0 ? MA_AT_END : MA_SUCCESS;
}

ma_result onSeek(ma_data_source *dataSource, ma_uint64 frameIndex)
{
    AppleAudioSource::State *state = stateOf(dataSource);
    if (ExtAudioFileSeek(state->file, static_cast<SInt64>(frameIndex)) != noErr)
        return MA_ERROR;
    state->cursor = frameIndex;
    return MA_SUCCESS;
}

ma_result onGetDataFormat(ma_data_source *dataSource, ma_format *format, ma_uint32 *channels, ma_uint32 *sampleRate,
                          ma_channel *channelMap, size_t channelMapCap)
{
    AppleAudioSource::State *state = stateOf(dataSource);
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

bool AppleAudioSource::handles(const std::filesystem::path &file)
{
    std::string extension = file.extension().string();
    std::transform(extension.begin(), extension.end(), extension.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return extension == ".m4a" || extension == ".mp4" || extension == ".aac";
}

std::unique_ptr<AppleAudioSource> AppleAudioSource::open(const std::filesystem::path &file)
{
    auto state = std::make_unique<State>();
    const std::string path = file.string(); // UTF-8 on Apple systems
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault,
                                                           reinterpret_cast<const UInt8 *>(path.c_str()),
                                                           static_cast<CFIndex>(path.size()), false);
    if (!url)
        return nullptr;
    const OSStatus opened = ExtAudioFileOpenURL(url, &state->file);
    CFRelease(url);
    if (opened != noErr)
        return nullptr;

    AudioStreamBasicDescription fileFormat{};
    UInt32 size = sizeof(fileFormat);
    if (ExtAudioFileGetProperty(state->file, kExtAudioFileProperty_FileDataFormat, &size, &fileFormat) != noErr
        || fileFormat.mChannelsPerFrame == 0 || fileFormat.mSampleRate <= 0)
        return nullptr;
    state->channels = fileFormat.mChannelsPerFrame;
    state->sampleRate = static_cast<ma_uint32>(fileFormat.mSampleRate);

    // Interleaved float32 at the file's own rate; miniaudio resamples.
    AudioStreamBasicDescription client{};
    client.mSampleRate = fileFormat.mSampleRate;
    client.mFormatID = kAudioFormatLinearPCM;
    client.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    client.mChannelsPerFrame = state->channels;
    client.mBitsPerChannel = 32;
    client.mFramesPerPacket = 1;
    client.mBytesPerFrame = state->channels * sizeof(float);
    client.mBytesPerPacket = client.mBytesPerFrame;
    if (ExtAudioFileSetProperty(state->file, kExtAudioFileProperty_ClientDataFormat, sizeof(client), &client) != noErr)
        return nullptr;

    SInt64 frames = 0;
    size = sizeof(frames);
    if (ExtAudioFileGetProperty(state->file, kExtAudioFileProperty_FileLengthFrames, &size, &frames) == noErr && frames > 0)
        state->lengthFrames = static_cast<ma_uint64>(frames);

    ma_data_source_config config = ma_data_source_config_init();
    config.vtable = &kVtable;
    if (ma_data_source_init(&config, &state->base) != MA_SUCCESS)
        return nullptr;
    return std::unique_ptr<AppleAudioSource>(new AppleAudioSource(std::move(state)));
}

AppleAudioSource::AppleAudioSource(std::unique_ptr<State> state)
    : m_state(std::move(state))
{
}

AppleAudioSource::~AppleAudioSource()
{
    ma_data_source_uninit(&m_state->base);
}

ma_data_source *AppleAudioSource::dataSource() const
{
    return &m_state->base;
}
