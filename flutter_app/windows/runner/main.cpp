#include <flutter/dart_project.h>
#include <flutter/flutter_engine.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cwchar>
#include <deque>
#include <utility>

#include "flutter_window.h"
#include "single_instance.h"
#include "utils.h"

// The single-instance receiver outlives both visible windows. Either window
// can be opened first or closed while the other keeps the process running.
class AppWindows {
 public:
  bool Initialize() {
    WNDCLASSW cls{};
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpszClassName = kKeyTaoWindowClass;
    cls.lpfnWndProc = WndProc;
    if (!RegisterClassW(&cls)) return false;
    receiver_ = CreateWindowExW(WS_EX_TOOLWINDOW, kKeyTaoWindowClass, L"", WS_POPUP,
                                0, 0, 0, 0, nullptr, nullptr, cls.hInstance, this);
    return receiver_ != nullptr;
  }

  bool AcceptForwardedLaunches() {
    return SetPropW(receiver_, kKeyTaoWindowReady, reinterpret_cast<HANDLE>(1)) != FALSE;
  }
  ~AppWindows() {
    if (receiver_) {
      RemovePropW(receiver_, kKeyTaoWindowReady);
      DestroyWindow(receiver_);
    }
  }

  bool Launch(std::vector<std::string> args) {
    ReapWindows();
    using Value = flutter::EncodableValue;
    if (args.size() == 1) {
      const auto& arg = args.front();
      if (arg == "keytao://ime/quick-add") {
        return OpenQuick({{Value("pending"), Value(true)}}, nullptr);
      }
      if (arg == "keytao://ime/add-word" || arg.rfind("keytao://ime/add-word?", 0) == 0 ||
          arg == "keytao://ime/edit-code-order" || arg.rfind("keytao://ime/edit-code-order?", 0) == 0 ||
          arg == "keytao://ime/insert-code-word" || arg.rfind("keytao://ime/insert-code-word?", 0) == 0) {
        return OpenQuick({{Value("url"), Value(arg)}}, nullptr);
      }
      if (arg == "--quick-add-window") return false;
    }
    if (main_) return main_->ReceiveArgs(std::move(args));
    flutter::DartProject project(L"data");
    project.set_dart_entrypoint_arguments(std::move(args));
    main_ = std::make_unique<FlutterWindow>(project, receiver_,
        [this](const flutter::EncodableMap& request, FlutterWindow::OpenResult result) {
          OpenQuick(request, std::move(result));
        });
    if (main_->Create(L"KeyTao", {10, 10}, {1100, 700})) return true;
    main_.reset();
    return false;
  }

 private:
  bool OpenQuick(const flutter::EncodableMap& request, FlutterWindow::OpenResult result) {
    ReapWindows();
    pending_quick_.emplace_back(request, std::move(result));
    if (quick_) {
      quick_->Present();
      return true;
    }
    return OpenNextQuick();
  }

  bool OpenNextQuick() {
    auto [request, result] = std::move(pending_quick_.front());
    pending_quick_.pop_front();
    flutter::DartProject project(L"data");
    project.set_dart_entrypoint("quickAddMain");
    quick_ = std::make_unique<FlutterWindow>(project, receiver_, nullptr,
        std::make_unique<flutter::EncodableValue>(request));
    if (!quick_->Create(L"\u8bcd\u6761\u5de5\u5177 \u00b7 KeyTao",
                        {0, 0}, {540, 580}, true)) {
      quick_.reset();
      if (result) result->Error("WINDOW_FAILED", "Could not open the dictionary window.");
      return false;
    }
    opener_ = std::move(result);
    return true;
  }

  void ReapWindows() {
    if (main_ && !main_->GetHandle()) {
      opener_.reset();
      for (auto& request : pending_quick_) request.second.reset();
      main_.reset();
    }
    if (quick_ && !quick_->GetHandle()) {
      if (opener_) opener_->Success(flutter::EncodableValue(quick_->saved()));
      opener_.reset();
      quick_.reset();
    }
  }

