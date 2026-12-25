#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <iterator>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

static std::wstring Utf16FromUtf8(const std::string& text) {
  const int size = static_cast<int>(text.size());
  const int length =
      ::MultiByteToWideChar(CP_UTF8, 0, text.data(), size, nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), size, wide.data(), length);
  return wide;
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // Full screen for the players. media_kit's own version puts the window
  // back at the wrong place when the taskbar is not at the bottom (it mixes
  // workspace and screen coordinates): the placement is kept whole instead.
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "bythefire/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setFullscreen") {
          // true or false, or {on, screen}: screen 1, 2… of Windows' list,
          // 0 for the one the window is on.
          bool on = false;
          int screen = 0;
          if (const auto* flag = std::get_if<bool>(call.arguments())) {
            on = *flag;
          } else if (const auto* map =
                         std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = map->find(flutter::EncodableValue("on"));
            if (it != map->end() && std::holds_alternative<bool>(it->second)) {
              on = std::get<bool>(it->second);
            }
            it = map->find(flutter::EncodableValue("screen"));
            if (it != map->end() &&
                std::holds_alternative<int32_t>(it->second)) {
              screen = std::get<int32_t>(it->second);
            }
          }
          SetFullscreen(on, screen);
          result->Success();
        } else if (call.method_name() == "screens") {
          result->Success(flutter::EncodableValue(
              static_cast<int32_t>(Monitors().size())));
        } else if (call.method_name() == "setPip") {
          // true or false, or {on, x, y, width, height}: where the small
          // window was last and its size. Leaving it answers
          // [x, y, width, height] for the next time.
          bool on = false;
          std::optional<POINT> at;
          std::optional<SIZE> size;
          if (const auto* flag = std::get_if<bool>(call.arguments())) {
            on = *flag;
          } else if (const auto* map =
                         std::get_if<flutter::EncodableMap>(call.arguments())) {
            const auto value =
                [map](const char* key) -> const flutter::EncodableValue* {
              auto it = map->find(flutter::EncodableValue(key));
              return it == map->end() ? nullptr : &it->second;
            };
            if (const auto* v = value("on")) {
              const auto* wanted = std::get_if<bool>(v);
              on = wanted != nullptr && *wanted;
            }
            const auto* x = value("x");
            const auto* y = value("y");
            if (x != nullptr && y != nullptr &&
                std::holds_alternative<int32_t>(*x) &&
                std::holds_alternative<int32_t>(*y)) {
              at = POINT{std::get<int32_t>(*x), std::get<int32_t>(*y)};
            }
            const auto* w = value("width");
            const auto* h = value("height");
            if (w != nullptr && h != nullptr &&
                std::holds_alternative<int32_t>(*w) &&
                std::holds_alternative<int32_t>(*h)) {
              size = SIZE{std::get<int32_t>(*w), std::get<int32_t>(*h)};
            }
          }
          const std::optional<RECT> left = SetPip(on, at, size);
          if (left) {
            result->Success(flutter::EncodableValue(flutter::EncodableList{
                flutter::EncodableValue(static_cast<int32_t>(left->left)),
                flutter::EncodableValue(static_cast<int32_t>(left->top)),
                flutter::EncodableValue(
                    static_cast<int32_t>(left->right - left->left)),
                flutter::EncodableValue(
                    static_cast<int32_t>(left->bottom - left->top))}));
          } else {
            result->Success();
          }
        } else if (call.method_name() == "startDrag") {
          StartDrag();
          result->Success();
        } else if (call.method_name() == "startResize") {
          static const std::pair<const char*, WPARAM> kEdges[] = {
              {"left", HTLEFT},         {"right", HTRIGHT},
              {"top", HTTOP},           {"bottom", HTBOTTOM},
              {"topLeft", HTTOPLEFT},   {"topRight", HTTOPRIGHT},
              {"bottomLeft", HTBOTTOMLEFT}, {"bottomRight", HTBOTTOMRIGHT},
          };
          if (const auto* name = std::get_if<std::string>(call.arguments())) {
            for (const auto& [edge, code] : kEdges) {
              if (*name == edge) StartResize(code);
            }
          }
          result->Success();
        } else if (call.method_name() == "setMediaKeys") {
          const auto* on = std::get_if<bool>(call.arguments());
          SetMediaKeys(on != nullptr && *on);
          result->Success();
        } else if (call.method_name() == "keepAwake") {
          // While it downloads: the screen may go off, not the computer.
          const auto* on = std::get_if<bool>(call.arguments());
          ::SetThreadExecutionState(
              on != nullptr && *on ? ES_CONTINUOUS | ES_SYSTEM_REQUIRED
                                   : ES_CONTINUOUS);
          result->Success();
        } else if (call.method_name() == "freeSpace") {
          // Bytes left in a folder; null when it cannot be read.
          ULARGE_INTEGER free{};
          const auto* path = std::get_if<std::string>(call.arguments());
          if (path != nullptr &&
              ::GetDiskFreeSpaceExW(Utf16FromUtf8(*path).c_str(), &free,
                                    nullptr, nullptr)) {
            result->Success(flutter::EncodableValue(
                static_cast<int64_t>(free.QuadPart)));
          } else {
            result->Success();
          }
        } else {
          result->NotImplemented();
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

std::vector<HMONITOR> FlutterWindow::Monitors() {
  std::vector<HMONITOR> monitors;
  ::EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR monitor, HDC, LPRECT, LPARAM data) -> BOOL {
        reinterpret_cast<std::vector<HMONITOR>*>(data)->push_back(monitor);
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&monitors));
  return monitors;
}

