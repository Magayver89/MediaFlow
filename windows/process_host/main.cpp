#include <windows.h>
#include <shellapi.h>

#include <cwchar>
#include <string>
#include <vector>

namespace {

class Handle {
 public:
  explicit Handle(HANDLE value = nullptr) : value_(value) {}
  ~Handle() {
    if (*this) CloseHandle(value_);
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  explicit operator bool() const {
    return value_ && value_ != INVALID_HANDLE_VALUE;
  }
  HANDLE get() const { return value_; }

 private:
  HANDLE value_;
};

class Attributes {
 public:
  Attributes() {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 2, 0, &size);
    if (size == 0) return;
    storage_.resize(size);
    auto* buffer = reinterpret_cast<PPROC_THREAD_ATTRIBUTE_LIST>(storage_.data());
    if (InitializeProcThreadAttributeList(buffer, 2, 0, &size)) list_ = buffer;
  }
  ~Attributes() {
    if (list_) DeleteProcThreadAttributeList(list_);
  }
  PPROC_THREAD_ATTRIBUTE_LIST get() const { return list_; }

 private:
  std::vector<unsigned char> storage_;
  PPROC_THREAD_ATTRIBUTE_LIST list_ = nullptr;
};

bool ReportLaunch(HANDLE pipe, bool started, DWORD error) {
  const BYTE header[] = {
      static_cast<BYTE>(started), static_cast<BYTE>(error),
      static_cast<BYTE>(error >> 8), static_cast<BYTE>(error >> 16),
      static_cast<BYTE>(error >> 24)};
  DWORD written = 0;
  return WriteFile(pipe, header, sizeof(header), &written, nullptr) &&
         written == sizeof(header);
}

// CreateProcessW requires a command-line buffer. Quote for the Windows argv
// convention, including backslashes immediately before a quote or the end.
void AppendArgument(std::wstring& command, const wchar_t* argument) {
  if (!command.empty()) command.push_back(L' ');
  command.push_back(L'"');
  size_t backslashes = 0;
  for (const wchar_t* cursor = argument; *cursor; ++cursor) {
    if (*cursor == L'\\') {
      ++backslashes;
      continue;
    }
    command.append(*cursor == L'"' ? 2 * backslashes + 1 : backslashes, L'\\');
    backslashes = 0;
    command.push_back(*cursor);
  }
  command.append(2 * backslashes, L'\\');
  command.push_back(L'"');
}

DWORD Run(int count, wchar_t** arguments) {
  const HANDLE stdout_pipe = GetStdHandle(STD_OUTPUT_HANDLE);
  const auto fail = [stdout_pipe](DWORD error) {
    ReportLaunch(stdout_pipe, false, error);
    return error;
  };
  if (count < 4) return fail(ERROR_INVALID_PARAMETER);
  wchar_t* pid_end = nullptr;
  const DWORD owner_pid = std::wcstoul(arguments[1], &pid_end, 10);
  if (!owner_pid || !pid_end || *pid_end) return fail(ERROR_INVALID_PARAMETER);
  const Handle owner(OpenProcess(SYNCHRONIZE, FALSE, owner_pid));
  if (!owner) return fail(GetLastError());
  const Handle job(CreateJobObjectW(nullptr, nullptr));
  if (!job) return fail(GetLastError());
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(job.get(), JobObjectExtendedLimitInformation,
                               &limits, sizeof(limits))) {
    return fail(GetLastError());
  }

  SECURITY_ATTRIBUTES inherit = {sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  const Handle stdin_null(CreateFileW(L"NUL", GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit, OPEN_EXISTING, 0, nullptr));
  if (!stdin_null) return fail(GetLastError());
  HANDLE out_copy = nullptr;
  if (!DuplicateHandle(GetCurrentProcess(), stdout_pipe, GetCurrentProcess(),
                       &out_copy, 0, TRUE, DUPLICATE_SAME_ACCESS)) {
    return fail(GetLastError());
  }
  const Handle stdout_child(out_copy);
  HANDLE err_copy = nullptr;
  if (!DuplicateHandle(GetCurrentProcess(), GetStdHandle(STD_ERROR_HANDLE),
                       GetCurrentProcess(), &err_copy, 0, TRUE, DUPLICATE_SAME_ACCESS)) {
    return fail(GetLastError());
  }
  const Handle stderr_child(err_copy);
  HANDLE pipes[] = {stdin_null.get(), stdout_child.get(), stderr_child.get()};
  HANDLE jobs[] = {job.get()};
  const Attributes attributes;
  // Assign the job atomically, even if our process is killed during launch.
  if (!attributes.get() ||
      !UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                 pipes, sizeof(pipes), nullptr, nullptr) ||
      !UpdateProcThreadAttribute(attributes.get(), 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                 jobs, sizeof(jobs), nullptr, nullptr)) {
    return fail(GetLastError());
  }

  STARTUPINFOEXW startup = {};
  startup.StartupInfo.cb = sizeof(startup);
  startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdInput = pipes[0];
  startup.StartupInfo.hStdOutput = pipes[1];
  startup.StartupInfo.hStdError = pipes[2];
  startup.lpAttributeList = attributes.get();
  std::wstring command;
  for (int index = 3; index < count; ++index) AppendArgument(command, arguments[index]);
  PROCESS_INFORMATION process = {};
  if (!CreateProcessW(arguments[3], command.data(), nullptr, nullptr, TRUE,
      EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED | CREATE_NO_WINDOW,
      nullptr, arguments[2], &startup.StartupInfo, &process)) {
    return fail(GetLastError());
  }
  const Handle engine(process.hProcess);
  const Handle thread(process.hThread);
  if (!ReportLaunch(stdout_pipe, true, 0)) return ERROR_BROKEN_PIPE;
  if (ResumeThread(thread.get()) == static_cast<DWORD>(-1)) return GetLastError();
  const HANDLE watched[] = {owner.get(), engine.get()};
  const DWORD reason = WaitForMultipleObjects(2, watched, FALSE, INFINITE);
  if (reason == WAIT_OBJECT_0) return ERROR_OPERATION_ABORTED;
  if (reason != WAIT_OBJECT_0 + 1) return GetLastError();
  DWORD code = ERROR_GEN_FAILURE;
  if (!GetExitCodeProcess(engine.get(), &code)) return GetLastError();
  return code;
}
}  // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  int count = 0;
  auto* arguments = CommandLineToArgvW(GetCommandLineW(), &count);
  if (!arguments) return ERROR_INVALID_PARAMETER;
  const DWORD code = Run(count, arguments);
  LocalFree(arguments);
  return static_cast<int>(code);
}
