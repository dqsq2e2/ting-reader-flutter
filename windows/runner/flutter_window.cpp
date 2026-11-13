#include "flutter_window.h"

#include <optional>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "window_tasks.h"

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
  const HWND window = GetHandle();
  // 标题栏由 Flutter 绘制，保留系统边框和任务栏菜单。
  SetWindowLongPtr(window, GWL_STYLE, GetWindowLongPtr(window, GWL_STYLE) & ~WS_CAPTION);
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
  const HMENU system_menu = GetSystemMenu(window, FALSE);
  AppendMenu(system_menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(system_menu, MF_STRING, kExitSystemMenuCommand, L"退出软件");

  // Windows 窗口通道基于 fork。官方版补小窗最大化恢复。
  // 来源 sliencio/ting-reader-flutter@cc9c07f、5947f91
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "ting_reader/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        const auto& method = call.method_name();
        if (method == "setMiniMode") {
          const auto* value = std::get_if<bool>(call.arguments());
          if (!value) { result->Error("arguments", "小窗参数无效"); return; }
          SetMiniMode(*value);
        } else if (method == "setCloseBehavior") {
          const auto* value = std::get_if<std::string>(call.arguments());
          if (!value) { result->Error("arguments", "关闭行为无效"); return; }
          close_behavior_ = *value;
        } else if (method == "minimize") {
          if (close_behavior_ == "tray") {
            HideToTray();
          } else {
            ShowWindow(GetHandle(), SW_MINIMIZE);
          }
        } else if (method == "close") {
          PostMessage(GetHandle(), WM_CLOSE, 0, 0);
        } else if (method == "startDragging") {
          ReleaseCapture();
          SendMessage(GetHandle(), WM_NCLBUTTONDOWN, HTCAPTION, 0);
        } else if (method == "toggleMaximize") {
          const auto* force = std::get_if<bool>(call.arguments());
          const bool maximize = mini_mode_ || (force && *force) || !IsZoomed(GetHandle());
          if (mini_mode_) SetMiniMode(false);
          ShowWindow(GetHandle(), maximize ? SW_MAXIMIZE : SW_RESTORE);
          result->Success(flutter::EncodableValue(IsZoomed(GetHandle()) != FALSE));
          return;
        } else if (method == "exit") {
          close_behavior_ = "exit";
          PostMessage(GetHandle(), WM_CLOSE, 0, 0);
        } else {
          result->NotImplemented();
          return;
        }
        result->Success();
      });

  tray_ = std::make_unique<TrayIcon>(
      window, [this]() { RestoreFromTray(); },
      [this]() {
        // 交给 Dart 的 requestExit()，保留退出前的进度上报。
        if (window_channel_) {
          window_channel_->InvokeMethod("exitRequested", nullptr);
        }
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
  tray_.reset();
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (tray_ && tray_->HandleMessage(message, lparam)) {
    return 0;
  }
  if (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_MINIMIZE &&
      close_behavior_ == "tray") {
    HideToTray();
    return 0;
  }
  if (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_MAXIMIZE && mini_mode_) {
    SetMiniMode(false);
  }
  if (message == WM_SIZE && wparam == SIZE_MAXIMIZED && mini_mode_) {
    SetMiniMode(false);
    ShowWindow(hwnd, SW_MAXIMIZE);
  }
  if (message == kExitApplicationMessage ||
      (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == kExitSystemMenuCommand)) {
    close_behavior_ = "exit";
    PostMessage(hwnd, WM_CLOSE, 0, 0);
    return 0;
  }
  if (message == WM_SIZE && window_channel_ && wparam != SIZE_MINIMIZED) {
    window_channel_->InvokeMethod("maximizedChanged",
        std::make_unique<flutter::EncodableValue>(wparam == SIZE_MAXIMIZED));
  }
  if (message == WM_GETMINMAXINFO && mini_mode_) {
    auto limits = reinterpret_cast<MINMAXINFO*>(lparam);
    const auto dpi = GetDpiForWindow(hwnd);
    limits->ptMinTrackSize.x = MulDiv(420, dpi, 96);
    limits->ptMinTrackSize.y = MulDiv(140, dpi, 96);
    return 0;
  }
  if (message == WM_CLOSE) {
    if (close_behavior_ == "tray") {
      HideToTray();
      return 0;
    }
    if (close_behavior_ == "minimize") {
      ShowWindow(hwnd, SW_MINIMIZE);
      return 0;
    }
    if (close_behavior_ != "exit" && window_channel_) {
      window_channel_->InvokeMethod("closeRequested", nullptr);
      return 0;
    }
  }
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

// 保存与还原窗口位置、尺寸和置顶状态。官方版增加状态回传。
// 来源 sliencio/ting-reader-flutter@cc9c07f
void FlutterWindow::SetMiniMode(bool enabled) {
  if (mini_mode_ == enabled) return;
  const HWND window = GetHandle();
  mini_mode_ = enabled;
  if (enabled) {
    GetWindowPlacement(window, &normal_placement_);
    ShowWindow(window, SW_RESTORE);
    RECT bounds;
    GetWindowRect(window, &bounds);
    const auto dpi = GetDpiForWindow(window);
    SetWindowPos(window, HWND_TOPMOST, bounds.left, bounds.top,
                 MulDiv(560, dpi, 96), MulDiv(156, dpi, 96), SWP_SHOWWINDOW);
  } else {
    SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    SetWindowPlacement(window, &normal_placement_);
  }
  if (window_channel_) {
    window_channel_->InvokeMethod("miniModeChanged",
        std::make_unique<flutter::EncodableValue>(enabled));
  }
}

void FlutterWindow::HideToTray() {
  // 图标添加失败时不能隐藏窗口，否则用户再也找不回界面。
  if (!tray_ || !tray_->Show()) return;
  ShowWindow(GetHandle(), SW_HIDE);
}

void FlutterWindow::RestoreFromTray() {
  if (tray_) tray_->Hide();
  const HWND window = GetHandle();
  ShowWindow(window, IsZoomed(window) ? SW_SHOW : SW_RESTORE);
  SetForegroundWindow(window);
}
