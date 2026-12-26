#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>

// Peak limiter: turns the level down when a peak would pass the ceiling and lets it come back slowly, so the wave
// keeps its shape (bending each sample, as Equalizer::softLimit does, is heard as distortion). All channels of a
// frame get the same gain. shortcut: no look-ahead, so the first edge of a new peak is shaped to it; add a delay
// line if that is ever heard.
class Limiter
{
public:
    static constexpr float kCeiling = 0.98f;

    // Interleaved frames, in place.
    void process(float *samples, unsigned frames, unsigned channels, unsigned rate)
    {
        const float release = 1.0f - std::exp(-1.0f / (0.3f * float(rate))); // back up in about 300 ms
        for (unsigned frame = 0; frame < frames; ++frame, samples += channels) {
            float peak = 0;
            for (unsigned c = 0; c < channels; ++c)
                peak = std::max(peak, std::fabs(samples[c]));
            m_gain += (1.0f - m_gain) * release;
            if (peak * m_gain > kCeiling)
                m_gain = kCeiling / peak;
            for (unsigned c = 0; c < channels; ++c)
                samples[c] *= m_gain;
        }
    }

private:
    float m_gain = 1;
};
