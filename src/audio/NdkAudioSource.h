#pragma once

#include <miniaudio.h>

#include <filesystem>
#include <memory>

// Android counterpart of MfAudioSource: decodes AAC / M4A with the NDK's AMediaExtractor + AMediaCodec into
// float PCM, exposed as a miniaudio data source. Same interface, picked through AacSource.h.
//
// shortcut: decoding runs on whatever thread reads the data source (the mixing thread), like MfAudioSource.
class NdkAudioSource
{
public:
    static bool handles(const std::filesystem::path &file);
    // nullptr if the platform cannot open or decode the file.
    static std::unique_ptr<NdkAudioSource> open(const std::filesystem::path &file);

    ~NdkAudioSource();
    NdkAudioSource(const NdkAudioSource &) = delete;
    NdkAudioSource &operator=(const NdkAudioSource &) = delete;

    ma_data_source *dataSource() const;

    struct State;

private:
    explicit NdkAudioSource(std::unique_ptr<State> state);

    std::unique_ptr<State> m_state;
};
