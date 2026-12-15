#include "desktop_integration.h"

#include <shellapi.h>
#include <windowsx.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <iterator>

#include "resource.h"
#include "utils.h"

namespace {
using Value = flutter::EncodableValue;
constexpr UINT kTray = WM_APP + 17;
constexpr UINT kClose = WM_APP + 18;
constexpr UINT_PTR kClipboardTimer = 5901;
constexpr UINT kIconId = 1;
constexpr size_t kClipboardLimit = 16384;

template <typename T>
const T* Field(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(Value(key));
  return it == map.end() ? nullptr : std::get_if<T>(&it->second);
}

bool Flag(const flutter::EncodableMap& map, const char* key) {
  const auto value = Field<bool>(map, key);
  return value && *value;
}

NOTIFYICONDATAW IconData(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  return data;
}

std::wstring Wide(const std::string& text) {
  if (text.empty() || text.size() > 512) return {};
  const auto length = static_cast<int>(text.size());
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       text.data(), length, nullptr, 0);
  if (count <= 0) return {};
  std::wstring result(count, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), length,
                      result.data(), count);
  return result;
}
}  // namespace

DesktopIntegration::DesktopIntegration(HWND window,
                                       flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(messenger, "mediaflow/desktop",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const auto* argument = call.arguments();
    const auto* map = argument ? std::get_if<flutter::EncodableMap>(argument)
                               : nullptr;
    if (method == "configure" && map) {
      Configure(*map, *result);
    } else if (!enabled_) {
      result->Success(Value(false));
    } else if (method == "menu" && map) {
      SetMenu(*map);
      result->Success(Value(true));
    } else if (method == "hide") {
      result->Success(Value(Hide()));
    } else if (method == "close") {
      if (!closing_) closing_ = PostMessageW(window_, kClose, 0, 0) != FALSE;
      result->Success(Value(closing_));
    } else if (method == "notify") {
      const auto* text = argument ? std::get_if<std::string>(argument) : nullptr;
      const auto message = text ? Wide(*text) : std::wstring();
      bool submitted = false;
      if (notifications_ && !message.empty() && RegisterIcon()) {
        auto data = IconData(window_);
        data.uFlags = NIF_INFO | NIF_REALTIME;
        wcscpy_s(data.szInfoTitle, L"MediaFlow");
        wcsncpy_s(data.szInfo, message.c_str(), _TRUNCATE);
        data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
        submitted = Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
        if (!submitted) {
          RemoveIcon();
          if (hidden_) Restore();
        }
      }
      result->Success(Value(submitted));
    } else {
      result->NotImplemented();
    }
  });
}

DesktopIntegration::~DesktopIntegration() {
  KillTimer(window_, kClipboardTimer);
  if (clipboard_) RemoveClipboardFormatListener(window_);
  RemoveIcon();
  channel_.SetMethodCallHandler(nullptr);
}

void DesktopIntegration::Configure(const flutter::EncodableMap& options,
                                   flutter::MethodResult<Value>& result) {
  enabled_ = Flag(options, "enabled");
  minimize_ = enabled_ && Flag(options, "minimize");
  notifications_ = enabled_ && Flag(options, "notifications");
  if (enabled_ && taskbar_created_ == 0) {
    taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  }
  const bool requested = enabled_ && Flag(options, "clipboard");
  if (requested && !clipboard_) {
    clipboard_sequence_ = GetClipboardSequenceNumber();
    clipboard_ = AddClipboardFormatListener(window_) != FALSE;
  } else if (!requested && clipboard_) {
    clipboard_ = false;
    KillTimer(window_, kClipboardTimer);
    RemoveClipboardFormatListener(window_);
  }
  if (!enabled_ && hidden_) Restore();
  if (!hidden_ && !notifications_ && !minimize_) RemoveIcon();
  result.Success(Value(!requested || clipboard_));
}

bool DesktopIntegration::RegisterIcon() {
  if (!enabled_ || !taskbar_created_) return false;
  auto data = IconData(window_);
  if (icon_) {
    if (Shell_NotifyIconW(NIM_MODIFY, &data)) return true;
    RemoveIcon();
  }
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTray;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr),
                        MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(data.szTip, L"MediaFlow");
  if (!data.hIcon || !Shell_NotifyIconW(NIM_ADD, &data)) return false;
  icon_ = true;
  data.uVersion = NOTIFYICON_VERSION_4;
  if (!Shell_NotifyIconW(NIM_SETVERSION, &data)) RemoveIcon();
  return icon_;
}

void DesktopIntegration::RemoveIcon() {
  if (!icon_) return;
  auto data = IconData(window_);
  Shell_NotifyIconW(NIM_DELETE, &data);
  icon_ = false;
}

