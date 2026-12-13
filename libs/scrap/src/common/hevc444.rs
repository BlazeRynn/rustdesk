use crate::{
    codec::{base_bitrate, Encoder, EncoderApi, EncoderCfg},
    EncodeInput, EncodeYuvFormat, GoogleImage, ImageRgb, Pixfmt,
};
use base::message_proto::{Chroma, EncodedVideoFrame, EncodedVideoFrames, VideoFrame};
use hbb_common::{bail, log, ResultType};
use std::{ffi::c_void, ptr, slice, sync::OnceLock};

extern "C" {
    fn rd444_encoder(out: *mut *mut c_void, w: i32, h: i32, fps: i32, gop: i32, kbps: i32) -> i32;
    fn rd444_encode(
        codec: *mut c_void,
        data: *const u8,
        pts: i64,
        kbps: i32,
        packet: *mut *const u8,
        key: *mut i32,
    ) -> i32;
    fn rd444_decoder(out: *mut *mut c_void) -> i32;
    fn rd444_decode(codec: *mut c_void, data: *const u8, size: i32, out: *mut Planes) -> i32;
    fn rd444_close(codec: *mut c_void);
}

struct Handle(*mut c_void);

impl Drop for Handle {
    fn drop(&mut self) {
        unsafe { rd444_close(self.0) };
    }
}

#[derive(Debug, Clone)]
pub struct Config {
    pub width: usize,
    pub height: usize,
    pub fps: u32,
    pub quality: f32,
    pub keyframe_interval: Option<usize>,
}

impl Config {
    fn kbps(&self, ratio: f32) -> u32 {
        // At equal sampling density 4:4:4 carries twice as many samples as NV12.
        let base = base_bitrate(self.width as u32, self.height as u32);
        (base as f32 * ratio * 2.0).clamp(250.0, 200_000.0) as u32
    }
}

pub(crate) struct NvEncoder {
    inner: Handle,
    config: Config,
    kbps: u32,
}

impl NvEncoder {
    fn open(config: Config) -> ResultType<Self> {
        if !(1..=8192).contains(&config.width)
            || !(1..=8192).contains(&config.height)
            || !(1..=120).contains(&config.fps)
        {
            bail!("invalid HEVC 4:4:4 dimensions or rate");
        }
        let kbps = config.kbps(config.quality);
        let mut inner = Handle(ptr::null_mut());
        let rc = unsafe {
            rd444_encoder(
                &mut inner.0,
                config.width as _,
                config.height as _,
                config.fps as _,
                config.keyframe_interval.unwrap_or(i32::MAX as _) as _,
                kbps as _,
            )
        };
        if rc < 0 {
            bail!("opening NVENC HEVC 4:4:4 failed ({rc})");
        }
        Ok(Self {
            inner,
            config,
            kbps,
        })
    }

    fn encode(&mut self, data: &[u8], pts: i64) -> ResultType<EncodedVideoFrame> {
        if data.len() < self.config.width * self.config.height * 3 {
            bail!("short I444 input");
        }
        let mut packet = ptr::null();
        let mut key = 0;
        let size = unsafe {
            rd444_encode(
                self.inner.0,
                data.as_ptr(),
                pts,
                self.kbps as _,
                &mut packet,
                &mut key,
            )
        };
        if size <= 0 || packet.is_null() {
            bail!("NVENC HEVC 4:4:4 returned {size}");
        }
        // FFmpeg owns this packet until the next call.
        let data = unsafe { slice::from_raw_parts(packet, size as usize) }
            .to_vec()
            .into();
        Ok(EncodedVideoFrame {
            data,
            pts,
            key: key != 0,
            ..Default::default()
        })
    }
}

impl EncoderApi for NvEncoder {
    fn new(cfg: EncoderCfg, _: bool) -> ResultType<Self> {
        let EncoderCfg::Hevc444(config) = cfg else {
            bail!("invalid HEVC configuration")
        };
        Self::open(config)
    }

    fn encode_to_message(&mut self, input: EncodeInput, ms: i64) -> ResultType<VideoFrame> {
        let mut msg = VideoFrame::new();
        msg.set_h265s(EncodedVideoFrames {
            frames: vec![self.encode(input.yuv()?, ms)?],
            ..Default::default()
        });
        msg.chroma = Chroma::I444.into();
        Ok(msg)
    }

