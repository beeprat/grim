#pragma once

// The platform's AAC / M4A decoder (miniaudio itself decodes only WAV, FLAC and MP3).
#ifdef _WIN32
#include "audio/MfAudioSource.h"
using AacSource = MfAudioSource;
#elif defined(__ANDROID__)
#include <miniaudio.h>

#include <filesystem>
#include <memory>

// shortcut: Android plays no AAC/M4A yet (they are skipped); decode with the NDK's AMediaCodec when needed.
struct AacSource
{
    static bool handles(const std::filesystem::path &) { return false; }
    static std::unique_ptr<AacSource> open(const std::filesystem::path &) { return nullptr; }
    ma_data_source *dataSource() const { return nullptr; }
};
#else
#include "audio/FfmpegAudioSource.h"
using AacSource = FfmpegAudioSource;
#endif
