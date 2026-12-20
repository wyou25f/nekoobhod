/*
 * NekoBход Setup — native launcher (Win32, no CRT).
 *
 * Runs before .NET Framework is known to be available:
 *   1. Checks for .NET Framework 4.x in the registry.
 *   2. If it is missing (clean Windows 7 SP1), offers to download and install
 *      .NET Framework 4.8 (official Microsoft web installer), with progress.
 *   3. Extracts the embedded managed setup (setup-core.exe, RCDATA 101) to a
 *      temporary folder, runs it with the same arguments and propagates the
 *      exit code, then removes the temporary files.
 *
 * Built freestanding (see installer/build-setup.ps1) so it only imports
 * standard Windows 7+ system DLLs and never depends on the UCRT.
 */
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <shellapi.h>
#include <commctrl.h>
#include <objbase.h>
#include <urlmon.h>

#ifndef PBS_MARQUEE
#define PBS_MARQUEE 0x08
#endif
#ifndef PBM_SETMARQUEE
#define PBM_SETMARQUEE (WM_USER + 10)
#endif

#define ID_CORE_RESOURCE 101
#define WM_DOWNLOAD_DONE (WM_APP + 1)
#define DOTNET_URL L"https://go.microsoft.com/fwlink/?LinkId=2085155"
#define DOTNET_PAGE L"https://go.microsoft.com/fwlink/?LinkId=2085155"

/* ---------- minimal freestanding helpers ---------- */

void *memcpy(void *dst, const void *src, unsigned long long n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    while (n--) *d++ = *s++;
    return dst;
}

void *memset(void *dst, int c, unsigned long long n)
{
    unsigned char *d = (unsigned char *)dst;
    while (n--) *d++ = (unsigned char)c;
    return dst;
}

static unsigned int wlen(const wchar_t *s)
{
    unsigned int n = 0;
    while (s[n]) n++;
    return n;
}

static wchar_t *wcpy(wchar_t *d, const wchar_t *s)
{
    while ((*d = *s) != 0) { d++; s++; }
    return d;
}

static wchar_t *wappend(wchar_t *p, const wchar_t *s)
{
    while (*s) *p++ = *s++;
    *p = 0;
    return p;
}

static wchar_t *wappendc(wchar_t *p, wchar_t c)
{
    *p++ = c;
    *p = 0;
    return p;
}

static wchar_t *wappend_uint(wchar_t *p, unsigned int v)
{
    wchar_t buf[16];
    int i = 0;
    if (v == 0) buf[i++] = L'0';
    while (v > 0) { buf[i++] = (wchar_t)(L'0' + (v % 10)); v /= 10; }
    while (i > 0) *p++ = buf[--i];
    *p = 0;
    return p;
}

static int ascii_lower(wchar_t c)
{
    if (c >= L'A' && c <= L'Z') return (int)(c - L'A' + L'a');
    return (int)c;
}

static int weq_ci(const wchar_t *a, const wchar_t *b)
{
    while (*a && *b)
    {
        if (ascii_lower(*a) != ascii_lower(*b)) return 0;
        a++;
        b++;
    }
    return ascii_lower(*a) == ascii_lower(*b);
}

/* ---------- logging ---------- */

static void LogText(const wchar_t *text)
{
    wchar_t path[MAX_PATH + 32];
    DWORD n = GetTempPathW(MAX_PATH, path);
    if (n == 0 || n >= MAX_PATH) return;
    wchar_t *p = path + wlen(path);
    p = wappend(p, L"NekoBhod-Setup.log");
    (void)p;
    HANDLE h = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    char utf8[2048];
    int len = WideCharToMultiByte(CP_UTF8, 0, text, -1, utf8, sizeof(utf8), NULL, NULL);
    if (len > 1)
    {
        DWORD written = 0;
        SetFilePointer(h, 0, NULL, FILE_END);
        WriteFile(h, "[launcher] ", 11, &written, NULL);
        WriteFile(h, utf8, (DWORD)(len - 1), &written, NULL);
        WriteFile(h, "\r\n", 2, &written, NULL);
    }
    CloseHandle(h);
}

