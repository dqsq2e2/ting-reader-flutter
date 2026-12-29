#include "audio_pcm_decoder.h"

#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr UINT32 kTargetSampleRate = 16000;

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int needed = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                         static_cast<int>(utf8.size()),
                                         nullptr, 0);
  if (needed <= 0) return L"";
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      wide.data(), needed);
  return wide;
}

std::vector<float> ResampleLinear(const std::vector<float>& input,
                                  UINT32 src_rate, UINT32 dst_rate) {
  if (input.empty() || src_rate == 0 || src_rate == dst_rate) return input;
  const double ratio = static_cast<double>(src_rate) / static_cast<double>(dst_rate);
  const size_t out_len =
      std::max<size_t>(1, static_cast<size_t>(std::ceil(input.size() / ratio)));
  std::vector<float> out(out_len);
  const size_t last_idx = input.size() - 1;
  for (size_t i = 0; i < out_len; ++i) {
    const double src_pos = static_cast<double>(i) * ratio;
    const size_t idx =
        std::min<size_t>(last_idx, static_cast<size_t>(std::floor(src_pos)));
    const size_t next_idx = std::min<size_t>(last_idx, idx + 1);
    const float frac = static_cast<float>(src_pos - static_cast<double>(idx));
    out[i] = input[idx] * (1.0f - frac) + input[next_idx] * frac;
  }
  return out;
}

struct DecodeOutcome {
  bool ok = false;
  std::string error_code;
  std::string error_message;
  std::vector<uint8_t> pcm_bytes;
  bool reached_end = false;
  double actual_start_seconds = 0.0;
  double duration_seconds = 0.0;
};

