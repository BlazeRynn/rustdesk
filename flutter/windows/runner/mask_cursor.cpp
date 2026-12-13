#include "mask_cursor.h"

#include <commctrl.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cmath>
#include <vector>

namespace {

HCURSOR MakeCursor(const std::vector<int32_t>& geometry, double scale,
                   const std::vector<uint8_t>& pixels) {
  if (geometry.size() != 4 || !std::isfinite(scale) || scale <= 0) {
    return nullptr;
  }
  const int w = geometry[0], h = geometry[1];
  const int x = geometry[2], y = geometry[3];
  if (w < 1 || h < 1 || w > 510 || h > 510 || x < 0 || y < 0 || x >= w ||
      y >= h || pixels.size() != static_cast<size_t>(w * h * 4)) {
    return nullptr;
  }
  scale = std::min(scale, 512.0 / std::max(w, h));
  const int width = std::clamp(static_cast<int>(std::ceil(w * scale)), 1, 512);
  const int height = std::clamp(static_cast<int>(std::ceil(h * scale)), 1, 512);
  // CreateBitmap pads monochrome rows to a WORD boundary.
  const int stride = ((width + 15) / 16) * 2;
  std::vector<uint8_t> mask(stride * height);
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  auto color = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!color) {
    return nullptr;
  }

  // All DIB alpha bytes must be zero or Windows will ignore the AND mask.
  // Sample both planes together: blending adjacent XOR operands changes bits.
  auto dst = static_cast<uint32_t*>(bits);
  for (int row = 0; row < height; ++row) {
    for (int col = 0; col < width; ++col) {
      const auto* p = pixels.data() + ((row * h / height) * w + col * w / width) * 4;
      *dst++ = (p[0] << 16) | (p[1] << 8) | p[2];
      if (p[3] == 0) {
        mask[row * stride + col / 8] |= static_cast<uint8_t>(0x80 >> (col % 8));
      }
    }
  }
  auto mono = CreateBitmap(width, height, 1, 1, mask.data());
  HCURSOR cursor = nullptr;
  if (mono) {
    ICONINFO icon{FALSE, static_cast<DWORD>(x * width / w),
                  static_cast<DWORD>(y * height / h), mono, color};
    cursor = CreateIconIndirect(&icon);
    DeleteObject(mono);
  }
  DeleteObject(color);
  return cursor;
}

void ClearCursor(HWND view);

// The subclass exists only while a masked cursor owns this Flutter view.
// A removed pointer may leave Flutter without disposing its cursor session.
LRESULT CALLBACK CursorProc(HWND view, UINT msg, WPARAM wp, LPARAM lp,
                            UINT_PTR id, DWORD_PTR data) {
  auto cursor = reinterpret_cast<HCURSOR>(data);
  if (msg == WM_SETCURSOR && LOWORD(lp) == HTCLIENT) {
    SetCursor(cursor);
    return TRUE;
  }
  if (msg == WM_NCDESTROY || (msg == WM_MOUSELEAVE && GetCapture() != view)) {
    ClearCursor(view);
  }
  return DefSubclassProc(view, msg, wp, lp);
}

void ClearCursor(HWND view) {
  DWORD_PTR data = 0;
  if (GetWindowSubclass(view, CursorProc, 0, &data) &&
      RemoveWindowSubclass(view, CursorProc, 0)) {
    auto cursor = reinterpret_cast<HCURSOR>(data);
    if (GetCursor() == cursor) {
      SetCursor(LoadCursor(nullptr, IDC_ARROW));
    }
    DestroyCursor(cursor);
  }
}

HCURSOR DecodeCursor(const flutter::EncodableValue* args) {
  const auto* list = args ? std::get_if<flutter::EncodableList>(args) : nullptr;
  if (!list || list->size() != 3) {
    return nullptr;
  }
  const auto* geometry = std::get_if<std::vector<int32_t>>(&(*list)[0]);
  const auto* scale = std::get_if<double>(&(*list)[1]);
  const auto* pixels = std::get_if<std::vector<uint8_t>>(&(*list)[2]);
  return geometry && scale && pixels ? MakeCursor(*geometry, *scale, *pixels)
                                     : nullptr;
}

}  // namespace

void RegisterMaskCursor(flutter::FlutterViewController* controller) {
  const HWND view = controller->view()->GetNativeWindow();
  flutter::MethodChannel<> channel(controller->engine()->messenger(),
                                   "org.rustdesk.rustdesk/mask_cursor",
                                   &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([view](const auto& call, auto result) {
    if (call.method_name() == "clear") {
      ClearCursor(view);
      result->Success();
    } else if (call.method_name() == "set") {
      ClearCursor(view);
      auto cursor = DecodeCursor(call.arguments());
      if (!cursor || !SetWindowSubclass(view, CursorProc, 0,
                                        reinterpret_cast<DWORD_PTR>(cursor))) {
        if (cursor) {
          DestroyCursor(cursor);
        }
        result->Error("cursor", "Could not install the Windows mask cursor");
        return;
      }
      SetCursor(cursor);
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}
