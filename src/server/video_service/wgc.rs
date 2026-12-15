use super::{CapturerInfo, EncoderCfg, VideoSource, INVALID_PRIVACY_MODE_CONN_ID};
use hbb_common::log;
use scrap::{Capturer, Display, Frame, PixelBuffer, TraitCapturer};
use std::{
    ffi::c_void,
    io::{self, ErrorKind},
    os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle},
    ptr::NonNull,
    sync::{Arc, Condvar, Mutex, MutexGuard, Weak},
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};
use winapi::um::{
    synchapi::{CreateWaitableTimerExW, SetWaitableTimer, WaitForSingleObject},
    winnt::TIMER_ALL_ACCESS,
};

mod session;
pub(crate) use session::run_helper;

#[derive(Default)]
pub(super) struct Cadence {
    // Switching to DXGI drops the stream. Never replay its last image after that.
    stream: Weak<Latest>,
    timer: Option<OwnedHandle>,
}

impl Cadence {
    pub(super) fn active(&self) -> bool {
        self.stream.strong_count() != 0
    }

    pub(super) fn wait_until(&self, deadline: Instant) {
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return;
        }
        if let Some(timer) = &self.timer {
            let handle = timer.as_raw_handle().cast();
            let due = -((remaining.as_nanos() / 100).max(1) as i64);
            unsafe {
                if SetWaitableTimer(
                    handle,
                    (&due as *const i64).cast(),
                    0,
                    None,
                    std::ptr::null_mut(),
                    0,
                ) != 0
                    && WaitForSingleObject(handle, remaining.as_millis() as u32 + 10) == 0
                {
                    return;
                }
            }
            log::trace!("WGC timer unavailable, using standard sleep");
        }
        thread::sleep(deadline.saturating_duration_since(Instant::now()));
    }
}

pub(super) fn install(
    info: &mut CapturerInfo,
    source: VideoSource,
    portable: bool,
    cfg: &EncoderCfg,
) -> Cadence {
    if !source.is_monitor()
        || portable
        || info.privacy_mode_id != INVALID_PRIVACY_MODE_CONN_ID
        || !matches!(cfg, EncoderCfg::Hevc444(_))
        || !scrap::codec::enable_directx_capture()
        || info.is_gdi()
        || crate::platform::windows::desktop_changed()
    {
        return Cadence::default();
    }
    match Monitor::from_info(info).and_then(Stream::start) {
        Ok(stream) => {
            log::info!(
                "WGC active: display={}, interval={}ms, parallel HEVC444, helper={}",
                info.current,
                stream.interval,
                crate::platform::is_root()
            );
            let active = Arc::downgrade(&stream.latest);
            info.capturer = Box::new(Backend::Wgc(stream));
            const HIGH_RESOLUTION: u32 = 2;
            let timer = unsafe {
                CreateWaitableTimerExW(
                    std::ptr::null_mut(),
                    std::ptr::null(),
                    HIGH_RESOLUTION,
                    TIMER_ALL_ACCESS,
                )
            };
            let timer = if timer.is_null() {
                log::warn!("WGC timer unavailable: {}", io::Error::last_os_error());
                None
            } else {
                Some(unsafe { OwnedHandle::from_raw_handle(timer.cast()) })
            };
            Cadence {
                stream: active,
                timer,
            }
        }
        Err(err) => {
            log::warn!("WGC unavailable, retaining DXGI: {err}");
            Cadence::default()
        }
    }
}

struct Monitor {
    origin: (i32, i32),
    width: usize,
    height: usize,
    name: String,
}

impl Monitor {
    fn from_info(info: &CapturerInfo) -> io::Result<Self> {
        let display = Display::all()?
            .into_iter()
            .nth(info.current)
            .filter(|d| {
                d.origin() == info.origin && d.width() == info.width && d.height() == info.height
            })
            .ok_or_else(display_changed)?;
        Ok(Self {
            origin: info.origin,
            width: info.width,
            height: info.height,
            name: display.name(),
        })
    }

    fn fallback(&self) -> io::Result<Capturer> {
        let d = Display::all()?
            .into_iter()
            .find(|d| {
                d.name() == self.name
                    && d.origin() == self.origin
                    && d.width() == self.width
                    && d.height() == self.height
            })
            .ok_or_else(display_changed)?;
        Capturer::new(d)
    }
}

