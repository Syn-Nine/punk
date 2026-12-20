/* stb_vorbis is distributed with its license in stb_vorbis.h. */
#define STB_VORBIS_NO_STDIO
#define STB_VORBIS_NO_PUSHDATA_API
#include "stb_vorbis.h"

short *punk_decode_ogg(const unsigned char *data, int size, int max_samples,
                       int *channels, int *rate, int *sample_count)
{
    stb_vorbis *decoder = stb_vorbis_open_memory(data, size, NULL, NULL);
    if (!decoder) return NULL;

    stb_vorbis_info info = stb_vorbis_get_info(decoder);
    unsigned int frames = stb_vorbis_stream_length_in_samples(decoder);
    short *samples = NULL;
    if (info.channels >= 1 && info.channels <= 2 &&
        info.sample_rate >= 8000 && info.sample_rate <= 192000 &&
        frames > 0 && frames <= (unsigned int)(max_samples / info.channels)) {
        int count = (int)frames * info.channels;
        samples = malloc((size_t)count * sizeof(*samples));
        if (samples) {
            int decoded = stb_vorbis_get_samples_short_interleaved(
                decoder, info.channels, samples, count);
            short extra[2];
            if (decoded != (int)frames ||
                stb_vorbis_get_samples_short_interleaved(
                    decoder, info.channels, extra, info.channels) != 0 ||
                stb_vorbis_get_error(decoder) != VORBIS__no_error) {
                free(samples);
                samples = NULL;
            } else {
                *channels = info.channels;
                *rate = (int)info.sample_rate;
                *sample_count = count;
            }
        }
    }
    stb_vorbis_close(decoder);
    return samples;
}

void punk_free_ogg(short *samples)
{
    free(samples);
}
