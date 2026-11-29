#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <deque>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  using OpenResult = std::unique_ptr<flutter::MethodResult<>>;
  using OpenQuick = std::function<void(const flutter::EncodableMap&, OpenResult)>;
  FlutterWindow(const flutter::DartProject& project, HWND dispatcher, OpenQuick open,
                std::unique_ptr<flutter::EncodableValue> request = nullptr);
  virtual ~FlutterWindow();
  bool ReceiveArgs(std::vector<std::string> values);
  void Present();
  bool saved() const { return saved_; }

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void DeliverPendingArgs();
  HWND dispatcher_;
  OpenQuick open_;
  const bool quick_;
  std::unique_ptr<flutter::EncodableValue> request_;
  bool busy_ = false;
  bool saved_ = false;
  bool dart_ready_ = false;
  std::deque<std::vector<std::string>> pending_args_;
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> args_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  std::unique_ptr<flutter::MethodChannel<>> quick_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
