#ifndef RUNNER_AUDIO_PCM_DECODER_H_
#define RUNNER_AUDIO_PCM_DECODER_H_

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/method_call.h>
#include <flutter/method_result.h>

#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <queue>

constexpr UINT kAudioDecodeCompleteMessage = WM_APP + 109;

// Decodes time windows of local audio files to 16 kHz mono Float32 PCM using
// Windows Media Foundation on a background thread and posts results back to
// the Flutter UI thread via kAudioDecodeCompleteMessage.
class AudioPcmDecoder {
 public:
  explicit AudioPcmDecoder(HWND target_window);
  ~AudioPcmDecoder();

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Must be called on the UI thread when kAudioDecodeCompleteMessage arrives.
  void DrainCompletedTasks();

  // Marks decoder destroyed so in-flight threads discard UI callbacks.
  void Shutdown();

 private:
  struct SharedState {
    std::mutex mutex;
    std::queue<std::function<void()>> completed;
    std::atomic<bool> alive{true};
    HWND window = nullptr;
  };

  std::shared_ptr<SharedState> state_;
};

#endif  // RUNNER_AUDIO_PCM_DECODER_H_