DecodeOutcome DecodeWindowWithMediaFoundation(const std::string& utf8_path,
                                              double start_seconds,
                                              double duration_seconds) {
  DecodeOutcome outcome;
  const HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const bool com_initialized = SUCCEEDED(com_hr);
  const HRESULT mf_hr = MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);
  if (FAILED(mf_hr)) {
    if (com_initialized) CoUninitialize();
    outcome.error_code = "mf_startup_failed";
    outcome.error_message = "Media Foundation failed to initialize";
    return outcome;
  }

  IMFSourceReader* reader = nullptr;
  IMFMediaType* actual_type = nullptr;
  auto cleanup = [&]() {
    if (actual_type) actual_type->Release();
    if (reader) reader->Release();
    MFShutdown();
    if (com_initialized) CoUninitialize();
  };

  const std::wstring wide_path = Utf16FromUtf8(utf8_path);
  HRESULT hr = MFCreateSourceReaderFromURL(wide_path.c_str(), nullptr, &reader);
  if (FAILED(hr) || reader == nullptr) {
    cleanup();
    outcome.error_code = "open_failed";
    outcome.error_message = "Could not open audio file with Media Foundation";
    return outcome;
  }

  reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
  hr = reader->SetStreamSelection(
      static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), TRUE);
  if (FAILED(hr)) {
    cleanup();
    outcome.error_code = "no_audio_stream";
    outcome.error_message = "No audio stream found";
    return outcome;
  }

  // First try asking Media Foundation to output 16 kHz mono 32-bit float directly.
  auto try_configure = [&](const GUID& subtype, bool force_target_format) -> bool {
    IMFMediaType* desired = nullptr;
    if (FAILED(MFCreateMediaType(&desired))) return false;
    desired->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
    desired->SetGUID(MF_MT_SUBTYPE, subtype);
    if (force_target_format) {
      desired->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1);
      desired->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, kTargetSampleRate);
      desired->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 32);
      desired->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 4);
      desired->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, kTargetSampleRate * 4);
    }
    const HRESULT set_hr = reader->SetCurrentMediaType(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), nullptr, desired);
    desired->Release();
    return SUCCEEDED(set_hr);
  };

  if (!try_configure(MFAudioFormat_Float, true)) {
    if (!try_configure(MFAudioFormat_Float, false)) {
      if (!try_configure(MFAudioFormat_PCM, false)) {
        cleanup();
        outcome.error_code = "format_failed";
        outcome.error_message = "Failed to negotiate PCM output format";
        return outcome;
      }
    }
  }

  hr = reader->GetCurrentMediaType(
      static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), &actual_type);
  if (FAILED(hr) || actual_type == nullptr) {
    cleanup();
    outcome.error_code = "media_type_failed";
    outcome.error_message = "Could not query output audio format";
    return outcome;
  }

  GUID subtype = GUID_NULL;
  actual_type->GetGUID(MF_MT_SUBTYPE, &subtype);
  UINT32 sample_rate = kTargetSampleRate;
  UINT32 channels = 1;
  UINT32 bits_per_sample = 32;
  actual_type->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &sample_rate);
  actual_type->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels);
  actual_type->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, &bits_per_sample);
  if (channels == 0) channels = 1;
  if (sample_rate == 0) sample_rate = kTargetSampleRate;
  const bool is_float = (subtype == MFAudioFormat_Float);

  LONGLONG total_duration_100ns = -1;
  {
    PROPVARIANT dur_prop;
    PropVariantInit(&dur_prop);
    if (SUCCEEDED(reader->GetPresentationAttribute(
            static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION,
            &dur_prop))) {
      if (dur_prop.vt == VT_UI8) {
        total_duration_100ns = static_cast<LONGLONG>(dur_prop.uhVal.QuadPart);
      } else if (dur_prop.vt == VT_I8) {
        total_duration_100ns = dur_prop.hVal.QuadPart;
      }
    }
    PropVariantClear(&dur_prop);
  }

  const LONGLONG start_100ns = static_cast<LONGLONG>(start_seconds * 10000000.0);
  const LONGLONG end_100ns =
      static_cast<LONGLONG>((start_seconds + duration_seconds) * 10000000.0);

  if (total_duration_100ns > 0 && start_100ns >= total_duration_100ns) {
    cleanup();
    outcome.ok = true;
    outcome.reached_end = true;
    outcome.actual_start_seconds = start_seconds;
    outcome.duration_seconds = 0.0;
    return outcome;
  }

  if (start_100ns > 0) {
    PROPVARIANT seek_prop;
    PropVariantInit(&seek_prop);
    seek_prop.vt = VT_I8;
    seek_prop.hVal.QuadPart = start_100ns;
    reader->SetCurrentPosition(GUID_NULL, seek_prop);
    PropVariantClear(&seek_prop);
  }

  std::vector<float> mono_samples;
  mono_samples.reserve(static_cast<size_t>(sample_rate * duration_seconds) + 1024);
  bool reached_eof = false;
  bool has_first_ts = false;
  LONGLONG first_accepted_100ns = start_100ns;

  while (true) {
    DWORD stream_index = 0;
    DWORD flags = 0;
    LONGLONG timestamp = 0;
    IMFSample* sample = nullptr;
    hr = reader->ReadSample(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), 0,
        &stream_index, &flags, &timestamp, &sample);
    if (FAILED(hr)) {
      if (sample) sample->Release();
      cleanup();
      outcome.error_code = "read_failed";
      outcome.error_message = "Media Foundation failed while reading audio samples";
      return outcome;
    }
    if ((flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
      reached_eof = true;
      if (sample) sample->Release();
      break;
    }
    if ((flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) != 0) {
      if (actual_type) actual_type->Release();
      actual_type = nullptr;
      if (SUCCEEDED(reader->GetCurrentMediaType(
              static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
              &actual_type)) &&
          actual_type != nullptr) {
        actual_type->GetGUID(MF_MT_SUBTYPE, &subtype);
        actual_type->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &sample_rate);
        actual_type->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels);
        actual_type->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, &bits_per_sample);
        if (channels == 0) channels = 1;
        if (sample_rate == 0) sample_rate = kTargetSampleRate;
      }
    }
    if (!sample) continue;

    IMFMediaBuffer* buffer = nullptr;
    hr = sample->ConvertToContiguousBuffer(&buffer);
    if (SUCCEEDED(hr) && buffer != nullptr) {
      BYTE* data = nullptr;
      DWORD max_len = 0;
      DWORD cur_len = 0;
      if (SUCCEEDED(buffer->Lock(&data, &max_len, &cur_len)) && data && cur_len > 0) {
        const UINT32 bytes_per_sample = std::max<UINT32>(1, bits_per_sample / 8);
        const UINT32 frame_bytes = bytes_per_sample * channels;
        const size_t total_frames = cur_len / frame_bytes;
        if (total_frames > 0) {
          const LONGLONG frame_dur_100ns =
              static_cast<LONGLONG>((static_cast<double>(total_frames) / sample_rate) *
                                    10000000.0);
          const LONGLONG frame_end_100ns = timestamp + frame_dur_100ns;
          if (frame_end_100ns > start_100ns && timestamp < end_100ns) {
            size_t skip_frames = 0;
            if (timestamp < start_100ns) {
              const double delta_sec =
                  static_cast<double>(start_100ns - timestamp) / 10000000.0;
              skip_frames = std::min<size_t>(
                  total_frames, static_cast<size_t>(std::floor(delta_sec * sample_rate)));
            }
            size_t max_frames = total_frames;
            if (frame_end_100ns > end_100ns) {
              const double delta_sec =
                  static_cast<double>(end_100ns - timestamp) / 10000000.0;
              max_frames = std::clamp<size_t>(
                  static_cast<size_t>(std::ceil(delta_sec * sample_rate)),
                  skip_frames, total_frames);
            }
            if (max_frames > skip_frames) {
              if (!has_first_ts) {
                has_first_ts = true;
                first_accepted_100ns =
                    timestamp +
                    static_cast<LONGLONG>((static_cast<double>(skip_frames) /
                                           sample_rate) *
                                          10000000.0);
              }
              const float inv_ch = 1.0f / static_cast<float>(channels);
              for (size_t f = skip_frames; f < max_frames; ++f) {
                const BYTE* frame_ptr = data + f * frame_bytes;
                float sum = 0.0f;
                if (is_float && bits_per_sample == 32) {
                  for (UINT32 ch = 0; ch < channels; ++ch) {
                    float v = 0.0f;
                    std::memcpy(&v, frame_ptr + ch * 4, 4);
                    sum += v;
                  }
                } else if (bits_per_sample == 16) {
                  for (UINT32 ch = 0; ch < channels; ++ch) {
                    int16_t v = 0;
                    std::memcpy(&v, frame_ptr + ch * 2, 2);
                    sum += static_cast<float>(v) / 32768.0f;
                  }
                } else if (bits_per_sample == 24) {
                  for (UINT32 ch = 0; ch < channels; ++ch) {
                    const BYTE* p = frame_ptr + ch * 3;
                    int32_t v = (static_cast<int32_t>(p[0])) |
                                (static_cast<int32_t>(p[1]) << 8) |
                                (static_cast<int32_t>(static_cast<int8_t>(p[2])) << 16);
                    sum += static_cast<float>(v) / 8388608.0f;
                  }
                } else if (bits_per_sample == 32) {
                  for (UINT32 ch = 0; ch < channels; ++ch) {
                    int32_t v = 0;
                    std::memcpy(&v, frame_ptr + ch * 4, 4);
                    sum += static_cast<float>(static_cast<double>(v) / 2147483648.0);
                  }
                } else {
                  for (UINT32 ch = 0; ch < channels; ++ch) {
                    sum += (static_cast<float>(frame_ptr[ch]) - 128.0f) / 128.0f;
                  }
                }
                mono_samples.push_back(std::clamp(sum * inv_ch, -1.0f, 1.0f));
              }
            }
          }
          buffer->Unlock();
          buffer->Release();
          sample->Release();
          if (frame_end_100ns >= end_100ns) break;
          continue;
        }
        buffer->Unlock();
      }
      buffer->Release();
    }
    sample->Release();
  }

  cleanup();

  const std::vector<float> resampled =
      ResampleLinear(mono_samples, sample_rate, kTargetSampleRate);
  outcome.pcm_bytes.resize(resampled.size() * sizeof(float));
  if (!resampled.empty()) {
    std::memcpy(outcome.pcm_bytes.data(), resampled.data(), outcome.pcm_bytes.size());
  }
  outcome.ok = true;
  outcome.actual_start_seconds =
      static_cast<double>(first_accepted_100ns) / 10000000.0;
  outcome.duration_seconds =
      static_cast<double>(resampled.size()) / static_cast<double>(kTargetSampleRate);
  outcome.reached_end =
      reached_eof ||
      (total_duration_100ns > 0 && end_100ns >= total_duration_100ns - 1000000LL);
  return outcome;
}

}  // namespace

