#include "flutter_window.h"

#include <optional>
#include <shobjidl.h>
#include <wrl/client.h>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {
void PickPath(HWND owner, bool folder,
              flutter::MethodResult<flutter::EncodableValue>& result) {
  Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
  HRESULT status = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                    CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (SUCCEEDED(status)) {
    FILEOPENDIALOGOPTIONS options;
    status = dialog->GetOptions(&options);
    if (SUCCEEDED(status)) {
      status = dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST |
                                  (folder ? FOS_PICKFOLDERS : FOS_FILEMUSTEXIST));
    }
    if (SUCCEEDED(status) && !folder) {
      const COMDLG_FILTERSPEC filters[] = {{L"Executáveis Windows", L"*.exe"}};
      status = dialog->SetFileTypes(1, filters);
    }
    if (SUCCEEDED(status)) status = dialog->Show(owner);
  }
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  Microsoft::WRL::ComPtr<IShellItem> selected;
  if (SUCCEEDED(status)) status = dialog->GetResult(&selected);
  PWSTR path = nullptr;
  if (SUCCEEDED(status)) status = selected->GetDisplayName(SIGDN_FILESYSPATH, &path);
  if (SUCCEEDED(status) && path) {
    result.Success(flutter::EncodableValue(Utf8FromUtf16(path)));
  } else {
    result.Error("path_picker", "Não foi possível abrir o seletor de caminhos.");
  }
  CoTaskMemFree(path);
}
}  // namespace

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
  path_picker_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "mediaflow/windows_paths",
      &flutter::StandardMethodCodec::GetInstance());
  path_picker_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "pickDirectory" || call.method_name() == "pickExecutable") {
      PickPath(GetHandle(), call.method_name() == "pickDirectory", *result);
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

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
  if (path_picker_) {
    path_picker_->SetMethodCallHandler(nullptr);
    path_picker_.reset();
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
