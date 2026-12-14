use super::{Latest, Monitor};
use std::{ffi::c_void, io, ptr::NonNull};

extern "C" {
    fn rd_wgc_session_open(
        x: i32,
        y: i32,
        width: u32,
        height: u32,
        name: *const u16,
        out: *mut *mut c_void,
    ) -> i32;
    fn rd_wgc_session_read(
        state: *mut c_void,
        buffer: *mut u8,
        bytes: usize,
        interval: *mut i32,
    ) -> i32;
    fn rd_wgc_session_close(state: *mut c_void);
    fn rd_wgc_serve(section: usize, ready: usize, consumed: usize) -> i32;
}

pub(crate) fn run_helper(args: &[String]) {
    if crate::platform::is_root() {
        return;
    }
    let [section, ready, consumed] = args else {
        return;
    };
    if let (Ok(section), Ok(ready), Ok(consumed)) =
        (section.parse(), ready.parse(), consumed.parse())
    {
        let hr = unsafe { rd_wgc_serve(section, ready, consumed) };
        if hr != 0 {
            eprintln!("WGC helper HRESULT 0x{hr:08X}");
        }
    }
}

struct Session(NonNull<c_void>);

impl Drop for Session {
    fn drop(&mut self) {
        unsafe { rd_wgc_session_close(self.0.as_ptr()) };
    }
}

pub(super) fn capture(latest: &Latest, m: &Monitor) -> io::Result<()> {
    let name: Vec<_> = m.name.encode_utf16().chain([0]).collect();
    let mut ptr = std::ptr::null_mut();
    let hr = unsafe {
        rd_wgc_session_open(
            m.origin.0,
            m.origin.1,
            m.width as _,
            m.height as _,
            name.as_ptr(),
            &mut ptr,
        )
    };
    if hr != 0 {
        return Err(io::Error::other(format!(
            "WGC helper launch HRESULT 0x{hr:08X}"
        )));
    }
    let session = Session(NonNull::new(ptr).ok_or_else(|| io::Error::other("missing WGC helper"))?);
    let mut back = Vec::new();
    let mut interval = 0;
    while !latest.slot.lock().unwrap().stopped {
        back.resize(m.width * m.height * 4, 0);
        let hr = unsafe {
            rd_wgc_session_read(
                session.0.as_ptr(),
                back.as_mut_ptr(),
                back.len(),
                &mut interval,
            )
        };
        match hr {
            0 => latest.publish(&mut back, interval),
            1 => continue,
            _ => {
                return Err(io::Error::other(format!(
                    "WGC helper frame HRESULT 0x{hr:08X}"
                )))
            }
        }
    }
    Ok(())
}
