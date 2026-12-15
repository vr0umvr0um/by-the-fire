#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <optional>
#include <vector>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Fills a monitor with the window (|screen| 1, 2… of Monitors(), else the
  // window's own), or puts it back as it was.
  void SetFullscreen(bool on, int screen = 0);

  // The screens, in Windows' order.
  static std::vector<HMONITOR> Monitors();

  // A small window without borders over the others, of |size| if given,
  // at |at| when that is on a screen, else in the bottom right corner; or
  // the window as it was. Leaving it gives where the small window stood
  // and its size.
  std::optional<RECT> SetPip(bool on, std::optional<POINT> at = std::nullopt,
                             std::optional<SIZE> size = std::nullopt);

  // The mouse moves the window, as if it held its title bar.
  void StartDrag();

  // The mouse resizes the small window from |edge| (HTLEFT, HTTOPRIGHT…).
  void StartResize(WPARAM edge);

  // Shows the hover of the player again under a still mouse.
  void NudgeMouse();

  // While a player is open: the media keys come here even when another
  // window has the focus, and go on to Dart ("mediaKey").
  void SetMediaKeys(bool on);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // "bythefire/window": full screen.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;
  bool fullscreen_ = false;
  WINDOWPLACEMENT placement_before_fullscreen_{};
  bool pip_ = false;
  bool media_keys_ = false;
  WINDOWPLACEMENT placement_before_pip_{};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
