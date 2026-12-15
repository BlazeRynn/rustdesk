#define NOMINMAX
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
}
#include <cstring>
#include <new>
#include <memory>
#include <libyuv/convert_from_argb.h>
#include "hevc444_cuda.h"

namespace {
struct Codec {
    AVCodecContext* context = nullptr;
    AVFrame* frame = av_frame_alloc();
    AVPacket* packet = av_packet_alloc();
    AVFrame* host = av_frame_alloc();
    std::unique_ptr<CudaConverter> converter;

    ~Codec() {
        av_frame_free(&host);
        av_frame_free(&frame);
        av_packet_free(&packet);
        avcodec_free_context(&context);
    }

    int allocate(const AVCodec* codec) {
        if (!codec) return AVERROR(ENOENT);
        context = avcodec_alloc_context3(codec);
        if (!context || !frame || !packet || !host) return AVERROR(ENOMEM);
        context->thread_count = 1;
        context->flags |= AV_CODEC_FLAG_LOW_DELAY;
        return 0;
    }
};

AVPixelFormat cuda_only(AVCodecContext*, const AVPixelFormat* formats) {
    for (; *formats != AV_PIX_FMT_NONE; ++formats) {
        if (*formats == AV_PIX_FMT_CUDA) return *formats;
    }
    return AV_PIX_FMT_NONE;
}
} // namespace

