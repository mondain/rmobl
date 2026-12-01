#include "opus_codec.h"

#include <opus.h>

rmobl_opus_encoder *rmobl_opus_encoder_create(rmobl_opus_profile profile) {
    int bitrate;
    int bandwidth;
    int variable = 1;
    switch (profile) {
    case RMOBL_OPUS_WIDEBAND:
        bitrate = 16000;
        bandwidth = OPUS_BANDWIDTH_WIDEBAND;
        break;
    case RMOBL_OPUS_NARROWBAND:
        bitrate = 12000;
        bandwidth = OPUS_BANDWIDTH_NARROWBAND;
        break;
    case RMOBL_OPUS_RADIO_8K:
        bitrate = 8000;
        bandwidth = OPUS_BANDWIDTH_NARROWBAND;
        variable = 0;
        break;
    case RMOBL_OPUS_RADIO_6K:
        bitrate = 6000;
        bandwidth = OPUS_BANDWIDTH_NARROWBAND;
        variable = 0;
        break;
    default:
        return NULL;
    }

    int error;
    OpusEncoder *encoder = opus_encoder_create(RMOBL_OPUS_SAMPLE_RATE, 1,
                                                OPUS_APPLICATION_VOIP, &error);
    if (encoder == NULL) {
        return NULL;
    }
    if (opus_encoder_ctl(encoder, OPUS_SET_BITRATE(bitrate)) != OPUS_OK ||
        opus_encoder_ctl(encoder, OPUS_SET_BANDWIDTH(bandwidth)) != OPUS_OK ||
        opus_encoder_ctl(encoder, OPUS_SET_VBR(variable)) != OPUS_OK) {
        opus_encoder_destroy(encoder);
        return NULL;
    }
    return encoder;
}

void rmobl_opus_encoder_free(rmobl_opus_encoder *encoder) {
    opus_encoder_destroy(encoder);
}

rmobl_opus_decoder *rmobl_opus_decoder_create(void) {
    int error;
    return opus_decoder_create(RMOBL_OPUS_SAMPLE_RATE, 1, &error);
}

void rmobl_opus_decoder_free(rmobl_opus_decoder *decoder) {
    opus_decoder_destroy(decoder);
}

int rmobl_opus_encode(rmobl_opus_encoder *encoder, const int16_t *pcm, size_t samples,
                      uint8_t *packet, size_t packet_capacity) {
    if (encoder == NULL || pcm == NULL || samples != RMOBL_OPUS_FRAME_SAMPLES ||
        packet == NULL || packet_capacity == 0 || packet_capacity > INT32_MAX) {
        return OPUS_BAD_ARG;
    }
    return opus_encode(encoder, pcm, RMOBL_OPUS_FRAME_SAMPLES, packet,
                       (opus_int32)packet_capacity);
}

int rmobl_opus_decode(rmobl_opus_decoder *decoder, const uint8_t *packet,
                      size_t packet_size, int16_t *pcm, size_t pcm_capacity) {
    if (decoder == NULL || pcm == NULL || pcm_capacity == 0 ||
        (packet == NULL) != (packet_size == 0) || packet_size > INT32_MAX) {
        return OPUS_BAD_ARG;
    }
    const int max_samples = packet == NULL ? RMOBL_OPUS_FRAME_SAMPLES :
                                          RMOBL_OPUS_MAX_DECODE_SAMPLES;
    if (packet == NULL && pcm_capacity < RMOBL_OPUS_FRAME_SAMPLES) {
        return OPUS_BUFFER_TOO_SMALL;
    }
    const int frame_size = pcm_capacity < (size_t)max_samples ?
                           (int)pcm_capacity : max_samples;
    return opus_decode(decoder, packet, (opus_int32)packet_size, pcm, frame_size, 0);
}
