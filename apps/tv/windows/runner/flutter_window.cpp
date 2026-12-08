#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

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
          const auto* on = std::get_if<bool>(call.arguments());
          SetFullscreen(on != nullptr && *on);
          result->Success();
        } else if (call.method_name() == "setPip") {
          const auto* on = std::get_if<bool>(call.arguments());
          SetPip(on != nullptr && *on);
          result->Success();
        } else if (call.method_name() == "startDrag") {
          StartDrag();
          result->Success();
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

void FlutterWindow::SetFullscreen(bool on) {
  HWND window = GetHandle();
  if (window == nullptr || on == fullscreen_) {
    return;
  }
  fullscreen_ = on;
  LONG_PTR style = ::GetWindowLongPtr(window, GWL_STYLE);
  if (on) {
    placement_before_fullscreen_.length = sizeof(WINDOWPLACEMENT);
    ::GetWindowPlacement(window, &placement_before_fullscreen_);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    ::GetMonitorInfo(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                     &monitor);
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

void FlutterWindow::SetPip(bool on) {
  HWND window = GetHandle();
  if (window == nullptr || on == pip_) {
    return;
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
    const int width = static_cast<int>(480 * scale);
    const int height = static_cast<int>(270 * scale);
    const int margin = static_cast<int>(24 * scale);
    if (::IsZoomed(window)) {
      ::ShowWindow(window, SW_RESTORE);
    }
    ::SetWindowLongPtr(window, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
    ::SetWindowPos(window, HWND_TOPMOST, monitor.rcWork.right - width - margin,
                   monitor.rcWork.bottom - height - margin, width, height,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  } else {
    ::SetWindowLongPtr(window, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    ::SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER);
    ::SetWindowPlacement(window, &placement_before_pip_);
    ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED);
  }
  NudgeMouse();
}

void FlutterWindow::StartDrag() {
  HWND window = GetHandle();
  if (window == nullptr || !pip_) {
    return;
  }
  ::ReleaseCapture();
  ::SendMessage(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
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

void FlutterWindow::OnDestroy() {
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