    fn yuvfmt(&self) -> EncodeYuvFormat {
        let (w, h) = (self.config.width, self.config.height);
        EncodeYuvFormat {
            pixfmt: Pixfmt::I444,
            w,
            h,
            stride: vec![w; 3],
            u: w * h,
            v: 2 * w * h,
        }
    }

    #[cfg(feature = "vram")]
    fn input_texture(&self) -> bool {
        false
    }
    fn set_quality(&mut self, ratio: f32) -> ResultType<()> {
        self.kbps = self.config.kbps(ratio);
        Ok(())
    }
    fn bitrate(&self) -> u32 {
        self.kbps
    }
    fn support_changing_quality(&self) -> bool {
        true
    }
    fn latency_free(&self) -> bool {
        true
    }
    fn is_hardware(&self) -> bool {
        true
    }
    fn disable(&self) {
        Encoder::disable_hevc444();
    }
}

#[repr(C)]
struct Planes {
    width: i32,
    height: i32,
    stride: [i32; 3],
    data: [*mut u8; 3],
}

impl GoogleImage for Planes {
    fn width(&self) -> usize {
        self.width as usize
    }
    fn height(&self) -> usize {
        self.height as usize
    }
    fn stride(&self) -> Vec<i32> {
        self.stride.to_vec()
    }
    fn planes(&self) -> Vec<*mut u8> {
        self.data.to_vec()
    }
    fn chroma(&self) -> Chroma {
        Chroma::I444
    }
}

pub(crate) struct NvDecoder(Handle);

impl NvDecoder {
    pub fn new() -> ResultType<Self> {
        let mut inner = Handle(ptr::null_mut());
        let rc = unsafe { rd444_decoder(&mut inner.0) };
        if rc < 0 {
            bail!("opening NVDEC HEVC 4:4:4 failed ({rc})");
        }
        Ok(Self(inner))
    }

    fn decode(&mut self, packet: &[u8]) -> ResultType<Planes> {
        if packet.is_empty() || packet.len() > i32::MAX as usize {
            bail!("invalid HEVC packet length");
        }
        let mut planes = Planes {
            width: 0,
            height: 0,
            stride: [0; 3],
            data: [ptr::null_mut(); 3],
        };
        let rc =
            unsafe { rd444_decode(self.0 .0, packet.as_ptr(), packet.len() as _, &mut planes) };
        if rc < 0
            || !(1..=8192).contains(&planes.width)
            || !(1..=8192).contains(&planes.height)
            || planes.stride.iter().any(|&s| s < planes.width)
            || planes.data.iter().any(|p| p.is_null())
        {
            bail!("NVDEC did not return I444 ({rc})");
        }
        Ok(planes)
    }

    pub fn render(&mut self, frames: &EncodedVideoFrames, rgb: &mut ImageRgb) -> ResultType<bool> {
        for (index, frame) in frames.frames.iter().enumerate() {
            let planes = self.decode(&frame.data)?;
            if index + 1 == frames.frames.len() {
                planes.to(rgb);
            }
        }
        Ok(!frames.frames.is_empty())
    }
}

// Probe an actual IDR rather than inferring 4:4:4 support from a 4:2:0 codec name.
pub(crate) fn capabilities() -> (bool, bool) {
    static PROBE: OnceLock<(bool, bool)> = OnceLock::new();
    *PROBE.get_or_init(|| {
        let encoded = NvEncoder::open(Config {
            width: 256,
            height: 256,
            fps: 60,
            quality: 1.,
            keyframe_interval: None,
        })
        .and_then(|mut enc| enc.encode(&vec![128; 256 * 256 * 3], 0));
        let packet = match encoded {
            Ok(frame) if frame.key => frame,
            Ok(_) => return (false, false),
            Err(err) => {
                log::info!("HEVC 4:4:4 probe unavailable: {err}");
                return (false, false);
            }
        };
        let decoded = NvDecoder::new().and_then(|mut dec| dec.decode(&packet.data).map(|_| ()));
        if let Err(err) = &decoded {
            log::info!("HEVC 4:4:4 decode probe unavailable: {err}");
        }
        (true, decoded.is_ok())
    })
}
