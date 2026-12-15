#ifndef RUNNER_DESKTOP_INTEGRATION_H_
#define RUNNER_DESKTOP_INTEGRATION_H_

#include <windows.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <optional>
#include <string>

class DesktopIntegration {
 public:
  DesktopIntegration(HWND window, flutter::BinaryMessenger* messenger);
  ~DesktopIntegration();

  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  using Value = flutter::EncodableValue;

  void Configure(const flutter::EncodableMap& options,
                 flutter::MethodResult<Value>& result);
  void SetMenu(const flutter::EncodableMap& state);
  bool RegisterIcon();
  void RemoveIcon();
  bool Hide();
  void Restore();
  void ShowMenu(POINT point);
  void ClipboardChanged();
  void Send(const std::string& event,
            std::unique_ptr<Value> argument = nullptr);

  HWND window_;
  flutter::MethodChannel<Value> channel_;
  UINT taskbar_created_ = 0;
  bool enabled_ = false;
  bool clipboard_ = false;
  bool minimize_ = false;
  bool notifications_ = false;
  bool icon_ = false;
  bool hidden_ = false;
  bool closing_ = false;
  DWORD clipboard_sequence_ = 0;
  bool can_pause_ = false;
  bool can_resume_ = false;
  bool can_stop_ = false;
  std::wstring summary_ = L"Nenhuma execução ativa";
};

#endif  // RUNNER_DESKTOP_INTEGRATION_H_
