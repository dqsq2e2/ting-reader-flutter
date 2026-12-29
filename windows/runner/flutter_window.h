#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

#include "audio_pcm_decoder.h"
#include "tray_icon.h"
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
  // Windows 小窗模式的原生通道与窗口状态字段。
  // 来源 sliencio/ting-reader-flutter@cc9c07f
  void SetMiniMode(bool enabled);
  void HideToTray();
  void RestoreFromTray();
  bool mini_mode_ = false;
  std::string close_behavior_ = "exit";
  WINDOWPLACEMENT normal_placement_{sizeof(WINDOWPLACEMENT)};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> audio_decoder_channel_;
  std::unique_ptr<AudioPcmDecoder> audio_pcm_decoder_;
  std::unique_ptr<TrayIcon> tray_;
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