fn display_changed() -> io::Error {
    io::Error::new(ErrorKind::ConnectionReset, "display changed during capture")
}

extern "C" {
    fn rd_wgc_open(
        x: i32,
        y: i32,
        width: u32,
        height: u32,
        name: *const u16,
        interval: *mut i32,
        out: *mut *mut c_void,
    ) -> i32;
    fn rd_wgc_next(
        state: *mut c_void,
        timeout: u32,
        pixels: *mut *const u8,
        pitch: *mut u32,
    ) -> i32;
    fn rd_wgc_close(state: *mut c_void) -> i32;
}

// The WinRT apartment, D3D context and mapped surface stay on this thread.
struct Native(NonNull<c_void>);

impl Drop for Native {
    fn drop(&mut self) {
        let hr = unsafe { rd_wgc_close(self.0.as_ptr()) };
        if hr != 0 {
            log::warn!("WGC close failed: 0x{hr:08X}");
        }
    }
}

impl Native {
    fn open(m: &Monitor) -> io::Result<(Self, i32)> {
        let name: Vec<_> = m.name.encode_utf16().chain([0]).collect();
        let mut ptr = std::ptr::null_mut();
        let mut interval = 0;
        let hr = unsafe {
            rd_wgc_open(
                m.origin.0,
                m.origin.1,
                m.width as _,
                m.height as _,
                name.as_ptr(),
                &mut interval,
                &mut ptr,
            )
        };
        if hr != 0 {
            return Err(io::Error::other(format!(
                "WGC initialization HRESULT 0x{hr:08X}"
            )));
        }
        Ok((
            Self(NonNull::new(ptr).ok_or_else(|| io::Error::other("missing WGC session"))?),
            interval,
        ))
    }

    fn next(&mut self, m: &Monitor) -> io::Result<Option<&[u8]>> {
        let mut data = std::ptr::null();
        let mut pitch = 0;
        let hr = unsafe { rd_wgc_next(self.0.as_ptr(), 32, &mut data, &mut pitch) };
        match hr {
            1 => return Ok(None),
            0 => (),
            _ => return Err(io::Error::other(format!("WGC frame HRESULT 0x{hr:08X}"))),
        }
        let stride = pitch as usize;
        if data.is_null() || stride < m.width * 4 || stride > 1024 * 1024 {
            return Err(io::Error::new(
                ErrorKind::InvalidData,
                "invalid WGC mapping",
            ));
        }
        // The staging texture remains mapped until the next mutable borrow or Drop.
        Ok(Some(unsafe {
            std::slice::from_raw_parts(data, stride * m.height)
        }))
    }
}

#[derive(Default)]
struct Pending {
    pixels: Vec<u8>,
    ready: bool,
    stopped: bool,
    error: Option<io::Error>,
    interval: i32,
}

#[derive(Default)]
struct Latest {
    slot: Mutex<Pending>,
    changed: Condvar,
}

impl Latest {
    fn wait(&self, timeout: Duration) -> io::Result<MutexGuard<'_, Pending>> {
        let (mut slot, _) = self
            .changed
            .wait_timeout_while(self.slot.lock().unwrap(), timeout, |s| {
                !timeout.is_zero() && !s.ready && s.error.is_none() && !s.stopped
            })
            .unwrap();
        if let Some(err) = slot.error.take() {
            return Err(err);
        }
        if !slot.ready {
            return Err(ErrorKind::WouldBlock.into());
        }
        Ok(slot)
    }

    fn publish(&self, pixels: &mut Vec<u8>, interval: i32) {
        let mut slot = self.slot.lock().unwrap();
        std::mem::swap(&mut slot.pixels, pixels);
        slot.ready = true;
        slot.interval = interval;
        self.changed.notify_one();
    }

    fn capture(&self, m: &Monitor) -> io::Result<()> {
        // CaptureService is per-user. LocalSystem keeps encoding and session control.
        if crate::platform::is_root() {
            return session::capture(self, m);
        }
        let (mut native, interval) = Native::open(m)?;
        let mut back = Vec::new();
        while !self.slot.lock().unwrap().stopped {
            if let Some(data) = native.next(m)? {
                back.clear();
                back.extend_from_slice(data);
                self.publish(&mut back, interval);
            }
        }
        Ok(())
    }

    fn receive(
        &self,
        current: &mut Vec<u8>,
        spare: &mut Vec<u8>,
        width: usize,
        height: usize,
        timeout: Duration,
    ) -> io::Result<()> {
        let mut slot = self.wait(timeout)?;
        slot.ready = false;
        // The fixed-rate consumer polls once per tick and accepts identical frames.
        if timeout.is_zero() {
            std::mem::swap(&mut slot.pixels, current);
            return Ok(());
        }
        std::mem::swap(&mut slot.pixels, spare);
        drop(slot);
        // Row padding is not image data. Compare to the last delivered frame,
        // since an intermediate update may have been replaced before encoding.
        if current.len() == spare.len() {
            let stride = current.len() / height;
            let identical = if stride == width * 4 {
                current == spare
            } else {
                current
                    .chunks_exact(stride)
                    .zip(spare.chunks_exact(stride))
                    .all(|(a, b)| a[..width * 4] == b[..width * 4])
            };
            if identical {
                return Err(ErrorKind::WouldBlock.into());
            }
        }
        std::mem::swap(spare, current);
        Ok(())
    }
}