bool DesktopIntegration::Hide() {
  if (!RegisterIcon()) return false;
  hidden_ = true;
  ShowWindow(window_, SW_HIDE);
  hidden_ = !IsWindowVisible(window_);
  return hidden_;
}

void DesktopIntegration::Restore() {
  hidden_ = false;
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  if (!IsWindowVisible(window_)) {
    SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_SHOWWINDOW);
  }
  SetForegroundWindow(window_);
}

void DesktopIntegration::SetMenu(const flutter::EncodableMap& state) {
  if (const auto* summary = Field<std::string>(state, "summary")) {
    summary_ = Wide(*summary);
  }
  can_pause_ = Flag(state, "pause");
  can_resume_ = Flag(state, "resume");
  can_stop_ = Flag(state, "stop");
}

void DesktopIntegration::ShowMenu(POINT point) {
  HMENU menu = CreatePopupMenu();
  if (!menu) {
    Restore();
    return;
  }
  AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, summary_.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 1, L"&Abrir MediaFlow");
  AppendMenuW(menu, MF_STRING | (can_pause_ ? 0 : MF_GRAYED), 2, L"&Pausar fila");
  AppendMenuW(menu, MF_STRING | (can_resume_ ? 0 : MF_GRAYED), 3, L"&Continuar fila");
  AppendMenuW(menu, MF_STRING | (can_stop_ ? 0 : MF_GRAYED), 4, L"&Parar fila");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 5, L"&Sair do MediaFlow");
  if (point.x == -1 && point.y == -1) GetCursorPos(&point);
  SetForegroundWindow(window_);
  const auto command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY |
                                      TPM_RIGHTBUTTON, point.x, point.y, 0,
                                      window_, nullptr);
  DestroyMenu(menu);
  PostMessageW(window_, WM_NULL, 0, 0);
  auto icon = IconData(window_);
  if (command == 0) Shell_NotifyIconW(NIM_SETFOCUS, &icon);
  switch (command) {
    case 1: Restore(); break;
    case 2: if (can_pause_) Send("pause"); break;
    case 3: if (can_resume_) Send("resume"); break;
    case 4: if (can_stop_) Send("stop"); break;
    case 5: Restore(); Send("close"); break;
  }
}

void DesktopIntegration::ClipboardChanged() {
  if (!clipboard_) return;
  const DWORD sequence = GetClipboardSequenceNumber();
  if (sequence == clipboard_sequence_) return;
  clipboard_sequence_ = sequence;
  if (!IsClipboardFormatAvailable(CF_UNICODETEXT) ||
      !OpenClipboard(window_)) return;
  std::string text;
  const auto handle = GetClipboardData(CF_UNICODETEXT);
  if (handle) {
    const size_t units = GlobalSize(handle) / sizeof(wchar_t);
    if (units > 0 && units <= kClipboardLimit + 1) {
      const auto* data = static_cast<const wchar_t*>(GlobalLock(handle));
      if (data) {
        const auto* end = std::find(data, data + units, L'\0');
        if (end != data + units) text = Utf8FromUtf16(data);
        GlobalUnlock(handle);
      }
    }
  }
  CloseClipboard();
  if (!text.empty()) Send("clipboard", std::make_unique<Value>(text));
}

void DesktopIntegration::Send(const std::string& event,
                              std::unique_ptr<Value> argument) {
  channel_.InvokeMethod(event, std::move(argument));
}

std::optional<LRESULT> DesktopIntegration::HandleMessage(
    UINT message, WPARAM wparam, LPARAM lparam) {
  if (!enabled_) return std::nullopt;
  if (message == taskbar_created_ && taskbar_created_ != 0) {
    const bool restore_icon = icon_;
    RemoveIcon();
    if (restore_icon && !RegisterIcon() && hidden_) Restore();
    return 0;
  }
  switch (message) {
    case WM_CLIPBOARDUPDATE:
      if (clipboard_) SetTimer(window_, kClipboardTimer, 500, nullptr);
      return 0;
    case WM_TIMER:
      if (wparam == kClipboardTimer) {
        KillTimer(window_, kClipboardTimer);
        ClipboardChanged();
        return 0;
      }
      break;
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE) Send("focus");
      break;
    case WM_SYSCOMMAND:
      if ((wparam & 0xFFF0) == SC_MINIMIZE && minimize_ && Hide()) return 0;
      break;
    case WM_CLOSE:
      Restore();
      Send("close");
      return 0;
    case kClose:
      if (closing_) {
        closing_ = false;
        DestroyWindow(window_);
      }
      return 0;
    case kTray:
      switch (LOWORD(lparam)) {
        case WM_CONTEXTMENU: ShowMenu({GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)}); break;
        case NIN_SELECT:
        case NIN_KEYSELECT: Restore(); break;
        case NIN_BALLOONUSERCLICK: Restore(); Send("openDownloads"); break;
      }
      return 0;
  }
  return std::nullopt;
}