extern "C" {
void rd444_close(Codec* codec) {
    delete codec;
}

int rd444_encoder(Codec** out, int width, int height, int fps, int gop, int kbps, int gpu) {
    auto codec = *out = new (std::nothrow) Codec;
    if (!codec) return AVERROR(ENOMEM);
    const auto* encoder = avcodec_find_encoder_by_name("hevc_nvenc");
    int rc = codec->allocate(encoder);
    if (rc < 0) return rc;
    auto c = codec->context;
    c->width = width;
    c->height = height;
    c->pix_fmt = AV_PIX_FMT_YUV444P;
    if (gpu) {
        codec->converter.reset(new (std::nothrow) CudaConverter);
        if (!codec->converter) return AVERROR(ENOMEM);
        rc = codec->converter->init(c);
        if (rc < 0) return rc;
    }
    c->colorspace = AVCOL_SPC_SMPTE170M;
    c->color_range = AVCOL_RANGE_MPEG;
    c->time_base = {1, 1000};
    c->framerate = {fps, 1};
    c->gop_size = gop;
    c->max_b_frames = 0;
    c->bit_rate = int64_t(kbps) * 1000;
    c->rc_max_rate = c->bit_rate;
    c->rc_buffer_size = static_cast<int>(c->bit_rate * 2 / fps);
    const char* options[][2] = {
        {"profile", "rext"}, {"preset", "p1"}, {"tune", "ull"},
        {"rc", "cbr"}, {"delay", "0"}, {"zerolatency", "1"},
        {"rc-lookahead", "0"}, {"forced-idr", "1"}
    };
    for (const auto& option : options) {
        rc = av_opt_set(c->priv_data, option[0], option[1], 0);
        if (rc < 0) return rc;
    }
    return avcodec_open2(c, encoder, nullptr);
}

static int prepare_bgra(Codec* codec, const uint8_t* bgra, int stride) {
    auto frame = codec->frame;
    if (!bgra) return frame->buf[0] ? 0 : AVERROR(EINVAL);
    auto c = codec->context;
    // NVENC can retain a reference. Never overwrite an in-flight surface.
    if (!av_frame_is_writable(frame)) {
        av_frame_unref(frame);
        if (codec->converter) {
            int rc = av_hwframe_get_buffer(c->hw_frames_ctx, frame, 0);
            if (rc < 0) return rc;
        } else {
            frame->format = c->pix_fmt;
            frame->width = c->width;
            frame->height = c->height;
            int rc = av_frame_get_buffer(frame, 32);
            if (rc < 0) return rc;
        }
    }
    if (codec->converter) return codec->converter->upload(frame, bgra, stride);
    return libyuv::ARGBToI444(bgra, stride, frame->data[0], frame->linesize[0],
                               frame->data[1], frame->linesize[1], frame->data[2],
                               frame->linesize[2], c->width, c->height);
}

// A positive pitch denotes BGRA. A null input repeats the last converted surface.
int rd444_encode(Codec* codec, const uint8_t* input, int pitch, int64_t pts, int kbps,
                 const uint8_t** data, int* key) {
    auto c = codec->context;
    auto frame = codec->frame;
    int rc;
    if (pitch || !input) {
        rc = prepare_bgra(codec, input, pitch);
    } else {
        if (codec->converter) return AVERROR(EINVAL);
        av_frame_unref(frame);
        frame->format = AV_PIX_FMT_YUV444P;
        frame->width = c->width;
        frame->height = c->height;
        rc = av_image_fill_arrays(frame->data, frame->linesize, input,
                                  AV_PIX_FMT_YUV444P, c->width, c->height, 1);
    }
    if (rc < 0) return rc;
    frame->pts = pts;
    c->bit_rate = int64_t(kbps) * 1000;
    c->rc_max_rate = c->bit_rate;
    av_packet_unref(codec->packet);
    rc = avcodec_send_frame(c, frame);
    if (!frame->buf[0]) av_frame_unref(frame);
    if (rc < 0) return rc;
    rc = avcodec_receive_packet(c, codec->packet);
    if (rc < 0) return rc;
    *data = codec->packet->data;
    *key = codec->packet->flags & AV_PKT_FLAG_KEY;
    return codec->packet->size;
}

int rd444_decoder(Codec** out) {
    auto codec = *out = new (std::nothrow) Codec;
    if (!codec) return AVERROR(ENOMEM);
    const auto* decoder = avcodec_find_decoder(AV_CODEC_ID_HEVC);
    int rc = codec->allocate(decoder);
    if (rc < 0) return rc;
    auto c = codec->context;
    c->max_pixels = 8192 * 8192;
    c->get_format = cuda_only;
    rc = av_hwdevice_ctx_create(&c->hw_device_ctx, AV_HWDEVICE_TYPE_CUDA,
                                nullptr, nullptr, 0);
    if (rc < 0) return rc;
    return avcodec_open2(c, decoder, nullptr);
}

struct Planes {
    int width, height;
    int stride[3];
    uint8_t* data[3];
};

int rd444_decode(Codec* codec, const uint8_t* data, int size, Planes* planes) {
    auto c = codec->context;
    auto pkt = codec->packet;
    av_packet_unref(pkt);
    // av_new_packet supplies the zero padding required by the HEVC parser.
    int rc = av_new_packet(pkt, size);
    if (rc < 0) return rc;
    std::memcpy(pkt->data, data, size);
    rc = avcodec_send_packet(c, pkt);
    if (rc < 0) return rc;
    auto frame = codec->frame;
    rc = avcodec_receive_frame(c, frame);
    if (rc < 0) return rc;
    if (frame->format != AV_PIX_FMT_CUDA || !frame->hw_frames_ctx)
        return AVERROR_INVALIDDATA;
    auto hw = reinterpret_cast<AVHWFramesContext*>(frame->hw_frames_ctx->data);
    if (hw->sw_format != AV_PIX_FMT_YUV444P) return AVERROR_INVALIDDATA;
    auto host = codec->host;
    // NVDEC surfaces can have padded heights. Allocate for the entire surface,
    // but expose only the visible rectangle to libyuv.
    if (host->width != hw->width || host->height != hw->height) {
        av_frame_unref(host);
        host->format = hw->sw_format;
        host->width = hw->width;
        host->height = hw->height;
        rc = av_frame_get_buffer(host, 32);
        if (rc < 0) return rc;
    }
    rc = av_hwframe_transfer_data(host, frame, 0);
    if (rc < 0) return rc;
    planes->width = frame->width;
    planes->height = frame->height;
    for (int i = 0; i < 3; ++i) {
        planes->data[i] = host->data[i];
        planes->stride[i] = host->linesize[i];
    }
    av_frame_unref(frame);
    return 0;
}
}