  bool Receive(const COPYDATASTRUCT* data) {
    if (!data || data->dwData != kKeyTaoArgsMessage || !data->lpData ||
        data->cbData < sizeof(wchar_t) || data->cbData > 32768 * sizeof(wchar_t) ||
        data->cbData % sizeof(wchar_t) != 0) return false;
    const auto* text = static_cast<const wchar_t*>(data->lpData);
    const size_t length = data->cbData / sizeof(wchar_t);
    if (text[length - 1] != L'\0' || wcsnlen(text, length) != length - 1) return false;
    int count = 0;
    wchar_t** args = CommandLineToArgvW(text, &count);
    if (!args) return false;
    std::vector<std::string> values;
    for (int i = 1; i < count; ++i) values.push_back(Utf8FromUtf16(args[i]));
    LocalFree(args);
    // Accept the IPC reply before starting a Flutter engine. A cold engine can
    // take longer than the sender's bounded SendMessageTimeout.
    if (activations_.size() >= 64 || !PostMessageW(receiver_, kDispatchArgs, 0, 0)) {
      return false;
    }
    activations_.push_back(std::move(values));
    return true;
  }

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_NCCREATE) {
      SetWindowLongPtrW(hwnd, GWLP_USERDATA,
          reinterpret_cast<LONG_PTR>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams));
    }
    auto* self = reinterpret_cast<AppWindows*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self && message == WM_COPYDATA) {
      return self->Receive(reinterpret_cast<const COPYDATASTRUCT*>(lparam)) ? TRUE : FALSE;
    }
    if (self && message == kDispatchArgs && !self->activations_.empty()) {
      auto args = std::move(self->activations_.front());
      self->activations_.pop_front();
      self->Launch(std::move(args));
      return 0;
    }
    if (self && message == kKeyTaoWindowClosed) {
      self->ReapWindows();
      while (!self->quick_ && !self->pending_quick_.empty()) self->OpenNextQuick();
      if (!self->main_ && !self->quick_ && self->activations_.empty()) PostQuitMessage(0);
      return 0;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }

  HWND receiver_ = nullptr;
  static constexpr UINT kDispatchArgs = WM_APP + 3;
  std::deque<std::vector<std::string>> activations_;
  std::deque<std::pair<flutter::EncodableMap, FlutterWindow::OpenResult>> pending_quick_;
  std::unique_ptr<FlutterWindow> main_;
  std::unique_ptr<FlutterWindow> quick_;
  FlutterWindow::OpenResult opener_;
};

static int RunCommand(const flutter::DartProject& project) {
  flutter::FlutterEngine engine(project);
  if (!engine.Run()) return EXIT_FAILURE;
  MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  return EXIT_FAILURE;
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  // Command invocations need their own completion and exit code.
  const bool command = std::any_of(
      command_line_arguments.begin(), command_line_arguments.end(),
      [](const std::string& arg) {
        return arg == "--deploy" || arg == "--reload" ||
               arg == "--disable-engine" || arg == "--enable-engine";
      });
  SingleInstance single_instance;
  if (!command) {
    const auto launch = single_instance.AcquireOrForward();
    if (launch != SingleInstance::Result::primary) {
      return launch == SingleInstance::Result::forwarded ? EXIT_SUCCESS : EXIT_FAILURE;
    }
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  if (command) FlutterDesktopResyncOutputStreams();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  if (command) {
    project.set_dart_entrypoint_arguments(std::move(command_line_arguments));
    const int result = RunCommand(project);
    ::CoUninitialize();
    return result;
  }

  AppWindows windows;
  if (!windows.Initialize() || !windows.Launch(std::move(command_line_arguments)) ||
      !windows.AcceptForwardedLaunches()) {
    return EXIT_FAILURE;
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