static void ShowError(const wchar_t *text, const wchar_t *title)
{
    MessageBoxW(NULL, text, title ? title : L"NekoBход Setup", MB_OK | MB_ICONERROR);
}

/* ---------- .NET Framework detection ---------- */

static int DotNet4Installed(void)
{
    HKEY h = NULL;
    const wchar_t *key = L"SOFTWARE\\Microsoft\\NET Framework Setup\\NDP\\v4\\Full";
    LONG r = RegOpenKeyExW(HKEY_LOCAL_MACHINE, key, 0, KEY_READ | KEY_WOW64_64KEY, &h);
    if (r != ERROR_SUCCESS)
        r = RegOpenKeyExW(HKEY_LOCAL_MACHINE, key, 0, KEY_READ, &h);
    if (r != ERROR_SUCCESS) return 0;

    DWORD type = 0, sz = sizeof(DWORD), release = 0, install = 0;
    int ok = 0;
    if (RegQueryValueExW(h, L"Release", NULL, &type, (LPBYTE)&release, &sz) == ERROR_SUCCESS &&
        type == REG_DWORD && release >= 378389)
        ok = 1;
    sz = sizeof(DWORD);
    type = 0;
    if (!ok && RegQueryValueExW(h, L"Install", NULL, &type, (LPBYTE)&install, &sz) == ERROR_SUCCESS &&
        type == REG_DWORD && install == 1)
        ok = 1;
    RegCloseKey(h);
    return ok;
}

/* ---------- download of the official .NET Framework 4.8 web installer ---------- */

typedef struct
{
    wchar_t url[512];
    wchar_t dst[MAX_PATH];
    HWND hwnd;
    HRESULT hr;
} DlCtx;

static DWORD WINAPI DownloadThread(LPVOID param)
{
    DlCtx *c = (DlCtx *)param;
    HRESULT hr = E_FAIL;
    if (SUCCEEDED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED)))
    {
        hr = URLDownloadToFileW(NULL, c->url, c->dst, 0, NULL);
        CoUninitialize();
    }
    c->hr = hr;
    PostMessageW(c->hwnd, WM_DOWNLOAD_DONE, 0, 0);
    return 0;
}

static LRESULT CALLBACK DownloadWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg)
    {
    case WM_CREATE:
    {
        CreateWindowExW(0, L"STATIC",
            L"Скачивание .NET Framework 4.8...\nПожалуйста, подождите.",
            WS_CHILD | WS_VISIBLE | SS_LEFT,
            22, 18, 400, 44, hwnd, (HMENU)1001, NULL, NULL);
        HWND pb = CreateWindowExW(0, PROGRESS_CLASSW, NULL,
            WS_CHILD | WS_VISIBLE | PBS_MARQUEE,
            22, 72, 400, 18, hwnd, (HMENU)1002, NULL, NULL);
        if (pb) SendMessageW(pb, PBM_SETMARQUEE, (WPARAM)TRUE, (LPARAM)30);
        return 0;
    }
    case WM_CLOSE:
        return 0; /* download cannot be cancelled safely */
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static int DownloadWithWindow(DlCtx *c)
{
    WNDCLASSEXW wc;
    memset(&wc, 0, sizeof(wc));
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = DownloadWndProc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.hIcon = LoadIconW(wc.hInstance, MAKEINTRESOURCEW(1));
    wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.lpszClassName = L"NekoBhodSetupDl";
    if (!RegisterClassExW(&wc)) return 0;

    int w = 464, h = 156;
    int x = (GetSystemMetrics(SM_CXSCREEN) - w) / 2;
    int y = (GetSystemMetrics(SM_CYSCREEN) - h) / 2;
    HWND hwnd = CreateWindowExW(WS_EX_DLGMODALFRAME, wc.lpszClassName,
        L"NekoBход Setup — .NET Framework 4.8",
        WS_POPUP | WS_CAPTION | WS_VISIBLE,
        x, y, w, h, NULL, NULL, wc.hInstance, NULL);
    if (!hwnd)
    {
        UnregisterClassW(wc.lpszClassName, wc.hInstance);
        return 0;
    }
    c->hwnd = hwnd;
    c->hr = E_FAIL;
    HANDLE th = CreateThread(NULL, 0, DownloadThread, c, 0, NULL);
    if (!th)
    {
        DestroyWindow(hwnd);
        UnregisterClassW(wc.lpszClassName, wc.hInstance);
        return 0;
    }

    MSG msg;
    while (GetMessageW(&msg, NULL, 0, 0) > 0)
    {
        if (msg.message == WM_DOWNLOAD_DONE) break;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    WaitForSingleObject(th, INFINITE);
    CloseHandle(th);
    DestroyWindow(hwnd);
    UnregisterClassW(wc.lpszClassName, wc.hInstance);
    return SUCCEEDED(c->hr);
}

static int DownloadDotNet(const wchar_t *dst, int silent)
{
    DeleteFileW(dst);
    int ok = 0;
    if (silent)
    {
        if (SUCCEEDED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED)))
        {
            ok = SUCCEEDED(URLDownloadToFileW(NULL, DOTNET_URL, dst, 0, NULL));
            CoUninitialize();
        }
    }
    else
    {
        DlCtx c;
        memset(&c, 0, sizeof(c));
        wcpy(c.url, DOTNET_URL);
        wcpy(c.dst, dst);
        ok = DownloadWithWindow(&c);
    }
    if (!ok)
    {
        DeleteFileW(dst);
        return 0;
    }
    WIN32_FILE_ATTRIBUTE_DATA fad;
    if (!GetFileAttributesExW(dst, GetFileExInfoStandard, &fad) || fad.nFileSizeLow < 500000)
    {
        DeleteFileW(dst);
        return 0;
    }
    return 1;
}

