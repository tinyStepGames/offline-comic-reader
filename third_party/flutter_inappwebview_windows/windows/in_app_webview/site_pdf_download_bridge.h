#ifndef OFFLINE_READER_SITE_PDF_DOWNLOAD_BRIDGE_H_
#define OFFLINE_READER_SITE_PDF_DOWNLOAD_BRIDGE_H_

// site-pdf-webview-download-v1
// Explicitly armed, per-WebView download receiver.
// Does not replay requests, read cookies, or execute page scripts.

#include <Windows.h>
#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <wil/com.h>
#include <wil/resource.h>
#include <wrl.h>

#include <chrono>
#include <filesystem>
#include <memory>
#include <regex>
#include <string>
#include <variant>

#include "../utils/strconv.h"

namespace flutter_inappwebview_plugin
{
  class SitePdfDownloadBridge
  {
  private:
    static constexpr INT64 MaxBytes = 256LL * 1024LL * 1024LL;

    struct State
    {
      wil::com_ptr<ICoreWebView2> view;
      wil::com_ptr<ICoreWebView2DownloadOperation> operation;
      EventRegistrationToken progressToken{};
      bool hasProgressToken = false;
      bool supported = false;

      std::string phase = "idle";
      std::string code;
      std::wstring directory;
      std::wstring path;
      INT64 received = 0;
      INT64 total = -1;

      std::chrono::steady_clock::time_point started;
    };

    std::shared_ptr<State> state_;
    wil::com_ptr<ICoreWebView2_4> view4_;
    EventRegistrationToken startingToken_{};
    bool hasStartingToken_ = false;

    std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

    static bool IsViewer(const std::string& url)
    {
      static const std::regex pattern(
        R"(^https://pdftoshokan[.]com(:443)?/pdf/view[0-9]+/web/viewer[.]html([?#].*)?$)",
        std::regex::icase);
      return std::regex_match(url, pattern);
    }

    static bool IsDownloadTarget(const std::string& url)
    {
      static const std::regex pdf(
        R"(^https://n3[.]pdftoshokan[.]com(:443)?/[^?#]*[.]pdf([?][^#]*)?(#.*)?$)",
        std::regex::icase);

      static const std::regex blob(
        R"(^blob:https://(pdftoshokan[.]com|n3[.]pdftoshokan[.]com)(:443)?/.+$)",
        std::regex::icase);

      return std::regex_match(url, pdf) || std::regex_match(url, blob);
    }

    static bool IsMime(const std::string& mime)
    {
      return mime == "application/pdf" ||
        mime == "application/octet-stream" ||
        mime == "binary/octet-stream" ||
        mime.empty();
    }

    static void Cleanup(const std::shared_ptr<State>& s)
    {
      if (s->operation) {
        if (s->hasProgressToken) {
          s->operation->remove_BytesReceivedChanged(s->progressToken);
          s->hasProgressToken = false;
        }

        COREWEBVIEW2_DOWNLOAD_STATE current{};
        if (SUCCEEDED(s->operation->get_State(&current)) &&
          current == COREWEBVIEW2_DOWNLOAD_STATE_IN_PROGRESS) {
          s->operation->Cancel();
        }

        s->operation.reset();
      }

      if (!s->path.empty()) {
        DeleteFileW(s->path.c_str());
        s->path.clear();
      }
    }

    static void Fail(
      const std::shared_ptr<State>& s,
      const std::string& code)
    {
      s->phase = "failed";
      s->code = code;

      if (s->operation) {
        s->operation->Cancel();
      }
    }

