#include "flutter_window.h"

#include <optional>
#include <variant>
#include <flutter/standard_method_codec.h>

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  player_window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "offline_reader/site_player_window",
          &flutter::StandardMethodCodec::GetInstance());

  player_window_channel_->SetMethodCallHandler(
      [this](
          const flutter::MethodCall<flutter::EncodableValue>& call,
          std::unique_ptr<
              flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "isFullscreen") {
          result->Success(flutter::EncodableValue(player_fullscreen_));
          return;
        }

        if (call.method_name() == "setFullscreen") {
          const auto* arguments = call.arguments();
          const auto* value =
              arguments ? std::get_if<bool>(arguments) : nullptr;

          if (!value) {
            result->Error("invalid_arguments", "Expected a boolean.");
            return;
          }

          if (!SetPlayerFullscreen(*value)) {
            result->Error("window_update_failed",
                          "Could not update the player window.");
            return;
          }

          result->Success(flutter::EncodableValue(true));
          return;
        }

        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (player_fullscreen_) {
    SetPlayerFullscreen(false);
  }

  if (player_window_channel_) {
    player_window_channel_->SetMethodCallHandler(nullptr);
    player_window_channel_.reset();
  }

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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}


bool FlutterWindow::SetPlayerFullscreen(bool fullscreen) {
  if (fullscreen == player_fullscreen_) {
    return true;
  }

  const HWND window = GetHandle();
  if (!window || !IsWindow(window)) {
    return false;
  }

  if (fullscreen) {
    WINDOWPLACEMENT placement = {};
    placement.length = sizeof(WINDOWPLACEMENT);

    MONITORINFO monitor = {};
    monitor.cbSize = sizeof(MONITORINFO);

    if (!GetWindowPlacement(window, &placement) ||
        !GetMonitorInfo(
            MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) {
      return false;
    }

    const LONG_PTR original_style =
        GetWindowLongPtr(window, GWL_STYLE);

    const LONG_PTR fullscreen_style =
        original_style &
        ~(static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW) |
          static_cast<LONG_PTR>(WS_MAXIMIZE) |
          static_cast<LONG_PTR>(WS_MINIMIZE));

    SetLastError(0);
    const LONG_PTR previous =
        SetWindowLongPtr(window, GWL_STYLE, fullscreen_style);

    if (previous == 0 && GetLastError() != 0) {
      return false;
    }

    if (!SetWindowPos(
            window, HWND_TOP,
            monitor.rcMonitor.left, monitor.rcMonitor.top,
            monitor.rcMonitor.right - monitor.rcMonitor.left,
            monitor.rcMonitor.bottom - monitor.rcMonitor.top,
            SWP_FRAMECHANGED | SWP_NOOWNERZORDER)) {
      SetWindowLongPtr(window, GWL_STYLE, original_style);
      SetWindowPlacement(window, &placement);
      SetWindowPos(
          window, nullptr, 0, 0, 0, 0,
          SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
              SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      return false;
    }

    player_original_style_ = original_style;
    player_original_placement_ = placement;
    player_fullscreen_ = true;
    return true;
  }

  SetLastError(0);
  const LONG_PTR previous =
      SetWindowLongPtr(window, GWL_STYLE, player_original_style_);

  if (previous == 0 && GetLastError() != 0) {
    return false;
  }

  const BOOL placement_ok =
      SetWindowPlacement(window, &player_original_placement_);

  const BOOL frame_ok = SetWindowPos(
      window, nullptr, 0, 0, 0, 0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
          SWP_NOOWNERZORDER | SWP_FRAMECHANGED);

  if (!placement_ok || !frame_ok) {
    return false;
  }

  player_fullscreen_ = false;
  return true;
}