struct Stream {
    monitor: Arc<Monitor>,
    latest: Arc<Latest>,
    worker: Option<JoinHandle<()>>,
    pixels: Vec<u8>,
    spare: Vec<u8>,
    interval: i32,
}

impl Stream {
    fn start(monitor: Monitor) -> io::Result<Self> {
        let monitor = Arc::new(monitor);
        let latest = Arc::new(Latest::default());
        let shared = Arc::clone(&latest);
        let target = Arc::clone(&monitor);
        let worker = thread::Builder::new()
            .name("wgc-capture".into())
            .spawn(move || {
                if let Err(err) = shared.capture(&target) {
                    shared.slot.lock().unwrap().error = Some(err);
                    shared.changed.notify_one();
                }
            })?;
        let mut stream = Self {
            monitor,
            latest,
            worker: Some(worker),
            pixels: Vec::new(),
            spare: Vec::new(),
            interval: 0,
        };
        // Keep the original DXGI capturer until WGC delivers a usable first image.
        stream.interval = stream.latest.wait(Duration::from_secs(2))?.interval;
        Ok(stream)
    }
}

impl Drop for Stream {
    fn drop(&mut self) {
        self.latest.slot.lock().unwrap().stopped = true;
        if let Some(worker) = self.worker.take() {
            if worker.join().is_err() {
                log::error!("WGC capture worker panicked");
            }
        }
    }
}

enum Backend {
    Wgc(Stream),
    Legacy(Capturer),
}