    static void Refresh(const std::shared_ptr<State>& s)
    {
      if (s->phase != "armed" && s->phase != "downloading") {
        return;
      }

      const auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(
        std::chrono::steady_clock::now() - s->started).count();

      if ((s->phase == "armed" && elapsed > 180) ||
        (s->phase == "downloading" && elapsed > 600)) {
        Fail(s, "timeout");
        return;
      }

      if (!s->operation) {
        return;
      }

      s->operation->get_BytesReceived(&s->received);
      s->operation->get_TotalBytesToReceive(&s->total);

      if (s->received > MaxBytes || s->total > MaxBytes) {
        Fail(s, "too-large");
        return;
      }

      COREWEBVIEW2_DOWNLOAD_STATE current{};
      if (FAILED(s->operation->get_State(&current))) {
        Fail(s, "state");
        return;
      }

      if (current == COREWEBVIEW2_DOWNLOAD_STATE_COMPLETED) {
        s->phase = "completed";
      }
      else if (current == COREWEBVIEW2_DOWNLOAD_STATE_INTERRUPTED) {
        s->phase = "failed";
        s->code = "interrupted";
      }
    }

    static flutter::EncodableMap Snapshot(
      const std::shared_ptr<State>& s)
    {
      Refresh(s);

      flutter::EncodableMap value;
      value[flutter::EncodableValue("state")] =
        flutter::EncodableValue(s->phase);
      value[flutter::EncodableValue("code")] =
        flutter::EncodableValue(s->code);
      value[flutter::EncodableValue("received")] =
        flutter::EncodableValue(static_cast<int64_t>(s->received));
      value[flutter::EncodableValue("total")] =
        flutter::EncodableValue(static_cast<int64_t>(s->total));

      if (s->phase == "completed") {
        value[flutter::EncodableValue("path")] =
          flutter::EncodableValue(wide_to_utf8(s->path));
      }

      return value;
    }

    static HRESULT OnDownload(
      const std::shared_ptr<State>& s,
      ICoreWebView2DownloadStartingEventArgs* args)
    {
      // Not armed: do not change the normal WebView download.
      if (s->phase != "armed") {
        return S_OK;
      }

      Refresh(s);

      if (s->phase != "armed") {
        args->put_Cancel(TRUE);
        return S_OK;
      }

      wil::unique_cotaskmem_string source;
      if (!s->view ||
        FAILED(s->view->get_Source(&source)) ||
        !source ||
        !IsViewer(wide_to_utf8(source.get()))) {
        args->put_Cancel(TRUE);
        Fail(s, "source");
        return S_OK;
      }

      wil::com_ptr<ICoreWebView2DownloadOperation> operation;
      if (FAILED(args->get_DownloadOperation(operation.put())) ||
        !operation) {
        args->put_Cancel(TRUE);
        Fail(s, "operation");
        return S_OK;
      }

      wil::unique_cotaskmem_string uri;
      wil::unique_cotaskmem_string mime;

      if (FAILED(operation->get_Uri(&uri)) ||
        !uri ||
        !IsDownloadTarget(wide_to_utf8(uri.get()))) {
        args->put_Cancel(TRUE);
        Fail(s, "target");
        return S_OK;
      }

      if (FAILED(operation->get_MimeType(&mime)) ||
        !IsMime(mime ? wide_to_utf8(mime.get()) : "")) {
        args->put_Cancel(TRUE);
        Fail(s, "mime");
        return S_OK;
      }

      INT64 total = -1;
      operation->get_TotalBytesToReceive(&total);

      if (total > MaxBytes) {
        args->put_Cancel(TRUE);
        Fail(s, "too-large");
        return S_OK;
      }

      // Reserve a unique file in the application-owned directory.
      // Only this newly reserved file may be overwritten.
      wchar_t temporary[MAX_PATH + 1]{};

      if (GetTempFileNameW(
        s->directory.c_str(), L"ocr", 0, temporary) == 0) {
        args->put_Cancel(TRUE);
        Fail(s, "file");
        return S_OK;
      }

      s->path = temporary;

      if (FAILED(args->put_ResultFilePath(s->path.c_str())) ||
        FAILED(args->put_Handled(TRUE))) {
        args->put_Cancel(TRUE);
        DeleteFileW(s->path.c_str());
        s->path.clear();
        Fail(s, "file");
        return S_OK;
      }

      s->operation = std::move(operation);
      s->total = total;
      s->received = 0;
      s->phase = "downloading";
      s->started = std::chrono::steady_clock::now();

      std::weak_ptr<State> weak = s;

      const HRESULT progressResult =
        s->operation->add_BytesReceivedChanged(
          Microsoft::WRL::Callback<
            ICoreWebView2BytesReceivedChangedEventHandler>(
            [weak](
              ICoreWebView2DownloadOperation*,
              IUnknown*) -> HRESULT
            {
              const auto locked = weak.lock();
              if (locked) {
                Refresh(locked);
              }
              return S_OK;
            }).Get(),
          &s->progressToken);

      s->hasProgressToken = SUCCEEDED(progressResult);

      // Small downloads may already be complete here.
      Refresh(s);
      return S_OK;
    }