void FlutterWindow::SetFullscreen(bool on, int screen) {
  HWND window = GetHandle();
  if (window == nullptr || on == fullscreen_) {
    return;
  }
  fullscreen_ = on;
  LONG_PTR style = ::GetWindowLongPtr(window, GWL_STYLE);
  if (on) {
    placement_before_fullscreen_.length = sizeof(WINDOWPLACEMENT);
    ::GetWindowPlacement(window, &placement_before_fullscreen_);
    HMONITOR target = ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    const std::vector<HMONITOR> monitors = Monitors();
    if (screen >= 1 && screen <= static_cast<int>(monitors.size())) {
      target = monitors[screen - 1];
    }
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    ::GetMonitorInfo(target, &monitor);
    ::SetWindowLongPtr(window, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
    ::SetWindowPos(window, HWND_TOP, monitor.rcMonitor.left,
                   monitor.rcMonitor.top,
                   monitor.rcMonitor.right - monitor.rcMonitor.left,
                   monitor.rcMonitor.bottom - monitor.rcMonitor.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    ::SetWindowLongPtr(window, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    ::SetWindowPlacement(window, &placement_before_fullscreen_);
    ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED);
  }
  NudgeMouse();
}

// The smallest small window, at 100 %.
static constexpr int kPipMinWidth = 240;
static constexpr int kPipMinHeight = 135;

std::optional<RECT> FlutterWindow::SetPip(bool on, std::optional<POINT> at,
                                          std::optional<SIZE> size) {
  HWND window = GetHandle();
  if (window == nullptr || on == pip_) {
    return std::nullopt;
  }
  if (on && fullscreen_) {
    SetFullscreen(false);
  }
  pip_ = on;
  LONG_PTR style = ::GetWindowLongPtr(window, GWL_STYLE);
  if (on) {
    placement_before_pip_.length = sizeof(WINDOWPLACEMENT);
    ::GetWindowPlacement(window, &placement_before_pip_);
    HMONITOR screen = ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    ::GetMonitorInfo(screen, &monitor);
    // 480 x 270 at 100 %, scaled with the screen; 16:9 like most videos.
    const double scale = FlutterDesktopGetDpiForMonitor(screen) / 96.0;
    int width = static_cast<int>(480 * scale);
    int height = static_cast<int>(270 * scale);
    if (size && size->cx >= kPipMinWidth * scale &&
        size->cy >= kPipMinHeight * scale) {
      width = size->cx;
      height = size->cy;
    }
    const int margin = static_cast<int>(24 * scale);
    int x = monitor.rcWork.right - width - margin;
    int y = monitor.rcWork.bottom - height - margin;
    // Where it was left last time, if that place is still on a screen.
    if (at) {
      RECT wanted{at->x, at->y, at->x + width, at->y + height};
      if (::MonitorFromRect(&wanted, MONITOR_DEFAULTTONULL) != nullptr) {
        x = at->x;
        y = at->y;
      }
    }
    if (::IsZoomed(window)) {
      ::ShowWindow(window, SW_RESTORE);
    }
    // The sizing frame stays, for StartResize; WM_NCCALCSIZE hides it.
    ::SetWindowLongPtr(window, GWL_STYLE,
                       (style & ~WS_OVERLAPPEDWINDOW) | WS_THICKFRAME);
    ::SetWindowPos(window, HWND_TOPMOST, x, y, width, height,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    NudgeMouse();
    return std::nullopt;
  }
  std::optional<RECT> left;
  RECT rect;
  if (::GetWindowRect(window, &rect)) {
    left = rect;
  }
  ::SetWindowLongPtr(window, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
  ::SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER);
  // Placed back as maximized, the window kept the small size: restored
  // first, then maximized.
  const bool was_maximized =
      placement_before_pip_.showCmd == SW_SHOWMAXIMIZED;
  placement_before_pip_.showCmd = SW_SHOWNORMAL;
  ::SetWindowPlacement(window, &placement_before_pip_);
  ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  if (was_maximized) {
    ::ShowWindow(window, SW_MAXIMIZE);
  }
  NudgeMouse();
  return left;
}

void FlutterWindow::StartDrag() {
  HWND window = GetHandle();
  if (window == nullptr || !pip_) {
    return;
  }
  // Without the sizing frame while it moves: Windows would snap it to half
  // the screen at an edge.
  const LONG_PTR style = ::GetWindowLongPtr(window, GWL_STYLE);
  ::SetWindowLongPtr(window, GWL_STYLE, style & ~WS_THICKFRAME);
  ::ReleaseCapture();
  ::SendMessage(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
  ::SetWindowLongPtr(window, GWL_STYLE, style);
}

void FlutterWindow::StartResize(WPARAM edge) {
  HWND window = GetHandle();
  if (window == nullptr || !pip_) {
    return;
  }
  ::ReleaseCapture();
  ::SendMessage(window, WM_NCLBUTTONDOWN, edge, 0);
}

void FlutterWindow::NudgeMouse() {
  // The view shrank or grew under a still mouse: without a move, Flutter
  // shows no hover (the player's controls) until the next click.
  HWND view = flutter_controller_ ? flutter_controller_->view()->GetNativeWindow()
                                  : nullptr;
  POINT cursor;
  if (view != nullptr && ::GetCursorPos(&cursor) &&
      ::ScreenToClient(view, &cursor)) {
    RECT client;
    ::GetClientRect(view, &client);
    if (::PtInRect(&client, cursor)) {
      ::PostMessage(view, WM_MOUSEMOVE, 0, MAKELPARAM(cursor.x, cursor.y));
    }
  }
}

// Hot key ids: their virtual keys and the names Dart knows them by.
static const struct {
  UINT key;
  const char* name;
} kMediaKeys[] = {
    {VK_MEDIA_PLAY_PAUSE, "playPause"},
    {VK_MEDIA_NEXT_TRACK, "next"},
    {VK_MEDIA_PREV_TRACK, "previous"},
    {VK_MEDIA_STOP, "stop"},
};

void FlutterWindow::SetMediaKeys(bool on) {
  HWND window = GetHandle();
  if (window == nullptr || on == media_keys_) {
    return;
  }
  media_keys_ = on;
  for (int id = 0; id < static_cast<int>(std::size(kMediaKeys)); ++id) {
    if (on) {
      ::RegisterHotKey(window, id, MOD_NOREPEAT, kMediaKeys[id].key);
    } else {
      ::UnregisterHotKey(window, id);
    }
  }
}

void FlutterWindow::OnDestroy() {
  SetMediaKeys(false);
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_CLOSE:
      // The placement saved for the next start is the normal window's.
      SetPip(false);
      SetFullscreen(false);
      break;
    case WM_NCCALCSIZE:
      // The small window is all video: no visible frame.
      if (pip_ && wparam) {
        return 0;
      }
      break;
    case WM_GETMINMAXINFO:
      if (pip_) {
        const double scale = FlutterDesktopGetDpiForHWND(hwnd) / 96.0;
        auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
        info->ptMinTrackSize.x = static_cast<LONG>(kPipMinWidth * scale);
        info->ptMinTrackSize.y = static_cast<LONG>(kPipMinHeight * scale);
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_HOTKEY:
      if (window_channel_ && wparam < std::size(kMediaKeys)) {
        window_channel_->InvokeMethod(
            "mediaKey", std::make_unique<flutter::EncodableValue>(
                            kMediaKeys[wparam].name));
      }
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