impl TraitCapturer for Backend {
    fn frame(&mut self, timeout: Duration) -> io::Result<Frame<'_>> {
        if let Self::Wgc(stream) = self {
            let m = &stream.monitor;
            match stream.latest.receive(
                &mut stream.pixels,
                &mut stream.spare,
                m.width,
                m.height,
                timeout,
            ) {
                Ok(()) => (),
                Err(e) if e.kind() == ErrorKind::WouldBlock => return Err(e),
                Err(e) => {
                    log::warn!("WGC stopped, switching to DXGI/GDI: {e}");
                    *self = Self::Legacy(
                        m.fallback()
                            .map_err(|err| io::Error::new(ErrorKind::ConnectionReset, err))?,
                    );
                }
            }
        }
        match self {
            Self::Wgc(s) => Ok(Frame::PixelBuffer(PixelBuffer::with_BGRA(
                &s.pixels,
                s.monitor.width,
                s.monitor.height,
            ))),
            Self::Legacy(c) => c.frame(timeout),
        }
    }

    fn is_gdi(&self) -> bool {
        matches!(self, Self::Legacy(c) if c.is_gdi())
    }
    fn set_gdi(&mut self) -> bool {
        match self {
            Self::Legacy(c) => c.set_gdi(),
            Self::Wgc(_) => false,
        }
    }
    #[cfg(feature = "vram")]
    fn device(&self) -> scrap::AdapterDevice {
        match self {
            Self::Legacy(c) => c.device(),
            Self::Wgc(_) => Default::default(),
        }
    }
    #[cfg(feature = "vram")]
    fn set_output_texture(&mut self, texture: bool) {
        if let Self::Legacy(c) = self {
            c.set_output_texture(texture);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use scrap::TraitPixelBuffer;

    #[test]
    fn only_newest_image_is_delivered_and_padding_does_not_cause_repeats() {
        let queue = Latest::default();
        let mut current = Vec::new();
        let mut spare = Vec::new();
        let wait = Duration::from_millis(16);
        queue.publish(&mut vec![1; 12], 4);
        queue.publish(&mut vec![2; 12], 4);
        queue.receive(&mut current, &mut spare, 1, 2, wait).unwrap();
        assert_eq!(current, [2; 12]);
        let mut next = current.clone();
        next[4] = 0;
        queue.publish(&mut next, 4);
        let error = queue
            .receive(&mut current, &mut spare, 1, 2, wait)
            .unwrap_err();
        assert_eq!(error.kind(), ErrorKind::WouldBlock);
        let mut changed = current.clone();
        changed[6] = 3;
        queue.publish(&mut changed, 4);
        queue.receive(&mut current, &mut spare, 1, 2, wait).unwrap();
        assert_eq!(current[6], 3);
    }

    #[test]
    fn fixed_poll_accepts_identical_frames_and_keeps_last_image_on_empty_tick() {
        let queue = Latest::default();
        let mut current = Vec::new();
        let mut spare = Vec::new();
        for _ in 0..2 {
            queue.publish(&mut vec![7; 8], 4);
            queue
                .receive(&mut current, &mut spare, 1, 2, Duration::ZERO)
                .unwrap();
        }
        let error = queue
            .receive(&mut current, &mut spare, 1, 2, Duration::ZERO)
            .unwrap_err();
        assert_eq!(error.kind(), ErrorKind::WouldBlock);
        assert_eq!(current, [7; 8]);
        queue.publish(&mut vec![7; 8], 4);
        let error = queue
            .receive(&mut current, &mut spare, 1, 2, Duration::from_millis(16))
            .unwrap_err();
        assert_eq!(error.kind(), ErrorKind::WouldBlock);
    }

    #[test]
    #[ignore = "Requires NVENC HEVC 4:4:4"]
    fn bgra_and_repeats_encode_with_fresh_timestamps() {
        use base::message_proto::Chroma;
        use scrap::{
            codec::{Encoder, Hevc444Config},
            EncodeInput,
        };
        let mut encoder = Encoder::new(
            EncoderCfg::Hevc444(Hevc444Config {
                width: 256,
                height: 256,
                fps: 60,
                quality: 20.,
                keyframe_interval: None,
            }),
            true,
        )
        .unwrap();
        let pixels = vec![127; 1056 * 256];
        let bgra = || EncodeInput::Bgra {
            data: &pixels,
            pitch: 1056,
        };
        for (i, frame) in [bgra(), EncodeInput::Repeat, bgra()]
            .into_iter()
            .enumerate()
        {
            let pts = i as i64 * 17;
            let encoded = encoder.encode_to_message(frame, pts).unwrap();
            assert_eq!(encoded.chroma.enum_value().unwrap(), Chroma::I444);
            let packet = &encoded.h265s().frames[0];
            assert_eq!(packet.pts, pts);
            assert!(!packet.data.is_empty());
        }
    }

    #[test]
    #[ignore = "Requires an interactive Windows desktop with DirectX and WGC 4ms support"]
    fn capture_and_reconnect_on_primary_display() {
        use winapi::{
            shared::windef::DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
            um::winuser::SetThreadDpiAwarenessContext,
        };
        // The Rust test runner lacks the Flutter runner's PerMonitorV2 manifest.
        let previous =
            unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
        assert!(!previous.is_null());
        for _ in 0..3 {
            let display = Display::all()
                .unwrap()
                .into_iter()
                .find(Display::is_primary)
                .unwrap();
            let size = (display.width(), display.height());
            let m = Monitor {
                origin: display.origin(),
                width: display.width(),
                height: display.height(),
                name: display.name(),
            };
            let stream = Stream::start(m).unwrap();
            assert_eq!(stream.interval, 4);
            let mut backend = Backend::Wgc(stream);
            let Frame::PixelBuffer(frame) = backend.frame(Duration::from_millis(100)).unwrap()
            else {
                panic!("missing WGC pixels")
            };
            assert_eq!((frame.width(), frame.height()), size);
        }
        assert!(!unsafe { SetThreadDpiAwarenessContext(previous) }.is_null());
    }
}