  public:
    SitePdfDownloadBridge(
      ICoreWebView2* view,
      flutter::BinaryMessenger* messenger,
      const std::string& id)
      : state_(std::make_shared<State>())
    {
      state_->view = view;

      if (view &&
        SUCCEEDED(view->QueryInterface(IID_PPV_ARGS(view4_.put())))) {
        std::weak_ptr<State> weak = state_;

        const HRESULT registration = view4_->add_DownloadStarting(
          Microsoft::WRL::Callback<
            ICoreWebView2DownloadStartingEventHandler>(
            [weak](
              ICoreWebView2*,
              ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT
            {
              const auto locked = weak.lock();
              return locked ? OnDownload(locked, args) : S_OK;
            }).Get(),
          &startingToken_);

        hasStartingToken_ = SUCCEEDED(registration);
        state_->supported = hasStartingToken_;
      }

      channel_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger,
          "offline_comic_reader/site_pdf_download/" + id,
          &flutter::StandardMethodCodec::GetInstance());

      const auto state = state_;

      channel_->SetMethodCallHandler(
        [state](
          const flutter::MethodCall<flutter::EncodableValue>& call,
          std::unique_ptr<
            flutter::MethodResult<flutter::EncodableValue>> result)
        {
          if (call.method_name() == "arm") {
            if (!state->supported) {
              result->Error("unsupported", "Download API unavailable");
              return;
            }

            if (state->phase == "armed" ||
              state->phase == "downloading") {
              result->Error("busy", "Download receiver already active");
              return;
            }

            const auto* raw = call.arguments();
            const auto* map = raw
              ? std::get_if<flutter::EncodableMap>(raw)
              : nullptr;

            if (!map) {
              result->Error("arguments", "Directory is required");
              return;
            }

            const auto entry = map->find(
              flutter::EncodableValue("directory"));

            const auto* directory =
              entry == map->end()
              ? nullptr
              : std::get_if<std::string>(&entry->second);

            if (!directory || directory->empty()) {
              result->Error("arguments", "Directory is required");
              return;
            }

            const std::wstring wide = utf8_to_wide(*directory);
            const std::filesystem::path path(wide);
            std::error_code error;

            if (!path.is_absolute() ||
              wide.length() > 200 ||
              !std::filesystem::is_directory(path, error) ||
              error) {
              result->Error("directory", "Directory unavailable");
              return;
            }

            wil::unique_cotaskmem_string source;
            if (!state->view ||
              FAILED(state->view->get_Source(&source)) ||
              !source ||
              !IsViewer(wide_to_utf8(source.get()))) {
              result->Error("source", "Open the site PDF viewer first");
              return;
            }

            Cleanup(state);
            state->directory = wide;
            state->phase = "armed";
            state->code.clear();
            state->received = 0;
            state->total = -1;
            state->started = std::chrono::steady_clock::now();

            result->Success();
          }
          else if (call.method_name() == "snapshot") {
            result->Success(flutter::EncodableValue(Snapshot(state)));
          }
          else if (call.method_name() == "cancel") {
            state->phase = "cancelled";
            Cleanup(state);
            result->Success();
          }
          else {
            result->NotImplemented();
          }
        });
    }

    ~SitePdfDownloadBridge()
    {
      if (channel_) {
        channel_->SetMethodCallHandler(nullptr);
      }

      if (view4_ && hasStartingToken_) {
        view4_->remove_DownloadStarting(startingToken_);
      }

      state_->phase = "cancelled";
      Cleanup(state_);
    }
  };
}

#endif