static int RunDotNetInstaller(const wchar_t *dst, int silent)
{
    SHELLEXECUTEINFOW sei;
    memset(&sei, 0, sizeof(sei));
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOCLOSEPROCESS;
    sei.lpVerb = L"runas";
    sei.lpFile = dst;
    sei.lpParameters = silent ? L"/q /norestart" : NULL;
    sei.nShow = SW_SHOWNORMAL;
    if (!ShellExecuteExW(&sei))
    {
        LogText(L"Запуск установщика .NET Framework не удался");
        return 0;
    }
    if (sei.hProcess)
    {
        WaitForSingleObject(sei.hProcess, INFINITE);
        DWORD ec = 0;
        GetExitCodeProcess(sei.hProcess, &ec);
        CloseHandle(sei.hProcess);
        if (ec != 0)
        {
            wchar_t buf[160];
            wchar_t *q = buf;
            q = wappend(q, L"Установщик .NET Framework завершился с кодом ");
            q = wappend_uint(q, (unsigned int)ec);
            (void)q;
            LogText(buf);
        }
    }
    return 1;
}

/* Returns 1 if .NET 4.x is available, 0 if the user declined, -1 on failure. */
static int EnsureDotNet(int silent)
{
    if (DotNet4Installed()) return 1;
    LogText(L".NET Framework 4.x не найден");

    wchar_t path[MAX_PATH + 32];
    DWORD n = GetTempPathW(MAX_PATH, path);
    if (n == 0 || n >= MAX_PATH) return -1;
    wchar_t *p = path + wlen(path);
    p = wappend(p, L"ndp48-web.exe");
    (void)p;

    if (!silent)
    {
        int r = MessageBoxW(NULL,
            L"Для работы NekoBход нужен .NET Framework 4.x, но в системе он не найден.\n\n"
            L"Скачать и установить .NET Framework 4.8 сейчас?\n"
            L"Потребуются интернет и права администратора.",
            L"NekoBход Setup", MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON1);
        if (r != IDYES)
        {
            LogText(L"Пользователь отказался от установки .NET Framework");
            return 0;
        }
    }

    if (!DownloadDotNet(path, silent))
    {
        LogText(L"Не удалось скачать .NET Framework 4.8");
        if (!silent)
        {
            MessageBoxW(NULL,
                L"Не удалось скачать .NET Framework 4.8. Проверьте подключение к интернету.\n\n"
                L"Сейчас откроется страница загрузки Microsoft — установите .NET Framework 4.8 "
                L"и снова запустите NekoBhod-Setup.exe.",
                L"NekoBход Setup", MB_OK | MB_ICONWARNING);
            ShellExecuteW(NULL, L"open", DOTNET_PAGE, NULL, NULL, SW_SHOWNORMAL);
        }
        return -1;
    }

    if (!silent)
    {
        MessageBoxW(NULL,
            L"Сейчас откроется установщик .NET Framework 4.8.\n"
            L"После его завершения установка NekoBход продолжится автоматически.",
            L"NekoBход Setup", MB_OK | MB_ICONINFORMATION);
    }

    int started = RunDotNetInstaller(path, silent);
    DeleteFileW(path);
    if (!started)
    {
        if (!silent)
            MessageBoxW(NULL,
                L"Установка .NET Framework 4.8 не запущена или отменена.\n\n"
                L"Установите .NET Framework 4.8 вручную и снова запустите NekoBhod-Setup.exe.",
                L"NekoBход Setup", MB_OK | MB_ICONERROR);
        return -1;
    }
    if (!DotNet4Installed())
    {
        LogText(L".NET Framework 4.8 не обнаружен после установки");
        if (!silent)
            MessageBoxW(NULL,
                L".NET Framework 4.8 не установлен (возможно, установка отменена или требуется перезагрузка).\n\n"
                L"Установите .NET Framework 4.8 и снова запустите NekoBhod-Setup.exe.",
                L"NekoBход Setup", MB_OK | MB_ICONERROR);
        return -1;
    }
    LogText(L".NET Framework 4.8 установлен");
    return 1;
}

