#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstddef>
#include <cwchar>
#include <cwctype>
#include <string>

#include "crash_handler.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kWindowTitle[] = L"云析 YunX";
constexpr wchar_t kInstanceMutexName[] = L"Local\\YunX.SingleInstance";

// 安装版进程持有该互斥量直到退出，用来判断是否已有实例在跑。
HANDLE g_instance_mutex = nullptr;

/// 大小写无关的子串查找（Windows 路径与命令行参数都不区分大小写）。
bool ContainsInsensitive(const std::wstring& haystack,
                         const wchar_t* needle) {
  if (needle == nullptr) return false;
  const std::size_t needle_length = ::wcslen(needle);
  if (needle_length == 0 || haystack.size() < needle_length) return false;
  auto lower = [](wchar_t c) { return static_cast<wchar_t>(::towlower(c)); };
  for (std::size_t i = 0; i + needle_length <= haystack.size(); ++i) {
    bool matched = true;
    for (std::size_t j = 0; j < needle_length; ++j) {
      if (lower(haystack[i + j]) != lower(needle[j])) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

/// 已安装副本只允许单实例：两个进程同时读写同一个 Drift 数据库和同一批
/// 下载任务会互相踩状态。`flutter run` 用的 build 目录、带调试器、或显式传
/// `--multiple` 时不拦，避免开发时第二个进程直接退出让工具以为启动失败。
bool ShouldSkipSingleInstanceGuard(const wchar_t* command_line) {
  if (::IsDebuggerPresent()) return true;
  if (ContainsInsensitive(command_line ? command_line : L"", L"--multiple")) {
    return true;
  }
  wchar_t module_path[32768] = {};
  const DWORD length = ::GetModuleFileNameW(nullptr, module_path, 32768);
  return ContainsInsensitive(std::wstring(module_path, length),
                             L"\\build\\");
}

/// 把已存在的窗口带到前台（最小化时还原）。
void FocusExistingWindow() {
  HWND existing = ::FindWindowW(nullptr, kWindowTitle);
  if (existing == nullptr) return;
  if (::IsIconic(existing)) ::ShowWindow(existing, SW_RESTORE);
  ::SetForegroundWindow(existing);
}

/// 在创建后按窗口实际像素尺寸居中，避免高 DPI 下把逻辑坐标再缩放一次。
void CenterWindowOnWorkArea(HWND window) {
  if (window == nullptr) return;
  RECT rect{};
  if (!::GetWindowRect(window, &rect)) return;
  HMONITOR monitor = ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfo(monitor, &info)) return;

  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  const int work_width = info.rcWork.right - info.rcWork.left;
  const int work_height = info.rcWork.bottom - info.rcWork.top;
  const int x =
      info.rcWork.left + (work_width > width ? (work_width - width) / 2 : 0);
  const int y =
      info.rcWork.top + (work_height > height ? (work_height - height) / 2 : 0);
  ::SetWindowPos(window, nullptr, x, y, 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  InstallCrashHandler();

  if (!ShouldSkipSingleInstanceGuard(command_line)) {
    g_instance_mutex = ::CreateMutexW(nullptr, FALSE, kInstanceMutexName);
    if (g_instance_mutex != nullptr &&
        ::GetLastError() == ERROR_ALREADY_EXISTS) {
      FocusExistingWindow();
      ::CloseHandle(g_instance_mutex);
      g_instance_mutex = nullptr;
      return EXIT_SUCCESS;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 820);
  if (!window.Create(kWindowTitle, origin, size)) {
    return EXIT_FAILURE;
  }
  CenterWindowOnWorkArea(window.GetHandle());
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (g_instance_mutex != nullptr) {
    ::CloseHandle(g_instance_mutex);
    g_instance_mutex = nullptr;
  }
  return EXIT_SUCCESS;
}