AudioPcmDecoder::AudioPcmDecoder(HWND target_window)
    : state_(std::make_shared<SharedState>()) {
  state_->window = target_window;
}

AudioPcmDecoder::~AudioPcmDecoder() {
  Shutdown();
}

void AudioPcmDecoder::Shutdown() {
  if (!state_) return;
  state_->alive.store(false);
  std::lock_guard<std::mutex> lock(state_->mutex);
  while (!state_->completed.empty()) {
    state_->completed.pop();
  }
}

void AudioPcmDecoder::DrainCompletedTasks() {
  if (!state_ || !state_->alive.load()) return;
  std::queue<std::function<void()>> batch;
  {
    std::lock_guard<std::mutex> lock(state_->mutex);
    std::swap(batch, state_->completed);
  }
  while (!batch.empty()) {
    auto fn = std::move(batch.front());
    batch.pop();
    if (fn) fn();
  }
}

void AudioPcmDecoder::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "decodeWindow") {
    result->NotImplemented();
    return;
  }

  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (!args) {
    result->Error("invalid_args", "Expected argument map");
    return;
  }

  std::string path;
  double start_seconds = 0.0;
  double duration_seconds = 20.0;

  if (auto it = args->find(flutter::EncodableValue("path")); it != args->end()) {
    if (auto* s = std::get_if<std::string>(&it->second)) path = *s;
  }
  if (auto it = args->find(flutter::EncodableValue("startSeconds"));
      it != args->end()) {
    if (auto* d = std::get_if<double>(&it->second)) {
      start_seconds = std::max(0.0, *d);
    } else if (auto* i = std::get_if<int32_t>(&it->second)) {
      start_seconds = std::max(0.0, static_cast<double>(*i));
    }
  }
  if (auto it = args->find(flutter::EncodableValue("durationSeconds"));
      it != args->end()) {
    if (auto* d = std::get_if<double>(&it->second)) {
      duration_seconds = std::max(0.5, *d);
    } else if (auto* i = std::get_if<int32_t>(&it->second)) {
      duration_seconds = std::max(0.5, static_cast<double>(*i));
    }
  }

  if (path.empty()) {
    result->Error("invalid_args", "Audio path is required");
    return;
  }

  auto state = state_;
  auto shared_result =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
          std::move(result));
  std::thread([state, shared_result, path, start_seconds, duration_seconds]() {
    DecodeOutcome outcome =
        DecodeWindowWithMediaFoundation(path, start_seconds, duration_seconds);
    if (!state->alive.load()) return;
    {
      std::lock_guard<std::mutex> lock(state->mutex);
      if (!state->alive.load()) return;
      state->completed.push([shared_result, outcome = std::move(outcome)]() mutable {
        if (!outcome.ok) {
          shared_result->Error(outcome.error_code, outcome.error_message);
          return;
        }
        flutter::EncodableMap payload;
        payload[flutter::EncodableValue("pcmBytes")] =
            flutter::EncodableValue(std::move(outcome.pcm_bytes));
        payload[flutter::EncodableValue("sampleRate")] =
            flutter::EncodableValue(static_cast<int32_t>(kTargetSampleRate));
        payload[flutter::EncodableValue("reachedEnd")] =
            flutter::EncodableValue(outcome.reached_end);
        payload[flutter::EncodableValue("actualStartSeconds")] =
            flutter::EncodableValue(outcome.actual_start_seconds);
        payload[flutter::EncodableValue("durationSeconds")] =
            flutter::EncodableValue(outcome.duration_seconds);
        shared_result->Success(flutter::EncodableValue(std::move(payload)));
      });
    }
    if (state->window != nullptr) {
      PostMessage(state->window, kAudioDecodeCompleteMessage, 0, 0);
    }
  }).detach();
}
