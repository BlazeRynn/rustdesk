#pragma once
#include <string>
#include <vector>

extern "C" HANDLE LaunchProcessWithAttributesWin(LPCWSTR, DWORD, BOOL, BOOL, DWORD*,
                                                LPPROC_THREAD_ATTRIBUTE_LIST);

namespace {
// Only the three anonymous handles below are inherited. The worker cannot
// select a different monitor or publish a length for the server to trust.
struct Target {
    LONG x, y;
    UINT width, height;
    WCHAR device[CCHDEVICENAME];
    size_t bytes() const {
        if (!width || !height || width > D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION ||
            height > D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION)
            throw_hresult(E_INVALIDARG);
        return size_t(width) * height * 4;
    }
};
struct FrameSlot {
    Target target;
    LONG stopped;
    HRESULT result;
    int interval;
    BYTE* pixels() { return reinterpret_cast<BYTE*>(this + 1); }
};

struct Unmap {
    void operator()(FrameSlot* p) const noexcept { UnmapViewOfFile(p); }
};
using View = std::unique_ptr<FrameSlot, Unmap>;
View mapSlot(HANDLE section, size_t bytes) {
    return View(static_cast<FrameSlot*>(check_pointer(MapViewOfFile(
        section, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, sizeof(FrameSlot) + bytes))));
}

struct AttributeList {
    std::vector<BYTE> storage;
    LPPROC_THREAD_ATTRIBUTE_LIST list;
    AttributeList() {
        SIZE_T size = 0;
        InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
        if (!size) throw_last_error();
        storage.resize(size);
        list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
        check_bool(InitializeProcThreadAttributeList(list, 1, 0, &size));
    }
    ~AttributeList() { DeleteProcThreadAttributeList(list); }
};

class SessionCapture {
    handle section, ready, consumed, worker;
    View slot;
    size_t bytes;
public:
    explicit SessionCapture(const Target& target) : bytes(target.bytes()) {
        DWORD session = 0;
        check_bool(ProcessIdToSessionId(GetCurrentProcessId(), &session));
        if (!session) throw_hresult(E_ACCESSDENIED);
        SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
        section.attach(check_pointer(CreateFileMappingW(INVALID_HANDLE_VALUE, &sa, PAGE_READWRITE,
            0, DWORD(sizeof(FrameSlot) + bytes), nullptr)));
        ready.attach(check_pointer(CreateEventW(&sa, FALSE, FALSE, nullptr)));
        consumed.attach(check_pointer(CreateEventW(&sa, FALSE, FALSE, nullptr)));
        slot = mapSlot(section.get(), bytes);
        slot->target = target;
        WCHAR exe[MAX_PATH]{};
        DWORD length = GetModuleFileNameW(nullptr, exe, MAX_PATH);
        if (!length || length >= MAX_PATH) throw_hresult(HRESULT_FROM_WIN32(ERROR_BAD_PATHNAME));
        std::wstring command = L"\"" + std::wstring(exe) + L"\" --wgc-capture";
        HANDLE handles[] = { section.get(), ready.get(), consumed.get() };
        for (auto h : handles) command += L" " + std::to_wstring(reinterpret_cast<uintptr_t>(h));
        if (command.size() >= MAX_PATH) throw_hresult(HRESULT_FROM_WIN32(ERROR_FILENAME_EXCED_RANGE));
        AttributeList attrs;
        check_bool(UpdateProcThreadAttribute(attrs.list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
            handles, sizeof(handles), nullptr, nullptr));
        DWORD pid = 0;
        worker.attach(check_pointer(LaunchProcessWithAttributesWin(
            command.c_str(), session, TRUE, FALSE, &pid, attrs.list)));
        for (auto h : handles) check_bool(SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0));
    }

    ~SessionCapture() {
        InterlockedExchange(&slot->stopped, 1);
        SetEvent(consumed.get());
    }

