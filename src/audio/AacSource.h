#pragma once

// The platform's AAC / M4A decoder (miniaudio itself decodes only WAV, FLAC and MP3).
#ifdef _WIN32
#include "audio/MfAudioSource.h"
using AacSource = MfAudioSource;
#elif defined(__ANDROID__)
#include "audio/NdkAudioSource.h"
using AacSource = NdkAudioSource;
#elif defined(__APPLE__)
#include "audio/AppleAudioSource.h"
using AacSource = AppleAudioSource;
#else
#include "audio/FfmpegAudioSource.h"
using AacSource = FfmpegAudioSource;
#endif
