#pragma once

#include <ffnvcodec/dynlink_loader.h>
extern "C" {
#include <libavutil/hwcontext_cuda.h>
}

namespace {
// Use the driver's PTX JIT so neither the build nor the host needs the CUDA toolkit.
// Match libyuv ARGBToI444: limited-range BT.601, round Y but truncate U and V.
constexpr char bgra_to_i444[] = R"ptx(
.version 6.0
.target sm_50
.address_size 64
.visible .entry bgra_to_i444(
    .param .u64 src, .param .u64 dstY, .param .u64 dstU, .param .u64 dstV,
    .param .u32 width, .param .u32 pitchY, .param .u32 pitchU, .param .u32 pitchV)
{
    .reg .pred outside;
    .reg .b32 x, row, w, pitch, offset, pixel, b, g, r, y, u, v;
    .reg .b64 address, bytes;
    mov.u32 x, %ctaid.x;
    mov.u32 offset, %ntid.x;
    mov.u32 pixel, %tid.x;
    mad.lo.u32 x, x, offset, pixel;
    ld.param.u32 w, [width];
    setp.ge.u32 outside, x, w;
    @outside ret;
    mov.u32 row, %ctaid.y;
    mad.lo.u32 offset, row, w, x;
    mul.wide.u32 bytes, offset, 4;
    ld.param.u64 address, [src];
    add.u64 address, address, bytes;
    ld.global.u32 pixel, [address];
    and.b32 b, pixel, 255;
    bfe.u32 g, pixel, 8, 8;
    bfe.u32 r, pixel, 16, 8;
    mad.lo.s32 y, r, 66, 4224;
    mad.lo.s32 y, g, 129, y;
    mad.lo.s32 y, b, 25, y;
    mad.lo.s32 u, r, -38, 32768;
    mad.lo.s32 u, g, -74, u;
    mad.lo.s32 u, b, 112, u;
    mad.lo.s32 v, r, 112, 32768;
    mad.lo.s32 v, g, -94, v;
    mad.lo.s32 v, b, -18, v;
    shr.u32 y, y, 8;
    shr.u32 u, u, 8;
    shr.u32 v, v, 8;
    ld.param.u32 pitch, [pitchY];
    mad.lo.u32 offset, row, pitch, x;
    cvt.u64.u32 bytes, offset;
    ld.param.u64 address, [dstY];
    add.u64 address, address, bytes;
    st.global.u8 [address], y;
    ld.param.u32 pitch, [pitchU];
    mad.lo.u32 offset, row, pitch, x;
    cvt.u64.u32 bytes, offset;
    ld.param.u64 address, [dstU];
    add.u64 address, address, bytes;
    st.global.u8 [address], u;
    ld.param.u32 pitch, [pitchV];
    mad.lo.u32 offset, row, pitch, x;
    cvt.u64.u32 bytes, offset;
    ld.param.u64 address, [dstV];
    add.u64 address, address, bytes;
    st.global.u8 [address], v;
    ret;
}
)ptx";

class CudaConverter {
    CudaFunctions* api = nullptr;
    AVBufferRef* owner = nullptr;
    AVCUDADeviceContext* device = nullptr;
    CUmodule module = nullptr;
    CUfunction convert = nullptr;
    CUdeviceptr input = 0;

public:
    ~CudaConverter() {
        if (device && api->cuCtxPushCurrent(device->cuda_ctx) == CUDA_SUCCESS) {
            if (input) api->cuMemFree(input);
            if (module) api->cuModuleUnload(module);
            CUcontext popped;
            api->cuCtxPopCurrent(&popped);
        }
        cuda_free_functions(&api);
        av_buffer_unref(&owner);
    }

    int init(AVCodecContext* c) {
        int rc = av_hwdevice_ctx_create(&owner, AV_HWDEVICE_TYPE_CUDA, nullptr, nullptr, 0);
        if (rc < 0) return rc;
        c->hw_frames_ctx = av_hwframe_ctx_alloc(owner);
        if (!c->hw_frames_ctx) return AVERROR(ENOMEM);
        auto pool = reinterpret_cast<AVHWFramesContext*>(c->hw_frames_ctx->data);
        pool->format = AV_PIX_FMT_CUDA;
        pool->sw_format = AV_PIX_FMT_YUV444P;
        pool->width = c->width;
        pool->height = c->height;
        rc = av_hwframe_ctx_init(c->hw_frames_ctx);
        if (rc < 0) return rc;
        if (cuda_load_functions(&api, nullptr) < 0) return AVERROR_EXTERNAL;
        device = static_cast<AVCUDADeviceContext*>(pool->device_ctx->hwctx);
        if (api->cuCtxPushCurrent(device->cuda_ctx) != CUDA_SUCCESS) return AVERROR_EXTERNAL;
        bool ok = api->cuModuleLoadData(&module, bgra_to_i444) == CUDA_SUCCESS &&
                  api->cuModuleGetFunction(&convert, module, "bgra_to_i444") == CUDA_SUCCESS &&
                  api->cuMemAlloc(&input, size_t(c->width) * c->height * 4) == CUDA_SUCCESS;
        CUcontext popped;
        if (api->cuCtxPopCurrent(&popped) != CUDA_SUCCESS || !ok) return AVERROR_EXTERNAL;
        c->pix_fmt = AV_PIX_FMT_CUDA;
        return 0;
    }

    int upload(AVFrame* frame, const uint8_t* bgra, int stride) {
        CUDA_MEMCPY2D copy{};
        copy.srcMemoryType = CU_MEMORYTYPE_HOST;
        copy.srcHost = bgra;
        copy.srcPitch = stride;
        copy.dstMemoryType = CU_MEMORYTYPE_DEVICE;
        copy.dstDevice = input;
        copy.dstPitch = copy.WidthInBytes = frame->width * 4;
        copy.Height = frame->height;
        void* args[] = {&input, &frame->data[0], &frame->data[1], &frame->data[2],
                        &frame->width, &frame->linesize[0], &frame->linesize[1], &frame->linesize[2]};
        if (api->cuCtxPushCurrent(device->cuda_ctx) != CUDA_SUCCESS) return AVERROR_EXTERNAL;
        bool ok = api->cuMemcpy2D(&copy) == CUDA_SUCCESS &&
                  api->cuLaunchKernel(convert, (frame->width + 255) / 256, frame->height, 1,
                                      256, 1, 1, 0, device->stream, args, nullptr) == CUDA_SUCCESS &&
                  api->cuStreamSynchronize(device->stream) == CUDA_SUCCESS;
        CUcontext popped;
        if (api->cuCtxPopCurrent(&popped) != CUDA_SUCCESS || !ok) return AVERROR_EXTERNAL;
        return 0;
    }
};
} // namespace