    HRESULT read(BYTE* buffer, size_t capacity, int* interval) {
        if (capacity != bytes) return E_INVALIDARG;
        HANDLE signals[] = {ready.get(), worker.get()};
        auto result = WaitForMultipleObjects(2, signals, FALSE, 2000);
        if (result == WAIT_OBJECT_0 + 1) return HRESULT_FROM_WIN32(ERROR_BROKEN_PIPE);
        if (result == WAIT_TIMEOUT) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        if (result != WAIT_OBJECT_0) throw_last_error();
        HRESULT hr = slot->result;
        if (hr == S_OK) {
            *interval = slot->interval;
            memcpy(buffer, slot->pixels(), bytes);
        }
        check_bool(SetEvent(consumed.get()));
        return hr;
    }
};

HRESULT serveFrames(FrameSlot& slot, const Target& target, HANDLE ready, HANDLE consumed) {
    int interval = 0;
    MonitorCapture capture(target.x, target.y, target.width, target.height, target.device, &interval);
    HRESULT result = S_OK;
    while (!InterlockedCompareExchange(&slot.stopped, 0, 0)) {
        const BYTE* pixels = nullptr;
        UINT pitch = 0;
        // Signal idle periods too, so a stalled worker is distinguishable from a still image.
        HRESULT hr = capture.next(32, &pixels, &pitch);
        if (FAILED(hr)) { result = hr; break; }
        if (hr == S_OK) {
            const size_t row = size_t(target.width) * 4;
            if (!pixels || pitch < row) { result = E_UNEXPECTED; break; }
            if (pitch == row) {
                memcpy(slot.pixels(), pixels, row * target.height);
            } else {
                for (UINT y = 0; y < target.height; ++y)
                    memcpy(slot.pixels() + y * row, pixels + size_t(y) * pitch, row);
            }
        }
        slot.interval = interval;
        slot.result = hr;
        if (!SetEvent(ready)) { result = HRESULT_FROM_WIN32(GetLastError()); break; }
        auto wait = WaitForSingleObject(consumed, 2000);
        if (wait == WAIT_TIMEOUT) break;
        if (wait != WAIT_OBJECT_0) { result = HRESULT_FROM_WIN32(GetLastError()); break; }
    }
    HRESULT close = capture.close();
    return FAILED(result) ? result : close;
}
}

extern "C" HRESULT rd_wgc_session_open(LONG x, LONG y, UINT width, UINT height,
                                       const WCHAR* name, void** out) noexcept {
    try {
        Target target{x, y, width, height, {}};
        if (wcslen(name) >= CCHDEVICENAME) return E_INVALIDARG;
        wcscpy_s(target.device, name);
        *out = new SessionCapture(target);
        return S_OK;
    } catch (...) { return to_hresult(); }
}
extern "C" HRESULT rd_wgc_session_read(void* self, BYTE* buffer, size_t bytes, int* interval) noexcept {
    try { return static_cast<SessionCapture*>(self)->read(buffer, bytes, interval); }
    catch (...) { return to_hresult(); }
}
extern "C" void rd_wgc_session_close(void* self) noexcept {
    delete static_cast<SessionCapture*>(self);
}

extern "C" HRESULT rd_wgc_serve(HANDLE section, HANDLE ready, HANDLE consumed) noexcept {
    try {
        for (auto h : {section, ready, consumed}) {
            DWORD flags = 0;
            check_bool(GetHandleInformation(h, &flags));
            if (!(flags & HANDLE_FLAG_INHERIT)) return E_ACCESSDENIED;
            check_bool(SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0));
        }
        Target target = mapSlot(section, 0)->target;
        target.device[CCHDEVICENAME - 1] = 0;
        auto slot = mapSlot(section, target.bytes());
        HRESULT result;
        try { result = serveFrames(*slot, target, ready, consumed); }
        catch (...) { result = to_hresult(); }
        if (FAILED(result)) {
            slot->result = result;
            check_bool(SetEvent(ready));
        }
        return result;
    } catch (...) { return to_hresult(); }
}