/* ---------- embedded managed setup ---------- */

static int ExtractCore(const wchar_t *corePath)
{
    HRSRC hr = FindResourceW(NULL, MAKEINTRESOURCEW(ID_CORE_RESOURCE), RT_RCDATA);
    if (!hr) return 0;
    DWORD size = SizeofResource(NULL, hr);
    HGLOBAL hg = LoadResource(NULL, hr);
    if (!hg || size == 0) return 0;
    const unsigned char *data = (const unsigned char *)LockResource(hg);
    if (!data) return 0;

    HANDLE h = CreateFileW(corePath, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    DWORD off = 0;
    int ok = 1;
    while (off < size)
    {
        DWORD chunk = size - off;
        if (chunk > (1u << 20)) chunk = (1u << 20);
        DWORD written = 0;
        if (!WriteFile(h, data + off, chunk, &written, NULL) || written != chunk)
        {
            ok = 0;
            break;
        }
        off += written;
    }
    CloseHandle(h);
    if (!ok) DeleteFileW(corePath);
    return ok;
}

static wchar_t *AppendQuoted(wchar_t *p, const wchar_t *arg)
{
    int need = (*arg == 0);
    const wchar_t *s;
    for (s = arg; *s; s++)
    {
        if (*s == L' ' || *s == L'\t' || *s == L'"' || *s == L'\n' || *s == L'\v')
        {
            need = 1;
            break;
        }
    }
    if (need) *p++ = L'"';
    unsigned int bs = 0;
    for (s = arg; *s; s++)
    {
        if (*s == L'\\')
        {
            bs++;
        }
        else if (*s == L'"')
        {
            unsigned int k;
            for (k = 0; k < bs * 2 + 1; k++) *p++ = L'\\';
            bs = 0;
            *p++ = L'"';
        }
        else
        {
            unsigned int k;
            for (k = 0; k < bs; k++) *p++ = L'\\';
            bs = 0;
            *p++ = *s;
        }
    }
    if (need)
    {
        unsigned int k;
        for (k = 0; k < bs * 2; k++) *p++ = L'\\';
        *p++ = L'"';
    }
    else
    {
        unsigned int k;
        for (k = 0; k < bs; k++) *p++ = L'\\';
    }
    *p = 0;
    return p;
}

static int HasSilentFlag(int argc, wchar_t **argv)
{
    int i;
    for (i = 1; i < argc; i++)
    {
        if (weq_ci(argv[i], L"/s") || weq_ci(argv[i], L"-s") ||
            weq_ci(argv[i], L"/silent") || weq_ci(argv[i], L"--silent"))
            return 1;
    }
    return 0;
}

static int Run(void)
{
    HANDLE heap = GetProcessHeap();
    int argc = 0;
    wchar_t **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) return 1;
    int silent = HasSilentFlag(argc, argv);

    int r = EnsureDotNet(silent);
    if (r <= 0)
    {
        LocalFree(argv);
        return r == 0 ? 0 : 2;
    }

    wchar_t tmp[MAX_PATH + 16];
    DWORD n = GetTempPathW(MAX_PATH, tmp);
    if (n == 0 || n >= MAX_PATH)
    {
        LocalFree(argv);
        if (!silent) ShowError(L"Не удалось получить путь к временной папке.", NULL);
        return 1;
    }

    wchar_t dir[MAX_PATH + 96];
    wchar_t *p = dir;
    p = wappend(p, tmp);
    p = wappend(p, L"NekoBhodSetup-");
    p = wappend_uint(p, GetCurrentProcessId());
    (void)p;
    if (!CreateDirectoryW(dir, NULL))
    {
        if (GetLastError() != ERROR_ALREADY_EXISTS)
        {
            LocalFree(argv);
            if (!silent) ShowError(L"Не удалось создать временную папку для установщика.", NULL);
            return 1;
        }
    }

    wchar_t core[MAX_PATH + 128];
    p = wcpy(core, dir);
    p = wappend(p, L"\\setup-core.exe");
    (void)p;
    if (!ExtractCore(core))
    {
        RemoveDirectoryW(dir);
        LocalFree(argv);
        if (!silent) ShowError(L"В установщике повреждён встроенный модуль.", NULL);
        return 1;
    }

    unsigned int total = wlen(core) * 2 + 16;
    int i;
    for (i = 1; i < argc; i++) total += wlen(argv[i]) * 2 + 8;
    wchar_t *cmd = (wchar_t *)HeapAlloc(heap, 0, (SIZE_T)total * sizeof(wchar_t));
    if (!cmd)
    {
        DeleteFileW(core);
        RemoveDirectoryW(dir);
        LocalFree(argv);
        if (!silent) ShowError(L"Недостаточно памяти для запуска установщика.", NULL);
        return 1;
    }
    p = cmd;
    p = AppendQuoted(p, core);
    for (i = 1; i < argc; i++)
    {
        p = wappendc(p, L' ');
        p = AppendQuoted(p, argv[i]);
    }
    LocalFree(argv);

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    memset(&si, 0, sizeof(si));
    si.cb = sizeof(si);
    memset(&pi, 0, sizeof(pi));

    /* Tell the managed core where the real installer executable is, so it can
       copy itself as uninstall.exe and remove the right file on uninstall. */
    wchar_t selfPath[MAX_PATH + 8];
    DWORD selfLen = GetModuleFileNameW(NULL, selfPath, MAX_PATH);
    if (selfLen > 0 && selfLen < MAX_PATH)
        SetEnvironmentVariableW(L"NEKOBHOD_SETUP_EXE", selfPath);

    int exitCode = 1;
    if (CreateProcessW(core, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
    {
        WaitForSingleObject(pi.hProcess, INFINITE);
        DWORD ec = 1;
        if (GetExitCodeProcess(pi.hProcess, &ec)) exitCode = (int)ec;
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
    else
    {
        DWORD err = GetLastError();
        LogText(L"Не удалось запустить setup-core.exe");
        if (!silent)
        {
            wchar_t emsg[512];
            wchar_t *q = emsg;
            q = wappend(q, L"Не удалось запустить установщик NekoBход (код ");
            q = wappend_uint(q, (unsigned int)err);
            q = wappend(q, L").");
            (void)q;
            ShowError(emsg, NULL);
        }
    }

    HeapFree(heap, 0, cmd);
    DeleteFileW(core);
    RemoveDirectoryW(dir);
    return exitCode;
}

void WINAPI WinMainCRTStartup(void)
{
    ExitProcess((UINT)Run());
}
