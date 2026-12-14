#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <memory>
#include <chrono>
#include <atomic>

using namespace winrt;
using namespace winrt::Windows::Graphics::Capture;
using namespace winrt::Windows::Graphics::DirectX;
using namespace winrt::Windows::Graphics::DirectX::Direct3D11;
using Access = ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess;

namespace {
struct Apartment {
    Apartment() {
        init_apartment(apartment_type::multi_threaded);
    }
    ~Apartment() { uninit_apartment(); }
};

// Callbacks can finish after Close. Only the shared signal is accessible to them.
struct Signal {
    handle changed{check_pointer(CreateEventW(nullptr, FALSE, FALSE, nullptr))};
    std::atomic_bool closed{false};
    void wake() noexcept {
        if (!SetEvent(changed.get())) closed = true;
    }
};
com_ptr<IDXGIAdapter1> adapterFor(HMONITOR target) {
    com_ptr<IDXGIFactory1> factory;
    check_hresult(CreateDXGIFactory1(guid_of<IDXGIFactory1>(), factory.put_void()));
    for (UINT i = 0;; ++i) {
        com_ptr<IDXGIAdapter1> adapter;
        auto hr = factory->EnumAdapters1(i, adapter.put());
        if (hr == DXGI_ERROR_NOT_FOUND) throw_hresult(hr);
        check_hresult(hr);
        for (UINT j = 0;; ++j) {
            com_ptr<IDXGIOutput> output;
            hr = adapter->EnumOutputs(j, output.put());
            if (hr == DXGI_ERROR_NOT_FOUND) break;
            check_hresult(hr);
            DXGI_OUTPUT_DESC d{};
            check_hresult(output->GetDesc(&d));
            if (d.Monitor == target && d.AttachedToDesktop) return adapter;
        }
    }
}
class MonitorCapture {
    Apartment apartment;
    std::shared_ptr<Signal> signal = std::make_shared<Signal>();
    com_ptr<ID3D11Device> device;
    com_ptr<ID3D11DeviceContext> context;
    com_ptr<ID3D11Texture2D> staging;
    GraphicsCaptureItem item{nullptr};
    Direct3D11CaptureFramePool pool{nullptr};
    GraphicsCaptureSession session{nullptr};
    UINT width, height;
    bool mapped = false;
    void unmap() noexcept {
        if (mapped) context->Unmap(staging.get(), 0);
        mapped = false;
    }
    void validate(winrt::Windows::Graphics::SizeInt32 size) const {
        if (size.Width != int(width) || size.Height != int(height))
            throw_hresult(HRESULT_FROM_WIN32(ERROR_BAD_LENGTH));
    }
public:
    MonitorCapture(LONG x, LONG y, UINT w, UINT h, const wchar_t* name, int* interval)
        : width(w), height(h) {
        // Each video service may be the last MTA user. Do not retain cached
        // activation factories across capture thread shutdown and reconnect.
        auto sessions = try_get_activation_factory<GraphicsCaptureSession, IGraphicsCaptureSessionStatics>();
        auto pools = try_get_activation_factory<Direct3D11CaptureFramePool, IDirect3D11CaptureFramePoolStatics2>();
        auto interop = try_get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
        if (!sessions || !pools || !interop || !sessions.IsSupported()) throw_hresult(E_NOTIMPL);
        auto monitor = check_pointer(MonitorFromPoint({x, y}, MONITOR_DEFAULTTONULL));
        MONITORINFOEXW info{};
        info.cbSize = sizeof(info);
        check_bool(GetMonitorInfoW(monitor, &info));
        if (info.rcMonitor.left != x || info.rcMonitor.top != y || _wcsicmp(info.szDevice, name))
            throw_hresult(DXGI_ERROR_NOT_FOUND);
        check_hresult(interop->CreateForMonitor(monitor, guid_of<GraphicsCaptureItem>(), put_abi(item)));
        auto size = item.Size();
        validate(size);
        auto adapter = adapterFor(monitor);
        check_hresult(D3D11CreateDevice(adapter.get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
            device.put(), nullptr, context.put()));
        com_ptr<::IInspectable> inspectable;
        check_hresult(CreateDirect3D11DeviceFromDXGIDevice(device.as<IDXGIDevice>().get(), inspectable.put()));
        pool = pools.CreateFreeThreaded(
            inspectable.as<IDirect3DDevice>(), DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, size);
        item.Closed([s = signal](auto const&, auto const&) { s->closed = true; s->wake(); });
        pool.FrameArrived([s = signal](auto const&, auto const&) { s->wake(); });
        session = pool.CreateCaptureSession(item);
        session.IsCursorCaptureEnabled(false);
#if defined(NTDDI_WIN11_GE)
        if (auto settings = session.try_as<IGraphicsCaptureSession5>()) {
            settings.MinUpdateInterval(std::chrono::milliseconds(4));
            *interval = static_cast<int>(settings.MinUpdateInterval().count() / 10000);
        }
#endif
        session.StartCapture();
    }
    HRESULT close() noexcept {
        unmap();
        HRESULT result = S_OK;
        try { session.Close(); } catch (...) { result = to_hresult(); }
        try { pool.Close(); } catch (...) { result = to_hresult(); }
        return result;
    }
    HRESULT next(DWORD timeout, const uint8_t** pixels, UINT* pitch) {
        unmap();
        auto deadline = GetTickCount64() + timeout;
        Direct3D11CaptureFrame frame{nullptr};
        for (;;) {
            if (signal->closed) return RO_E_CLOSED;
            frame = pool.TryGetNextFrame();
            if (frame) break;
            auto now = GetTickCount64();
            if (now >= deadline) return S_FALSE;
            auto r = WaitForSingleObject(signal->changed.get(), DWORD(deadline - now));
            if (r == WAIT_TIMEOUT) return S_FALSE;
            if (r != WAIT_OBJECT_0) throw_last_error();
        }
        // Drain the other slot once. Never loop indefinitely on a high-refresh display.
        if (auto newer = pool.TryGetNextFrame()) frame = std::move(newer);
        validate(frame.ContentSize());
        com_ptr<ID3D11Texture2D> texture;
        check_hresult(frame.Surface().as<Access>()->GetInterface(guid_of<ID3D11Texture2D>(), texture.put_void()));
        D3D11_TEXTURE2D_DESC desc{};
        texture->GetDesc(&desc);
        if (desc.Width != width || desc.Height != height || desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM)
            return HRESULT_FROM_WIN32(ERROR_BAD_FORMAT);
        if (!staging) {
            desc.Usage = D3D11_USAGE_STAGING;
            desc.BindFlags = desc.MiscFlags = 0;
            desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            check_hresult(device->CreateTexture2D(&desc, nullptr, staging.put()));
        }
        context->CopyResource(staging.get(), texture.get());
        D3D11_MAPPED_SUBRESOURCE data{};
        check_hresult(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &data));
        mapped = true;
        *pixels = static_cast<const uint8_t*>(data.pData);
        *pitch = data.RowPitch;
        return S_OK;
    }
};
}
extern "C" HRESULT rd_wgc_open(LONG x, LONG y, UINT w, UINT h, const wchar_t* name,
                               int* interval, void** out) noexcept {
    try {
        *out = new MonitorCapture(x, y, w, h, name, interval);
        return S_OK;
    } catch (...) { return to_hresult(); }
}

extern "C" HRESULT rd_wgc_next(void* self, UINT timeout, const uint8_t** pixels, UINT* pitch) noexcept {
    try { return static_cast<MonitorCapture*>(self)->next(timeout, pixels, pitch); }
    catch (...) { return to_hresult(); }
}

extern "C" HRESULT rd_wgc_close(void* self) noexcept {
    std::unique_ptr<MonitorCapture> capture(static_cast<MonitorCapture*>(self));
    return capture->close();
}

#include "windows_wgc_session.h"
