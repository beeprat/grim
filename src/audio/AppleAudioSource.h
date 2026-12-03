#pragma once

#include <miniaudio.h>

#include <filesystem>
#include <memory>

// iOS counterpart of MfAudioSource: decodes AAC / M4A with AudioToolbox's ExtAudioFile into
// float PCM, exposed as a miniaudio data source. Same interface, picked through AacSource.h.
//
// shortcut: decoding runs on whatever thread reads the data source (the mixing thread), like MfAudioSource.
class AppleAudioSource
{
public:
    static bool handles(const std::filesystem::path &file);
    // nullptr if the platform cannot open or decode the file.
    static std::unique_ptr<AppleAudioSource> open(const std::filesystem::path &file);

    ~AppleAudioSource();
    AppleAudioSource(const AppleAudioSource &) = delete;
    AppleAudioSource &operator=(const AppleAudioSource &) = delete;

    ma_data_source *dataSource() const;

    struct State;

private:
    explicit AppleAudioSource(std::unique_ptr<State> state);

    std::unique_ptr<State> m_state;
};
