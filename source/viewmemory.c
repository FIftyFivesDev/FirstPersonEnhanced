// ViewMemory.dll — VODKA native mod (VODKA\mods\ViewMemory.dll)
//
// Remembers VODKA's first-person view (F7) separately for "on foot" and
// each kind of vehicle (cars, bikes, boats, planes, helicopters) and restores it when you get in or out. A transient "throw"
// context exits first person before the player clicks, then lets the game-side
// script return to the remembered on-foot view after the throw. Runs inside the game
// process: loaded by VODKA's mods loader, gone when the game closes.
//
// Inputs (all found automatically):
//   <VODKA>\scripts\.data\viewmemory.json   on foot / in vehicle, written by viewmemory.luau
//   <dataDir>\<title>\settings.ini           first_person = on/off, first_person_key, written by VODKA
//   <bindings.ini>                           sights key (RS); first-person key if it is ever bound there
// Output:  one key press of the first-person key when the view changes, and one
//          press of the user's RS binding for an automatic-sights request; only
//          while the game window has focus. The keys bound to RS are published on a
//          small memory page inside the game process for viewmemory.luau.
//          It presses the same key when the player uses the change-camera key.
// Also:    four VISE menu switches: keeps the first-person camera still in planes and
//          helicopters (on by default), removes the game's camera-cut blink, adds first
//          person to the game's camera menu and shows the gun in the left hand in first person
//          (experimental, off by default). All redirect calls of the game in memory, nothing on disk.
//          A fifth (on by default) puts the saved third-person camera distance back after first person.
// Larp More Better (LMB, larp.exe) has the same F7 first person, but keeps the setting
// and the keys in <LMB>\lmb.toml. There this DLL sits in <LMB>\mods and the scripts in
// <LMB>\bin\scripts. Both can be installed: each copy only looks at its own program.
// Tequila (tequila.exe, classic and native) works like VODKA, with its own data folder and
// F7 (since 1.0.1 another key can be set). There the files go into its main folder, as with VODKA.
// Files:   <VODKA>\mods\ViewMemory.ini (remembered views), <VODKA>\mods\ViewMemory.log
//
// Build: zig cc -target x86_64-windows-gnu -shared -O2 -s -o ViewMemory.dll viewmemory.c viewmemory.rc -luser32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define VERSION "1.19"
#define POLL_MS 20
#define BINDINGS_POLL_MS 250
#define CONFIRM_MS 1500
#define MAXP 1024

static HMODULE g_self;
static wchar_t g_vodka[MAXP];      // folder containing vodka.exe
static wchar_t g_state[MAXP];      // scripts\.data\viewmemory.json
static wchar_t g_settings[MAXP];   // settings.ini
static wchar_t g_bindings[MAXP];   // bindings.ini (may be empty)
static wchar_t g_memfile[MAXP];    // mods\ViewMemory.ini
static wchar_t g_logfile[MAXP];    // mods\ViewMemory.log
static HANDLE g_log = INVALID_HANDLE_VALUE;
static BOOL g_lmb;                 // g_settings is LMB's lmb.toml
static BOOL g_test;                // VIEWMEMORY_TEST=1: offline test, no real key presses

// ---------------------------------------------------------------- logging
static void logf(const char *fmt, ...) {
    if (g_log == INVALID_HANDLE_VALUE) return;
    char buf[640];
    SYSTEMTIME st; GetLocalTime(&st);
    int n = snprintf(buf, sizeof buf, "%02d:%02d:%02d.%03d ", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds);
    va_list ap; va_start(ap, fmt);
    n += vsnprintf(buf + n, sizeof buf - n - 2, fmt, ap);
    va_end(ap);
    if (n > (int)sizeof buf - 3) n = sizeof buf - 3;
    buf[n++] = '\r'; buf[n++] = '\n';
    DWORD w; WriteFile(g_log, buf, (DWORD)n, &w, NULL);
}

// Paths as UTF-8: %ls drops the whole line on letters outside the C locale.
static void log_path(const char *label, const wchar_t *path) {
    char u[560] = "";
    WideCharToMultiByte(CP_UTF8, 0, path, -1, u, sizeof u, NULL, NULL);
    logf("%-8s %s", label, u[0] ? u : "(not found)");
}

// ---------------------------------------------------------------- files
// Reads a whole (small) file. Returns a NUL-terminated buffer (free_buf) or NULL.
static char *read_file(const wchar_t *path) {
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    DWORD size = GetFileSize(h, NULL);
    if (size == INVALID_FILE_SIZE || size > (1u << 20)) { CloseHandle(h); return NULL; }
    char *buf = (char *)HeapAlloc(GetProcessHeap(), 0, size + 1);
    DWORD got = 0;
    if (!buf || !ReadFile(h, buf, size, &got, NULL)) { CloseHandle(h); if (buf) HeapFree(GetProcessHeap(), 0, buf); return NULL; }
    CloseHandle(h);
    buf[got] = 0;
    return buf;
}
static void free_buf(char *b) { if (b) HeapFree(GetProcessHeap(), 0, b); }

static ULONGLONG mtime(const wchar_t *path) {
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (!path[0] || !GetFileAttributesExW(path, GetFileExInfoStandard, &a)) return 0;
    return ((ULONGLONG)a.ftLastWriteTime.dwHighDateTime << 32) | a.ftLastWriteTime.dwLowDateTime;
}
// LMB saves lmb.toml by replacing it, and Windows refuses that while anybody has the file
// open, whatever the sharing mode. So it is watched through the folder listing, which does
// not open it, and read once per change after it has been left alone for a moment.
#define QUIET_MS 120 // LMB saves 250 ms after a change: read well before its next one
static char *g_doc;        // lmb.toml as last read
static ULONGLONG g_doc_m;  // its time stamp
static ULONGLONG settings_mtime(void) {
    if (!g_lmb) return mtime(g_settings);
    static ULONGLONG seen, since;
    WIN32_FIND_DATAW f;
    HANDLE h = FindFirstFileW(g_settings, &f);
    if (h == INVALID_HANDLE_VALUE) return g_doc_m;
    FindClose(h);
    ULONGLONG m = ((ULONGLONG)f.ftLastWriteTime.dwHighDateTime << 32) | f.ftLastWriteTime.dwLowDateTime;
    ULONGLONG now = GetTickCount64();
    if (m != seen) { seen = m; since = now; }
    if (m != g_doc_m && (!g_doc || now - since >= QUIET_MS)) {
        char *doc = read_file(g_settings);
        if (doc) { free_buf(g_doc); g_doc = doc; g_doc_m = m; }
    }
    return g_doc_m;
}
// The settings file as text (free_buf), NULL = not readable.
static char *read_settings(void) {
    if (!g_lmb) return read_file(g_settings);
    if (!g_doc) settings_mtime();
    if (!g_doc) return NULL;
    size_t n = strlen(g_doc) + 1;
    char *copy = (char *)HeapAlloc(GetProcessHeap(), 0, n);
    if (copy) memcpy(copy, g_doc, n);
    return copy;
}
static BOOL exists(const wchar_t *path) { return GetFileAttributesW(path) != INVALID_FILE_ATTRIBUTES; }

static void join(wchar_t *out, const wchar_t *a, const wchar_t *b) {
    _snwprintf(out, MAXP, L"%ls\\%ls", a, b);
    out[MAXP - 1] = 0;
}
static void parent_dir(wchar_t *p) { wchar_t *s = wcsrchr(p, L'\\'); if (s) *s = 0; }

// Pulls a JSON string value for "key" out of a UTF-8 document (handles \\ and \" escapes).
static BOOL json_string(const char *doc, const char *key, wchar_t *out, int outcap) {
    char pat[64]; snprintf(pat, sizeof pat, "\"%s\"", key);
    const char *p = strstr(doc, pat);
    if (!p) return FALSE;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n' || *p == ':') p++;
    if (*p != '"') return FALSE;
    p++;
    char tmp[MAXP * 3]; int n = 0;
    while (*p && *p != '"' && n < (int)sizeof tmp - 1) {
        if (*p == '\\' && p[1]) { p++; tmp[n++] = (*p == 'n') ? '\n' : *p; p++; continue; }
        tmp[n++] = *p++;
    }
    tmp[n] = 0;
    return MultiByteToWideChar(CP_UTF8, 0, tmp, -1, out, outcap) > 0;
}

// Value of "key = value" (case-insensitive key, whole line), copied into out. Skips # comments.
static BOOL ini_value(const char *doc, const char *key, char *out, int outcap) {
    size_t kl = strlen(key);
    const char *line = doc;
    while (*line) {
        const char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p != '#' && *p != ';' && _strnicmp(p, key, kl) == 0) {
            const char *q = p + kl;
            while (*q == ' ' || *q == '\t') q++;
            if (*q == '=') {
                q++;
                while (*q == ' ' || *q == '\t') q++;
                int n = 0;
                while (*q && *q != '\r' && *q != '\n' && *q != '#' && n < outcap - 1) out[n++] = *q++;
                while (n > 0 && (out[n - 1] == ' ' || out[n - 1] == '\t')) n--;
                out[n] = 0;
                return TRUE;
            }
        }
        const char *nl = strchr(line, '\n');
        if (!nl) break;
        line = nl + 1;
    }
    return FALSE;
}

// Value of a key in one [section] of a TOML file, without quotes and comments.
static BOOL toml_value(const char *doc, const char *section, const char *key, char *out, int outcap) {
    char in[64] = "";
    for (const char *line = doc; line && *line; line = strchr(line, '\n'), line = line ? line + 1 : NULL) {
        const char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '[') {
            size_t n = strcspn(++p, "]\r\n");
            snprintf(in, sizeof in, "%.*s", (int)n, p);
            continue;
        }
        if (_stricmp(in, section) != 0) continue;
        BOOL quoted = *p == '"' || *p == '\'';
        if (quoted) p++;
        size_t kl = strlen(key);
        if (_strnicmp(p, key, kl) != 0) continue;
        p += kl;
        if (quoted) { if (*p != '"' && *p != '\'') continue; p++; }
        while (*p == ' ' || *p == '\t') p++;
        if (*p != '=') continue;
        p++;
        while (*p == ' ' || *p == '\t') p++;
        char q = *p == '"' || *p == '\'' ? *p++ : 0;
        int n = 0;
        while (*p && *p != '\r' && *p != '\n' && (q ? *p != q : *p != '#') && n < outcap - 1) out[n++] = *p++;
        while (!q && n > 0 && (out[n - 1] == ' ' || out[n - 1] == '\t')) n--;
        out[n] = 0;
        return TRUE;
    }
    return FALSE;
}

// ---------------------------------------------------------------- path discovery
// VODKA's data folder (settings.ini lives in <data>\<title id>\) can be in several
// places: the launcher passes it to vodka.exe as LARP_DATA_DIR; portable installs
// keep launcher-config.json / data\ beside vodka.exe; vodka.exe alone uses
// %LOCALAPPDATA%\larp\data. Candidates are tried in this order.
#define MAXDIRS 8
static wchar_t g_dirs[MAXDIRS][MAXP];
static int g_ndirs;

static void add_dir(const wchar_t *d) {
    if (!d || !d[0] || g_ndirs >= MAXDIRS) return;
    for (int i = 0; i < g_ndirs; i++) if (_wcsicmp(g_dirs[i], d) == 0) return;
    wcsncpy(g_dirs[g_ndirs], d, MAXP - 1); g_dirs[g_ndirs][MAXP - 1] = 0;
    size_t n = wcslen(g_dirs[g_ndirs]);
    while (n > 0 && (g_dirs[g_ndirs][n - 1] == L'\\' || g_dirs[g_ndirs][n - 1] == L'/')) g_dirs[g_ndirs][--n] = 0;
    for (wchar_t *c = g_dirs[g_ndirs]; *c; c++) if (*c == L'/') *c = L'\\';
    g_ndirs++;
}

// Reads dataDir (and bindings, if not known yet) from a launcher-config.json.
static void read_launcher_config(const wchar_t *cfg) {
    char *doc = read_file(cfg);
    if (!doc) return;
    wchar_t d[MAXP] = L"", b[MAXP] = L"";
    if (json_string(doc, "dataDir", d, MAXP)) add_dir(d);
    if (!g_bindings[0] && json_string(doc, "bindings", b, MAXP) && b[0] && exists(b)) wcscpy(g_bindings, b);
    free_buf(doc);
}

static BOOL host_is(const wchar_t *start) {
    wchar_t exe[MAXP]; GetModuleFileNameW(NULL, exe, MAXP);
    const wchar_t *name = wcsrchr(exe, L'\\');
    return _wcsnicmp(name ? name + 1 : exe, start, wcslen(start)) == 0;
}
// Is this larp.exe (LMB or another larp build) and not VODKA?
static BOOL larp_host(void) { return host_is(L"larp"); }
// Tequila: classic is tequila.exe, native is native\\tequila.exe.
static BOOL tequila_host(void) { return host_is(L"tequila"); }

// LMB's settings file: the one it was started with (--config or LARP_CONFIG), else
// lmb.toml in its main folder, one above bin\larp.exe.
static BOOL find_lmb(void) {
    if (!larp_host()) return FALSE;
    wchar_t c[MAXP] = L"";
    const wchar_t *p = wcsstr(GetCommandLineW(), L"--config");
    if (p) {
        p += 8;
        while (*p == L' ' || *p == L'=' || *p == L'"') p++; // --config "path", "--config" "path", --config=path
        BOOL quoted = p[-1] == L'"';
        int n = 0;
        while (*p && *p != L'"' && (quoted || *p != L' ') && n < MAXP - 1) c[n++] = *p++;
        c[n] = 0;
    }
    if (!mtime(c)) { c[0] = 0; GetEnvironmentVariableW(L"LARP_CONFIG", c, MAXP); }
    if (!mtime(c)) {
        wchar_t root[MAXP]; GetModuleFileNameW(NULL, root, MAXP); parent_dir(root); parent_dir(root);
        join(c, root, L"lmb.toml");
    }
    if (!mtime(c)) return FALSE;
    wcscpy(g_settings, c);
    g_bindings[0] = 0; // the keys are in lmb.toml, too
    return g_lmb = TRUE;
}

static void find_paths(void) {
    // VODKA folder = folder of the host exe (vodka.exe); fall back to parent of mods\.
    GetModuleFileNameW(NULL, g_vodka, MAXP); parent_dir(g_vodka);
    wchar_t probe[MAXP]; join(probe, g_vodka, L"scripts");
    wchar_t own[MAXP]; GetModuleFileNameW(g_self, own, MAXP); parent_dir(own); parent_dir(own);
    BOOL exe_has = exists(probe);
    join(probe, own, L"scripts");
    // Tequila 2.0 copies the mods' files into native\\ as well, beside its exe. VISE still runs
    // the scripts beside the mods folder this DLL was loaded from; the copy is never written to.
    if (!exe_has || (tequila_host() && exists(probe))) wcscpy(g_vodka, own);

    join(g_state, g_vodka, L"scripts\\.data\\viewmemory.json");
    wchar_t mods[MAXP]; GetModuleFileNameW(g_self, mods, MAXP); parent_dir(mods);
    join(g_memfile, mods, L"ViewMemory.ini");
    join(g_logfile, mods, L"ViewMemory.log");

    wchar_t v[MAXP] = L"", appdata[MAXP] = L"", local[MAXP] = L"", t[MAXP];
    // 1) what the launcher told this very process
    if (GetEnvironmentVariableW(L"LARP_DATA_DIR", v, MAXP) && v[0]) add_dir(v);
    v[0] = 0;
    if (GetEnvironmentVariableW(L"LARP_BINDINGS_INI", v, MAXP) && v[0] && exists(v)) wcscpy(g_bindings, v);
    else if (GetEnvironmentVariableW(L"LARP_MNK_BINDINGS", v, MAXP) && v[0] && exists(v)) wcscpy(g_bindings, v);
    BOOL larp = larp_host(), tequila = tequila_host(); // then VODKA's files, if it is installed as well, are not ours
    // 2) portable install: launcher-config.json beside vodka.exe
    join(t, g_vodka, L"launcher-config.json"); read_launcher_config(t);
    // 3) installed launcher config
    GetEnvironmentVariableW(L"APPDATA", appdata, MAXP);
    if (appdata[0] && tequila) { join(t, appdata, L"app.tequila.launcher\\launcher-config.json"); read_launcher_config(t); }
    else if (appdata[0] && !larp) { join(t, appdata, L"app.skuza.vodka\\launcher-config.json"); read_launcher_config(t); }
    // 4) default folders
    join(t, g_vodka, L"data"); add_dir(t);
    wchar_t up[MAXP]; wcscpy(up, g_vodka); parent_dir(up); // larp.exe is in <main folder>\\bin
    if (larp) { join(t, up, L"data"); add_dir(t); }
    GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAXP);
    if (local[0] && !tequila) { join(t, local, L"larp\\data"); add_dir(t); }
    if (appdata[0] && tequila) { join(t, appdata, L"app.tequila.launcher\\data"); add_dir(t); }
    else if (appdata[0] && !larp) { join(t, appdata, L"app.skuza.vodka\\data"); add_dir(t); }

    // bindings.ini fallback: beside vodka.exe
    if (!g_bindings[0] || !exists(g_bindings)) {
        wchar_t c[MAXP]; join(c, g_vodka, L"bindings.ini");
        if (larp && !exists(c)) join(c, up, L"bindings.ini");
        if (exists(c)) wcscpy(g_bindings, c); else g_bindings[0] = 0;
    }
}

// settings.ini: the first candidate folder that has one wins (newest title folder in it).
static BOOL find_settings(void) {
    for (int i = 0; i < g_ndirs; i++) {
        ULONGLONG best = 0; wchar_t found[MAXP] = L"", cand[MAXP], pattern[MAXP];
        join(cand, g_dirs[i], L"settings.ini");
        if (mtime(cand)) { best = mtime(cand); wcscpy(found, cand); }
        join(pattern, g_dirs[i], L"*");
        WIN32_FIND_DATAW fd;
        HANDLE f = FindFirstFileW(pattern, &fd);
        if (f != INVALID_HANDLE_VALUE) {
            do {
                if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) || fd.cFileName[0] == L'.') continue;
                wchar_t sub[MAXP]; join(sub, g_dirs[i], fd.cFileName); join(cand, sub, L"settings.ini");
                ULONGLONG t = mtime(cand);
                if (t > best) { best = t; wcscpy(found, cand); }
            } while (FindNextFileW(f, &fd));
            FindClose(f);
        }
        if (found[0]) { wcscpy(g_settings, found); return TRUE; }
    }
    return FALSE;
}

// ---------------------------------------------------------------- key detection
static WORD key_from_name(const char *k) {
    if (!k[0]) return 0;
    if (k[0] == '0' && (k[1] == 'x' || k[1] == 'X')) return (WORD)strtoul(k, NULL, 16);
    if ((k[0] == 'F' || k[0] == 'f') && k[1] >= '1' && k[1] <= '9') {
        int n = atoi(k + 1); if (n >= 1 && n <= 24) return (WORD)(VK_F1 + n - 1);
    }
    if (!k[1] && ((k[0] >= 'A' && k[0] <= 'Z') || (k[0] >= '0' && k[0] <= '9'))) return (WORD)k[0];
    if (!k[1] && k[0] >= 'a' && k[0] <= 'z') return (WORD)(k[0] - 32);
    if (_strnicmp(k, "Num", 3) == 0 && k[3] >= '0' && k[3] <= '9' && !k[4]) return (WORD)(VK_NUMPAD0 + k[3] - '0');
    static const struct { const char *n; WORD vk; } named[] = {
        {"Insert", VK_INSERT}, {"Delete", VK_DELETE}, {"Home", VK_HOME}, {"End", VK_END},
        {"PageUp", VK_PRIOR}, {"PageDown", VK_NEXT}, {"Tab", VK_TAB}, {"CapsLock", VK_CAPITAL},
        {"Shift", VK_SHIFT}, {"Ctrl", VK_CONTROL}, {"Alt", VK_MENU}, {"Space", VK_SPACE},
        {"Enter", VK_RETURN}, {"Backspace", VK_BACK}, {"Up", VK_UP}, {"Down", VK_DOWN},
        {"Left", VK_LEFT}, {"Right", VK_RIGHT}, {"Pause", VK_PAUSE}, {"ScrollLock", VK_SCROLL},
        // names only LMB uses
        {"Esc", VK_ESCAPE}, {"LShift", VK_LSHIFT}, {"RShift", VK_RSHIFT}, {"LCtrl", VK_LCONTROL}, {"RCtrl", VK_RCONTROL},
        {"LAlt", VK_LMENU}, {"RAlt", VK_RMENU}, {"NumMultiply", VK_MULTIPLY}, {"NumAdd", VK_ADD}, {"NumSubtract", VK_SUBTRACT},
        {"NumDecimal", VK_DECIMAL}, {"NumDivide", VK_DIVIDE}, {"Minus", VK_OEM_MINUS}, {"Equals", VK_OEM_PLUS},
        {"Comma", VK_OEM_COMMA}, {"Period", VK_OEM_PERIOD}, {"Slash", VK_OEM_2}, {"Semicolon", VK_OEM_1},
        {"LBracket", VK_OEM_4}, {"RBracket", VK_OEM_6}, {"Backslash", VK_OEM_5}, {"Grave", VK_OEM_3}, {"Quote", VK_OEM_7},
    };
    for (size_t i = 0; i < sizeof named / sizeof named[0]; i++) if (_stricmp(k, named[i].n) == 0) return named[i].vk;
    return 0; // not a keyboard key (mouse buttons: binding_from_name)
}

// vk = keyboard key (0 for a mouse button), down/up/data = mouse button,
// watch = virtual-key code of either, for viewmemory.luau.
typedef struct { WORD vk; DWORD down, up, data; BYTE watch; char name[32]; } Binding;
#define MAXKEYS 15
typedef struct { BYTE n, vk[MAXKEYS]; } KeyList;

static BOOL binding_from_name(const char *name, Binding *out) {
    ZeroMemory(out, sizeof *out);
    WORD vk = key_from_name(name);
    if (vk && vk < 256) { out->vk = vk; out->watch = (BYTE)vk; snprintf(out->name, sizeof out->name, "%s", name); return TRUE; }
    static const struct { const char *name; DWORD down, up, data; BYTE watch; } mouse[] = {
        {"Mouse1", MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, 0, VK_LBUTTON},
        {"Mouse2", MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, 0, VK_RBUTTON},
        {"Mouse3", MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, 0, VK_MBUTTON},
        {"Mouse4", MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, XBUTTON1, VK_XBUTTON1},
        {"Mouse5", MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, XBUTTON2, VK_XBUTTON2},
    };
    for (size_t i = 0; i < sizeof mouse / sizeof mouse[0]; i++) {
        if (_stricmp(name, mouse[i].name) == 0) {
            out->watch = mouse[i].watch;
            out->down = mouse[i].down; out->up = mouse[i].up; out->data = mouse[i].data;
            snprintf(out->name, sizeof out->name, "%s", name); return TRUE;
        }
    }
    return FALSE;
}

static BOOL usable(const Binding *b) { return b->vk || b->down; }
static BOOL same_binding(const Binding *a, const Binding *b) { return a->vk == b->vk && a->down == b->down && a->data == b->data; }

// "setting = key, key" from bindings.ini: the first key we can press. FALSE when
// the setting is absent. Present without such a key ("none", WheelUp): *out is
// not usable, and nothing must be pressed in its place. all (optional) gets every
// key of the setting.
static BOOL find_binding(const char *doc, const char *setting, Binding *out, KeyList *all) {
    char v[160];
    if (!ini_value(doc, setting, v, sizeof v)) return FALSE;
    ZeroMemory(out, sizeof *out);
    if (all) all->n = 0;
    for (char *tok = strtok(v, ", \t"); tok; tok = strtok(NULL, ", \t")) {
        Binding b;
        if (!binding_from_name(tok, &b)) continue;
        if (!usable(out)) *out = b;
        if (all && all->n < MAXKEYS) all->vk[all->n++] = b.watch;
    }
    return TRUE;
}

// Every key bindings.ini gives to the game, as a bit per virtual-key code.
static BYTE g_used[32];
static void collect_used(const char *doc) {
    static const char *options[] = {"Enabled", "Sensitivity", "NativeAim", "AimSensitivity", "InvertY", "MenuMouse", "Prompts",
        "KeyboardDriving", "VehicleAutoCenter", "NativeActions", "AircraftBumperYaw", "AutoPadLayout", "WheelWeaponSwitch", "SprintMode"};
    BYTE used[32] = {0};
    for (const char *line = doc; line && *line; line = strchr(line, '\n'), line = line ? line + 1 : NULL) {
        char l[200]; size_t n = strcspn(line, "\r\n#;");
        if (n >= sizeof l) n = sizeof l - 1;
        memcpy(l, line, n); l[n] = 0;
        char *v = strchr(l, '='), *name = strtok(l, " \t=");
        if (!v || !name || v < name) continue;
        BOOL option = FALSE;
        for (size_t i = 0; i < sizeof options / sizeof options[0]; i++) option |= _stricmp(name, options[i]) == 0;
        if (option) continue;
        for (char *tok = strtok(v + 1, ", \t"); tok; tok = strtok(NULL, ", \t")) {
            Binding b;
            if (binding_from_name(tok, &b)) used[b.watch >> 3] |= (BYTE)(1 << (b.watch & 7));
        }
    }
    memcpy(g_used, used, sizeof used);
}

// LMB's keys: its layouts, and what [controls.bindings] in lmb.toml changes in them.
// NULL = like Modern PC, its default.
static const struct { const char *name, *alias, *modern, *vodka, *classic; } g_lmb_keys[] = {
    {"move_up", "moveup", "W", NULL, NULL}, {"move_down", "movedown", "S", NULL, NULL},
    {"move_left", "moveleft", "A", NULL, NULL}, {"move_right", "moveright", "D", NULL, NULL},
    {"sprint", "a", "Shift", "Space", "Space"}, {"jump", "x", "Space", "E", "Mouse3,B"},
    {"reload", "b", "R", "Ctrl,Backspace", "Ctrl"}, {"enter_vehicle", "y", "F", NULL, "F,E"},
    {"interact", NULL, "E", "", ""}, {"weapon_wheel", "lb", "Tab", NULL, NULL}, {"cover", "rb", "Q", NULL, NULL},
    {"crouch", "ls", "Ctrl", "Shift", "Shift"}, {"look_behind", "rs", "C", NULL, NULL}, {"focus", NULL, "CapsLock", NULL, NULL},
    {"menu", "start", "Esc", NULL, NULL}, {"pause", NULL, "P", NULL, NULL}, {"view", "back", "V", "V,M", "V,M"},
    {"map", NULL, "M", "", ""}, {"confirm", NULL, "Enter", NULL, NULL}, {"cancel", NULL, "Backspace", NULL, NULL},
    {"dpad_up", "dpadup", "Up", "Up,T", "Up,T"}, {"dpad_down", "dpaddown", "Down", NULL, NULL},
    {"dpad_left", "dpadleft", "Left", NULL, NULL}, {"dpad_right", "dpadright", "Right", NULL, NULL},
    {"shoot_key", "rt", "X", NULL, NULL}, {"aim_key", "lt", "Z", NULL, NULL}, {"handbrake", NULL, "Space", NULL, NULL},
    {"right_stick_mouse", "rightstickmouse", "Alt", "", NULL}, {"partial_trigger", "half_trigger", "", "Alt", ""},
    {"walk", NULL, "", "G", "G"}, {"horn", NULL, "", "G", "G"}, {"radio_wheel", NULL, "", "Q", "Q"}, {"headlights", NULL, "", "H", "H"},
    {"melee", NULL, "", NULL, NULL}, {"left_stick_drag", NULL, "", "Mouse4", "Mouse4"}, {"right_stick_drag", NULL, "", "Mouse5", "Mouse5"},
};
static void lmb_bindings(const char *doc, Binding *rs, KeyList *rs_all) {
    char layout[32] = "", rev[16] = "";
    toml_value(doc, "controls", "preset", layout, sizeof layout);
    toml_value(doc, "controls", "bindings_rev", rev, sizeof rev);
    BOOL vodka = _stricmp(layout, "vodka") == 0, classic = _stricmp(layout, "classic") == 0;
    // Leftovers of an older LMB: it ignores them, too, while one of its own layouts is chosen.
    BOOL stale = layout[0] && _stricmp(layout, "custom") != 0 && atoi(rev) < 2;
    BYTE used[32] = {0};
    for (size_t i = 0; i < sizeof g_lmb_keys / sizeof g_lmb_keys[0]; i++) {
        const char *own = vodka ? g_lmb_keys[i].vodka : classic ? g_lmb_keys[i].classic : NULL;
        char v[160]; snprintf(v, sizeof v, "%s", own ? own : g_lmb_keys[i].modern);
        if (!stale && !toml_value(doc, "controls.bindings", g_lmb_keys[i].name, v, sizeof v) && g_lmb_keys[i].alias)
            toml_value(doc, "controls.bindings", g_lmb_keys[i].alias, v, sizeof v);
        BOOL sights = strcmp(g_lmb_keys[i].name, "look_behind") == 0;
        if (sights) { ZeroMemory(rs, sizeof *rs); rs_all->n = 0; }
        for (char *tok = strtok(v, ", \t"); tok; tok = strtok(NULL, ", \t")) {
            Binding b;
            if (!binding_from_name(tok, &b)) continue;
            used[b.watch >> 3] |= (BYTE)(1 << (b.watch & 7));
            if (!sights) continue;
            if (!usable(rs)) *rs = b;
            if (rs_all->n < MAXKEYS) rs_all->vk[rs_all->n++] = b.watch;
        }
    }
    static const BYTE fixed[] = {'1', '2', '3', '4', 'I', 'J', 'K', 'L', VK_F2, VK_F9, VK_F10};
    for (size_t i = 0; i < sizeof fixed; i++) used[fixed[i] >> 3] |= (BYTE)(1 << (fixed[i] & 7));
    memcpy(g_used, used, sizeof used);
}

// First-person key (VODKA has a fixed F7; used if it ever becomes bindable) and
// sights key (RS, default C). FALSE = bindings.ini is unreadable now, retry.
static BOOL read_bindings(Binding *fp_key, Binding *rs, KeyList *rs_all) {
    Binding f, r, b;
    KeyList all = {1, {'C'}};
    binding_from_name("F7", &f);
    binding_from_name("C", &r);
    if (g_lmb) {
        char *doc = read_settings();
        if (!doc) return FALSE;
        lmb_bindings(doc, &r, &all);
        free_buf(doc);
    } else if (g_bindings[0]) {
        char *doc = read_file(g_bindings);
        if (!doc) return FALSE;
        static const char *names[] = {"FirstPersonView", "FirstPerson", "FirstPersonToggle", "ToggleFirstPerson", "FirstPersonCamera", "CameraFirstPerson"};
        for (size_t i = 0; i < sizeof names / sizeof names[0]; i++)
            if (find_binding(doc, names[i], &b, NULL)) { if (usable(&b)) f = b; break; }
        if (find_binding(doc, "RS", &b, &all) || find_binding(doc, "look_behind", &b, &all)) r = b;
        collect_used(doc);
        free_buf(doc);
    }
    *fp_key = f; *rs = r; *rs_all = all;
    return TRUE;
}

// VODKA 0.9.1 can change or switch off its first-person key (settings.ini).
// Tequila has the same setting since 1.0.1. Before, F7 was fixed there, and settings imported from
// VODKA could still name another key, so look whether this Tequila knows the setting.
static BOOL tequila_has_key(void) {
    static int known = -1;
    if (known >= 0) return known;
    const BYTE *m = (const BYTE *)GetModuleHandleW(L"tequila_native.dll");
    if (!m) m = (const BYTE *)GetModuleHandleW(NULL); // classic
    static const char name[] = "LARP_FIRST_PERSON_KEY";
    const int n = sizeof name - 1;
    const IMAGE_NT_HEADERS64 *nt = (const IMAGE_NT_HEADERS64 *)(m + ((const IMAGE_DOS_HEADER *)m)->e_lfanew);
    const IMAGE_SECTION_HEADER *s = IMAGE_FIRST_SECTION(nt);
    known = 0;
    for (int k = 0; k < nt->FileHeader.NumberOfSections && !known; k++, s++) {
        if (memcmp(s->Name, ".rdata", 7) != 0 || s->Misc.VirtualSize < 64) continue;
        const BYTE *p = m + s->VirtualAddress, *end = p + s->Misc.VirtualSize - n;
        while (p < end && (p = memchr(p, 'L', end - p)) != NULL) {
            if (memcmp(p, name, n) == 0) { known = 1; break; }
            p++;
        }
    }
    return known;
}
static void vodka_fp_key(Binding *key) {
    if (g_lmb || (tequila_host() && !tequila_has_key())) return;
    char *doc = read_settings(), v[32];
    if (!doc) return;
    if (ini_value(doc, "first_person_key", v, sizeof v)) {
        Binding b;
        if (binding_from_name(v, &b)) *key = b;
        else if (_stricmp(v, "off") == 0 || _stricmp(v, "none") == 0) ZeroMemory(key, sizeof *key);
    }
    free_buf(doc);
}
static const char *fp_key_name(const Binding *key) { return usable(key) ? key->name : "off in VODKA's settings, views cannot be switched"; }

// Hands the RS keys to viewmemory.luau, which cannot read bindings.ini but can
// read memory (vise.memory.read): one page at a fixed address, "VMKEYS01", the
// number of keys, then their virtual-key codes (up to 15); then the first-person
// key (0xFF = switched off), 1, and at 32 the keys the game uses, one bit each.
// Without it the script uses C, F7 and VODKA's default layout.
// 26-30 are for switching without a key in Tequila's native version, see there: 26 = 0 not
// possible, 1 possible, 2 in use; 27 = 1 while the view has to leave first person; 28 counts
// the switches; 29 = 1 when the last one goes into first person; 30 = Tequila's own FOV.
// 31 is for VISF, see there.
// 64-72: what this DLL does with the views, see publish_views.
#define SHARED_ADDR ((LPVOID)(ULONG_PTR)0x564D4B000000ULL)
static volatile BYTE *g_page;
static void publish_keys(const KeyList *k, const Binding *fp_key) {
    static BOOL tried;
    if (!tried) {
        tried = TRUE;
        g_page = (volatile BYTE *)VirtualAlloc(SHARED_ADDR, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
        if (!g_page) logf("could not share the sights keys (error %lu): viewmemory.luau uses C", GetLastError());
    }
    if (!g_page) return;
    g_page[8] = 0; // no keys while the list changes
    for (int i = 0; i < k->n; i++) g_page[9 + i] = k->vk[i];
    g_page[8] = k->n;
    g_page[24] = usable(fp_key) ? fp_key->watch : 0xFF;
    for (int i = 0; i < 32; i++) g_page[32 + i] = g_used[i];
    g_page[25] = g_bindings[0] != 0 || g_lmb;
    for (int i = 0; i < 8; i++) g_page[i] = (BYTE)"VMKEYS01"[i];
}

static ULONGLONG json_u64(const char *doc, const char *key) {
    char needle[64]; snprintf(needle, sizeof needle, "\"%s\"", key);
    const char *p = strstr(doc, needle); if (!p) return 0;
    p = strchr(p + strlen(needle), ':'); if (!p) return 0; p++;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p < '0' || *p > '9') return 0;
    return _strtoui64(p, NULL, 10);
}

// ---------------------------------------------------------------- state
// "vehicle" = cars and everything else that is not one of the kinds below it.
enum { CTX_NONE = 0, CTX_FOOT, CTX_VEHICLE, CTX_BIKE, CTX_BOAT, CTX_PLANE, CTX_HELI, CTX_THROW, CTX_COUNT };
static const char *const CTX_NAMES[CTX_COUNT] = {"none", "foot", "vehicle", "bike", "boat", "plane", "heli", "throw"};
static const char *ctx_name(int c) { return CTX_NAMES[c]; }
static BOOL ctx_remembered(int c) { return c >= CTX_FOOT && c <= CTX_HELI; }

static int mem_view[CTX_COUNT] = {[CTX_FOOT] = 1}; // remembered first-person; "throw" stays 0 = third person

static void load_memory(void) {
    char *doc = read_file(g_memfile);
    if (!doc) return;
    char v[16];
    for (int c = CTX_FOOT; c <= CTX_HELI; c++) {
        if (ini_value(doc, CTX_NAMES[c], v, sizeof v)) mem_view[c] = _stricmp(v, "on") == 0;
        else if (c > CTX_VEHICLE) mem_view[c] = mem_view[CTX_VEHICLE]; // file from before 1.13
    }
    free_buf(doc);
}
static void save_memory(void) {
    char buf[256];
    int n = snprintf(buf, sizeof buf, "# ViewMemory: remembered first-person view (on/off). Delete to reset.\r\n");
    for (int c = CTX_FOOT; c <= CTX_HELI; c++)
        n += snprintf(buf + n, sizeof buf - (size_t)n, "%s = %s\r\n", CTX_NAMES[c], mem_view[c] ? "on" : "off");
    wchar_t tmp[MAXP]; _snwprintf(tmp, MAXP, L"%ls.tmp", g_memfile); tmp[MAXP - 1] = 0;
    HANDLE h = CreateFileW(tmp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    DWORD w; WriteFile(h, buf, (DWORD)n, &w, NULL); CloseHandle(h);
    MoveFileExW(tmp, g_memfile, MOVEFILE_REPLACE_EXISTING);
}

// The script goes black for a view change before it asks for it. It has to know whether one
// will come: it used to go by its own memory of the views, and where that differed from ours
// the screen stayed black for over a second for nothing. 64 = 1 once this is valid, 65 = first
// person is on, 66 = we can press the key, 67-72 = the remembered views, foot to heli.
static void publish_views(int fp, BOOL able) {
    if (!g_page) return;
    g_page[65] = fp == 1;
    g_page[66] = able && fp >= 0;
    for (int c = CTX_FOOT; c <= CTX_HELI; c++) g_page[66 + c] = mem_view[c] != 0;
    MemoryBarrier();
    g_page[64] = 1;
}

static int read_state(ULONGLONG *sight, ULONGLONG *toggle) { // -1 = unreadable (retry)
    char *doc = read_file(g_state);
    if (!doc) return -1;
    // The value must be a complete quoted string: a file caught half-written
    // ({"state":{"ctx": ...) is unreadable (retry), never a context.
    int c = -1;
    const char *p = strstr(doc, "\"ctx\"");
    const char *q = p ? strchr(p + 5, '"') : NULL;              // opening quote of the value
    const char *e = q ? strchr(q + 1, '"') : NULL;              // closing quote
    if (q && e) {
        size_t n = (size_t)(e - q - 1);
        c = CTX_NONE;
        for (int i = CTX_FOOT; i < CTX_COUNT; i++)
            if (strlen(CTX_NAMES[i]) == n && strncmp(q + 1, CTX_NAMES[i], n) == 0) c = i;
    }
    if (c >= 0) { *sight = json_u64(doc, "sight"); *toggle = json_u64(doc, "view_toggle"); }
    free_buf(doc);
    return c;
}

static BOOL g_fp_key_seen; // settings.ini has had a first_person line this session

static int read_fp(void) { // -1 = unreadable
    char *doc = read_settings();
    if (!doc) return -1;
    char v[16];
    int r;
    // LMB replaces the file in one go, so a missing line is not a half-written file.
    if (g_lmb) r = toml_value(doc, "controls", "first_person", v, sizeof v) && (_stricmp(v, "true") == 0 || _stricmp(v, "on") == 0 || strcmp(v, "1") == 0);
    else if (ini_value(doc, "first_person", v, sizeof v)) { r = _stricmp(v, "on") == 0; g_fp_key_seen = TRUE; }
    // Absent: a fresh VODKA has not written it yet (= off). Once it has been
    // there, a missing line means the file was caught mid-write: retry.
    else r = g_fp_key_seen ? -1 : 0;
    free_buf(doc);
    return r;
}

static BOOL game_focused(void) {
    if (g_test) return TRUE;
    DWORD pid = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &pid);
    return pid == GetCurrentProcessId();
}

static void press(const Binding *b) {
    if (g_test) { logf("press %s (test, not sent)", b->name); return; }
    INPUT in; ZeroMemory(&in, sizeof in);
    if (b->vk) {
        in.type = INPUT_KEYBOARD; in.ki.wVk = b->vk;
        in.ki.wScan = (WORD)MapVirtualKeyW(b->vk, MAPVK_VK_TO_VSC);
    } else {
        in.type = INPUT_MOUSE; in.mi.dwFlags = b->down; in.mi.mouseData = b->data;
    }
    SendInput(1, &in, sizeof in);
    Sleep(90);
    if (b->vk) in.ki.dwFlags = KEYEVENTF_KEYUP; else in.mi.dwFlags = b->up;
    SendInput(1, &in, sizeof in);
}

// ---------------------------------------------------------------- camera-cut blink (experimental)
// The game plays a short "blink" post effect (0xB3BB5C45) when the phone comes out
// and on some other camera cuts. Through VODKA its first frames are solid black,
// and a script only sees it once it is drawn. Many places start it, in practice
// mostly ones that take the effect from game data (seen live: +0x420F421, +0x420F4AB,
// +0x4238A7D), so it is stopped where they all meet: the play function
// 0xB2CB00 first looks the effect up by hash and quietly returns if there is none.
// While the option is on, that one call goes through a filter that finds nothing
// for the blink and passes everything else on. Switching is one aligned 8-byte
// store that only changes the call's target, so it is safe while the game runs.
// Only with exactly the expected code (build 1.0.2.1).
#define IMG_TIMESTAMP 0x6AF783D4u
#define IMG_SIZE      0x0B06D000u
#define IMG_SIZE_NATIVE 0x0B073000u // Tequila's native tequila.exe: the same code, two small sections more
#define PLAY_RVA   0x00B2CB00u
#define LOOKUP_RVA 0x002B5650u
#define CALL_AT    33 // e8 rel32: call lookup
static const BYTE g_play[] = {
    0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x56,0x57,0x55,0x53,0x48,0x83,0xEC,0x78,
    0xC5,0xF8,0x29,0x74,0x24,0x60,0xC5,0xF8,0x28,0xF3,0x44,0x89,0xC5,0x89,0xD3,0x89,0xCF,
    0xE8,0x2A,0x8B,0x78,0xFF, 0x48,0x85,0xC0, 0x0F,0x84,0xA7,0x02,0x00,0x00
};
// ecx = effect hash. Everything but the blink goes on to the game's lookup.
static const BYTE g_filter[] = {
    0x81,0xF9,0x45,0x5C,0xBB,0xB3,           // cmp ecx, 0xB3BB5C45
    0x74,0x06,                               // je  skip
    0xFF,0x25,0xF2,0x0F,0x00,0x00,           // jmp [data.lookup]
    0x48,0x8B,0x84,0x24,0xC0,0x00,0x00,0x00, // skip: mov rax, [rsp+0C0h] (who asked for the blink)
    0x48,0x89,0x05,0xEB,0x0F,0x00,0x00,      // mov [data.caller], rax
    0xF0,0xFF,0x05,0xEC,0x0F,0x00,0x00,      // lock inc dword [data.count]
    0x31,0xC0,0xC3                           // xor eax, eax; ret
};
typedef struct { BYTE *lookup, *caller; LONG count; } FilterData; // one page behind the filter
static BOOL readable(const MEMORY_BASIC_INFORMATION *mi) {
    return mi->State == MEM_COMMIT && !(mi->Protect & (PAGE_GUARD | PAGE_NOACCESS)) &&
           (mi->Protect & (PAGE_READONLY | PAGE_READWRITE | PAGE_WRITECOPY | PAGE_EXECUTE_READ |
                           PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY));
}

// Copies memory that another thread may unmap at any moment. A plain read after
// VirtualQuery crashes then (seen in Tequila's native engine), this only fails.
static BOOL peek(const void *at, void *to, SIZE_T n) {
    SIZE_T got = 0;
    return ReadProcessMemory(GetCurrentProcess(), at, to, n, &got) && got == n;
}

static BYTE *volatile g_img; // the game image, once code_worker has found it

// The game image, by its PE header (VODKA maps it itself, it is not a module).
static BYTE *find_image(void) {
    MEMORY_BASIC_INFORMATION mi;
    IMAGE_DOS_HEADER dos;
    IMAGE_NT_HEADERS64 nt;
    for (BYTE *p = (BYTE *)0x10000; VirtualQuery(p, &mi, sizeof mi); p = (BYTE *)mi.BaseAddress + mi.RegionSize) {
        BYTE *base = (BYTE *)mi.BaseAddress;
        if (base != (BYTE *)mi.AllocationBase || !readable(&mi) || !peek(base, &dos, sizeof dos) || dos.e_magic != IMAGE_DOS_SIGNATURE) continue;
        LONG at = dos.e_lfanew;
        if (at <= 0 || (SIZE_T)at + sizeof nt > mi.RegionSize || !peek(base + at, &nt, sizeof nt)) continue;
        if (nt.Signature == IMAGE_NT_SIGNATURE && nt.FileHeader.TimeDateStamp == IMG_TIMESTAMP &&
            (nt.OptionalHeader.SizeOfImage == IMG_SIZE || nt.OptionalHeader.SizeOfImage == IMG_SIZE_NATIVE)) return base;
    }
    return NULL;
}

// A code page and a data page (+0x1000) within reach of a rel32 call from the image.
// Kept once made, because a game thread may be inside it at any time. NULL = no memory there.
static BYTE *near_page(BYTE *img) {
    for (SIZE_T d = 0x10000; d < 0x70000000; d += 0x10000) {
        BYTE *at[2] = {img - d, img + IMG_SIZE + d};
        for (int i = 0; i < 2; i++) {
            MEMORY_BASIC_INFORMATION mi;
            if (!VirtualQuery(at[i], &mi, sizeof mi) || mi.State != MEM_FREE) continue;
            BYTE *page = (BYTE *)VirtualAlloc((LPVOID)((ULONG_PTR)at[i] & ~(ULONG_PTR)0xFFFF), 0x2000, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
            if (page) return page;
        }
    }
    return NULL;
}

// Makes the finished code page executable. FALSE = the page is gone.
static BOOL seal_page(BYTE *page) {
    DWORD old;
    if (!VirtualProtect(page, 0x1000, PAGE_EXECUTE_READ, &old)) { VirtualFree(page, 0, MEM_RELEASE); return FALSE; }
    FlushInstructionCache(GetCurrentProcess(), page, 0x1000);
    return TRUE;
}

static BYTE *make_filter(BYTE *img) {
    BYTE *page = near_page(img);
    if (!page) return NULL;
    memcpy(page, g_filter, sizeof g_filter);
    ((FilterData *)(page + 0x1000))->lookup = img + LOOKUP_RVA;
    return seal_page(page) ? page : NULL;
}

// Replaces 4 bytes of game code that lie inside one aligned 8-byte cell with a
// single store, so a thread running there sees the old or the new code, never a mix.
static BOOL patch4(BYTE *at, LONG value) {
    LONGLONG *cell = (LONGLONG *)((ULONG_PTR)at & ~(ULONG_PTR)7);
    LONGLONG was = *(volatile LONGLONG *)cell, now = was;
    memcpy((BYTE *)&now + ((ULONG_PTR)at & 7), &value, 4);
    DWORD old, tmp;
    if (!VirtualProtect(cell, 8, PAGE_EXECUTE_READWRITE, &old)) return FALSE;
    BOOL ok = InterlockedCompareExchange64(cell, now, was) == was;
    DWORD e = GetLastError();
    VirtualProtect(cell, 8, old, &tmp);
    FlushInstructionCache(GetCurrentProcess(), cell, 8);
    SetLastError(e);
    return ok;
}

// "e8 rel32" at call: where it goes, and sending it elsewhere.
static BYTE *call_goes(const BYTE *call) { LONG rel; memcpy(&rel, call + 1, 4); return (BYTE *)call + 5 + rel; }
static BOOL send_call(BYTE *call, const BYTE *to) { return patch4(call + 1, (LONG)(to - (call + 5))); }

// 0 = the blink plays, 1 = filtered out, -1 = not the expected code
static int blink_state(BYTE *img, const BYTE *filter) {
    const BYTE *w = img + PLAY_RVA;
    MEMORY_BASIC_INFORMATION mi;
    if (!VirtualQuery(w, &mi, sizeof mi) || !readable(&mi) ||
        w + sizeof g_play > (BYTE *)mi.BaseAddress + mi.RegionSize) return -1;
    if (memcmp(w, g_play, CALL_AT + 1) || memcmp(w + CALL_AT + 5, g_play + CALL_AT + 5, sizeof g_play - CALL_AT - 5)) return -1;
    const BYTE *to = call_goes(w + CALL_AT);
    return to == img + LOOKUP_RVA ? 0 : filter && to == filter ? 1 : -1;
}

// ---------------------------------------------------------------- first person in the game's camera menu (experimental)
// The camera menu (hold D-pad down) has a first-person entry the game never shows:
// its camera update reacts to the entry (prompt 0x5596A781), but only registers
// the other two, and the entry reports itself as disabled. While the option is on
//   1. the second "register prompt" call also registers this entry,
//   2. the entry reports itself as available,
//   3. when it is chosen, the game's own switch is held back and counted; the
//      worker then presses VODKA's first-person key, so view memory, fades and
//      VODKA's FOV work as with the key.
// Three single aligned stores, only with exactly the expected code (1.0.2.1).
// Thanks to @reqlay and NativeFirstPerson (0xAuro) for finding the hidden entry.
#define REG_CALL   0x0422426Fu // call register prompt(manager, id, context)
#define REG_FN     0x00417E80u
#define FIRED_CALL 0x042242F0u // call was prompt chosen(count, list, id); ebp = first-person entry chosen
#define FIRED_FN   0x0014C9A0u
#define ALLOW_IMM  0x036CA408u // mov eax, <why the entry is disabled>
#define NOT_ALLOWED 0x198
#define ALLOWED     1
static const BYTE g_reg_stub[] = {
    0x48,0x83,0xEC,0x38,                     // sub rsp, 38h
    0x48,0x89,0x4C,0x24,0x28,                // mov [rsp+28h], rcx
    0x89,0x54,0x24,0x20,                     // mov [rsp+20h], edx
    0x4C,0x89,0x44,0x24,0x30,                // mov [rsp+30h], r8
    0xBA,0x81,0xA7,0x96,0x55,                // mov edx, 5596A781h
    0xFF,0x15,0xE3,0x0F,0x00,0x00,           // call [data.reg]
    0x48,0x8B,0x4C,0x24,0x28,                // mov rcx, [rsp+28h]
    0x8B,0x54,0x24,0x20,                     // mov edx, [rsp+20h]
    0x4C,0x8B,0x44,0x24,0x30,                // mov r8, [rsp+30h]
    0x48,0x83,0xC4,0x38,                     // add rsp, 38h
    0xFF,0x25,0xCB,0x0F,0x00,0x00            // jmp [data.reg]
};
#define FIRED_STUB 0x80
static const BYTE g_fired_stub[] = {
    0x40,0x84,0xED,                          // test bpl, bpl
    0x74,0x09,                               // jz   on
    0xF0,0xFF,0x05,0x84,0x0F,0x00,0x00,      // lock inc dword [data.chosen]
    0x31,0xED,                               // xor  ebp, ebp
    0xFF,0x25,0x74,0x0F,0x00,0x00            // on: jmp [data.fired]
};
#define UNWIND_AT 0x100
static const BYTE g_unwind[] = {0x01,0x04,0x01,0x00, 0x04,0x62,0x00,0x00}; // sub rsp,38h at offset 4
typedef struct { BYTE *reg, *fired; volatile LONG chosen; } SlotData;
static volatile LONG *volatile g_slot_chosen; // counts choices, read by the worker

static BYTE *make_slot(BYTE *img) {
    BYTE *page = near_page(img);
    if (!page) return NULL;
    memcpy(page, g_reg_stub, sizeof g_reg_stub);
    memcpy(page + FIRED_STUB, g_fired_stub, sizeof g_fired_stub);
    memcpy(page + UNWIND_AT, g_unwind, sizeof g_unwind);
    RUNTIME_FUNCTION *rf = (RUNTIME_FUNCTION *)(page + UNWIND_AT + 0x10);
    rf->BeginAddress = 0; rf->EndAddress = sizeof g_reg_stub; rf->UnwindData = UNWIND_AT;
    SlotData *d = (SlotData *)(page + 0x1000);
    d->reg = img + REG_FN; d->fired = img + FIRED_FN;
    if (!seal_page(page)) return NULL;
    RtlAddFunctionTable(rf, 1, (DWORD64)(ULONG_PTR)page);
    g_slot_chosen = &d->chosen;
    return page;
}

static BOOL hash_code(BYTE *img, DWORD from, DWORD to, DWORD *h) {
    MEMORY_BASIC_INFORMATION mi;
    if (!VirtualQuery(img + from, &mi, sizeof mi) || !readable(&mi) ||
        img + to > (BYTE *)mi.BaseAddress + mi.RegionSize) return FALSE;
    for (DWORD i = from; i < to; i++) *h = (*h ^ img[i]) * 0x01000193u; // FNV-1a
    return TRUE;
}

// 0 = as shipped, 1 = entry shown, 2 = half way, -1 = not the expected code
static int slot_state(BYTE *img, const BYTE *page) {
    DWORD v = 0x811C9DC5u, a = v, f = v;
    if (!hash_code(img, 0x4224239, REG_CALL + 1, &v) || !hash_code(img, REG_CALL + 5, FIRED_CALL + 1, &v) ||
        !hash_code(img, FIRED_CALL + 5, 0x4224352, &v) || v != 0x81AC5051u) return -1;
    if (!hash_code(img, 0x36CA3C0, ALLOW_IMM, &a) || !hash_code(img, ALLOW_IMM + 4, 0x36CA416, &a) || a != 0xCD326123u) return -1;
    if (!hash_code(img, FIRED_FN, 0x14C9CE, &f) || f != 0xFB6ACDEFu) return -1;
    const BYTE *reg = call_goes(img + REG_CALL), *fired = call_goes(img + FIRED_CALL);
    LONG allow; memcpy(&allow, img + ALLOW_IMM, 4);
    int on = 0;
    if (page && reg == page) on++; else if (reg != img + REG_FN) return -1;
    if (page && fired == page + FIRED_STUB) on++; else if (fired != img + FIRED_FN) return -1;
    if (allow == ALLOWED) on++; else if (allow != NOT_ALLOWED) return -1;
    return on == 0 ? 0 : on == 3 ? 1 : 2;
}

// The entry appears last and goes first, so it is never shown without its handler.
static BOOL set_slot(BYTE *img, BYTE *page, BOOL on) {
    if (on) return send_call(img + FIRED_CALL, page + FIRED_STUB) && patch4(img + ALLOW_IMM, ALLOWED) && send_call(img + REG_CALL, page);
    return send_call(img + REG_CALL, img + REG_FN) && patch4(img + ALLOW_IMM, NOT_ALLOWED) && send_call(img + FIRED_CALL, img + FIRED_FN);
}

// ---------------------------------------------------------------- steady view in aircraft (on by default)
// In planes and helicopters the game shakes its cockpit camera all the time, some centimetres up,
// down and sideways (its natives say it does not). The camera itself sits still in the aircraft:
// the shake only goes into a second copy of its position and direction, the one that is drawn.
// A camera of our own would be steady, too, but then the game draws the pilot's head and changes
// the sound (tried). So the game's own camera stays, and the drawn copy gets the values without
// the shake, just before the game finishes it. Zoom, looking around and the sound stay as they are.
#define CAM_VTABLE 0x65B5F10   // the vehicle camera's functions
#define CAM_FINISH 0xABDFD0    // number 26: finishes the drawn copy
#define CAM_SLOT   (CAM_VTABLE + 26 * 8)
#define CAM_FRAME  0x20        // right, forward, up, position (x, y, z and the 32 m cell)
#define CAM_DRAWN  0xD0        // the copy with the shake
#define AIR_MAX    0.5f        // further apart than this it is no shake
typedef ULONG_PTR (*CamFinish)(BYTE *cam, void *a, void *b, void *c);
static CamFinish g_cam_finish;
static volatile LONG g_ctx;                  // the script's context, for the game's camera thread
static DWORD *volatile g_view;               // the game's view mode, 2 = first person
static volatile LONG g_air_frames, g_air_mm; // for the log: frames held still, largest shake taken out

// How far the drawn copy is off, in metres; -1 = not numbers.
static float shaken_by(const BYTE *cam) {
    float p[3], q[3]; short cp[2], cq[2];
    memcpy(p, cam + CAM_FRAME + 0x30, 12); memcpy(cp, cam + CAM_FRAME + 0x3C, 4);
    memcpy(q, cam + CAM_DRAWN + 0x30, 12); memcpy(cq, cam + CAM_DRAWN + 0x3C, 4);
    float x = q[0] - p[0] + 32.0f * (cq[0] - cp[0]), y = q[1] - p[1] + 32.0f * (cq[1] - cp[1]), z = q[2] - p[2];
    float d = x * x + y * y + z * z;
    if (!(d < 1e12f)) return -1;
    return __builtin_sqrtf(d);
}

static void steady(BYTE *cam) {
    LONG ctx = g_ctx;
    DWORD *view = g_view;
    if (!view || *view != 2 || (ctx != CTX_PLANE && ctx != CTX_HELI)) return;
    float d = shaken_by(cam);
    if (d < 0 || d > AIR_MAX) return;
    memcpy(cam + CAM_DRAWN, cam + CAM_FRAME, 0x40);
    if ((LONG)(d * 1000) > g_air_mm) g_air_mm = (LONG)(d * 1000);
    g_air_frames++;
}

static ULONG_PTR cam_finish(BYTE *cam, void *a, void *b, void *c) {
    steady(cam);
    return g_cam_finish(cam, a, b, c);
}

// 0 = the game's own, 1 = through ours, -1 = not the expected code
static int air_state(BYTE *img) {
    DWORD h = 0x811C9DC5u;
    BYTE *fn;
    if (!hash_code(img, CAM_FINISH, CAM_FINISH + 0x3D, &h) || h != 0x20e9c807u) return -1;
    if (!peek(img + CAM_SLOT, &fn, 8)) return -1;
    return fn == img + CAM_FINISH ? 0 : fn == (BYTE *)cam_finish ? 1 : -1;
}

static BOOL set_air(BYTE *img, BOOL on) {
    LONGLONG *slot = (LONGLONG *)(img + CAM_SLOT);
    LONGLONG ours = (LONGLONG)(ULONG_PTR)cam_finish, theirs = (LONGLONG)(ULONG_PTR)(img + CAM_FINISH);
    g_cam_finish = (CamFinish)(void *)(img + CAM_FINISH); // before anything can call us
    DWORD old, tmp;
    if (!VirtualProtect(slot, 8, PAGE_READWRITE, &old)) return FALSE;
    BOOL ok = InterlockedCompareExchange64(slot, on ? ours : theirs, on ? theirs : ours) == (on ? theirs : ours);
    VirtualProtect(slot, 8, old, &tmp);
    return ok;
}
#ifdef AIR_DIAG // test build only: who calls the camera's steps, and is the shake in there yet?
typedef struct { ULONG_PTR (*fn)(BYTE *, void *, void *, void *); void *caller; float before, after; LONG n; } Step;
static Step g_step[40];
#define STEP(i) static ULONG_PTR step_##i(BYTE *cam, void *a, void *b, void *c) { \
    Step *s = &g_step[i]; s->caller = __builtin_return_address(0); float d = shaken_by(cam); if (d > s->before) s->before = d; \
    ULONG_PTR r = s->fn(cam, a, b, c); d = shaken_by(cam); if (d > s->after) s->after = d; s->n++; return r; }
STEP(24) STEP(25) STEP(30) STEP(31)
static void diag(BYTE *img) {
    static const int k[] = {24, 25, 30, 31};
    void *f[] = {(void *)step_24, (void *)step_25, (void *)step_30, (void *)step_31};
    static BOOL in;
    for (int i = 0; i < 4; i++) {
        BYTE **slot = (BYTE **)(img + CAM_VTABLE + k[i] * 8); DWORD old;
        if (!in) { memcpy(&g_step[k[i]].fn, slot, 8); VirtualProtect(slot, 8, PAGE_READWRITE, &old); InterlockedExchange64((LONGLONG *)slot, (LONGLONG)(ULONG_PTR)f[i]); VirtualProtect(slot, 8, old, &old); }
        Step *s = &g_step[k[i]];
        if (in && s->n) logf("diag step %d: %ld calls from +0x%llX, shake before %.0f after %.0f mm", k[i], s->n, (unsigned long long)((BYTE *)s->caller - img), s->before * 1000, s->after * 1000);
        s->n = 0; s->before = s->after = 0;
    }
    in = TRUE;
}
#endif

// ---------------------------------------------------------------- the gun in the left hand (experimental)
// In first person the game does not draw the weapons in the player's carry places 7 to 10, so that a
// long gun on the back is not in the picture. A gun held in the left hand still belongs to such a
// place and vanishes with them. While the option is on, the game's "is it in one of those places?"
// (asked once per gun and frame, only for the first-person character) goes through ours: a gun that
// hangs on a bone of the left hand is drawn, everything else gets the game's own answer.
// One aligned store, only with exactly the expected code (1.0.2.1).
#define GUN_CALL   0x35ABD4Au  // call gun hidden(gun); rdi = its entity, r15 = the character
#define GUN_FN     0x35ACBB0u
#define BONE_FN    0x000746E0u // find bone(skeleton, name hash, &index)
#define ATTACH_FN  0x50ED6C0u  // attachment(entity number)
#define SKEL_FN    0x4E258A0u  // skeleton(entity)
#define LEFT_HAND  0xA49BBD43u // SKEL_L_Hand
static const BYTE g_gun_stub[] = {
    0x48,0x89,0xFA,                 // mov rdx, rdi
    0x4D,0x89,0xF8,                 // mov r8, r15
    0xFF,0x25,0xF4,0x0F,0x00,0x00,  // jmp [page+0x1000]
};
static ULONG_PTR (*g_gun_hidden)(BYTE *gun);
static BYTE *(*g_find_bone)(BYTE *skeleton, DWORD name, int *index); // al = found
static BYTE *(*g_attachment)(DWORD number);
static BYTE *(*g_skeleton)(BYTE *entity);
static volatile LONG g_left_guns; // for the log: how often a gun was shown

static BOOL in_left_hand(BYTE *entity, BYTE *ped) {
    if (!entity || !ped) return FALSE;
    BYTE *at = g_attachment(*(DWORD *)(entity + 0x9C));
    if (!at || *(BYTE **)(at + 0x10) != ped) return FALSE;
    int bone = *(short *)(at + 0x148), left = -1;
    BYTE *skeleton = g_skeleton(ped);
    if (bone < 0 || !skeleton || *(int *)(skeleton + 0x14) < 1) return FALSE;
    if (!((ULONG_PTR)g_find_bone(skeleton, LEFT_HAND, &left) & 0xFF) || left <= 0) return FALSE;
    BYTE *data = *(BYTE **)(skeleton + 0x18);
    const short *parent = data ? *(const short **)(data + 0x40) : NULL;
    int bones = data ? *(WORD *)(data + 0x6C) : 0;
    for (int i = 0; parent && bone >= left && bone < bones && i < 64; i++) { // a child's number is always higher
        if (bone == left) return TRUE;
        bone = parent[bone];
    }
    return FALSE;
}

static ULONG_PTR gun_hidden(BYTE *gun, BYTE *entity, BYTE *ped) {
    ULONG_PTR hidden = g_gun_hidden(gun);
    if (!(hidden & 0xFF) || !in_left_hand(entity, ped)) return hidden;
    InterlockedIncrement(&g_left_guns);
    return 0;
}

static BYTE *make_gun(BYTE *img) {
    BYTE *page = near_page(img);
    if (!page) return NULL;
    void *ours = (void *)gun_hidden;
    g_gun_hidden = (ULONG_PTR (*)(BYTE *))(void *)(img + GUN_FN);
    g_find_bone = (BYTE *(*)(BYTE *, DWORD, int *))(void *)(img + BONE_FN);
    g_attachment = (BYTE *(*)(DWORD))(void *)(img + ATTACH_FN);
    g_skeleton = (BYTE *(*)(BYTE *))(void *)(img + SKEL_FN);
    memcpy(page, g_gun_stub, sizeof g_gun_stub);
    memcpy(page + 0x1000, &ours, 8);
    return seal_page(page) ? page : NULL;
}

// 0 = hidden as shipped, 1 = through ours, -1 = not the expected code
static int gun_state(BYTE *img, const BYTE *page) {
    DWORD v = 0x811C9DC5u, f = v;
    if (!hash_code(img, 0x35ABCF4, GUN_CALL + 1, &v) || !hash_code(img, GUN_CALL + 5, 0x35ABD65, &v) || v != 0xE950D82Bu) return -1;
    if (!hash_code(img, GUN_FN, 0x35ACC46, &f) || !hash_code(img, BONE_FN, 0x7477E, &f) ||
        !hash_code(img, ATTACH_FN, 0x50ED725, &f) || !hash_code(img, SKEL_FN, 0x4E258E1, &f) || f != 0xD08B1374u) return -1;
    const BYTE *to = call_goes(img + GUN_CALL);
    return to == img + GUN_FN ? 0 : page && to == page ? 1 : -1;
}

// ---------------------------------------------------------------- the options
// A menu switch, saved by viewmemory.luau. Never saved yet = *on stays.
// FALSE = the file is there but unreadable now, retry.
static void option_in(const char *doc, const char *name, BOOL *on) {
    char key[48]; snprintf(key, sizeof key, "\"%s\"", name);
    const char *p = strstr(doc, key);
    if (p && (p = strchr(p, ':')) != NULL) {
        p++;
        while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
        if (strncmp(p, "false", 5) == 0) *on = FALSE;
        else if (strncmp(p, "true", 4) == 0) *on = TRUE;
    }
}
static BOOL read_option(const char *name, BOOL *on) {
    char *doc = read_file(g_state);
    if (!doc) return !exists(g_state);
    option_in(doc, name, on);
    free_buf(doc);
    return TRUE;
}

static volatile LONG g_keep_distance = 1;  // the menu switch, as in viewmemory.luau
static DWORD WINAPI distance_worker(LPVOID unused);
static BYTE *view_mode(void);
static DWORD WINAPI code_worker(LPVOID unused) {
    (void)unused;
    BYTE *img = NULL;
    for (int t = 0; t < 2400 && !(img = find_image()); t++) Sleep(500); // up to 20 min (pipeline builds)
    g_img = img;
    if (!img) { logf("camera-cut blink / camera menu: game build 1.0.2.1 not found, nothing changed"); return 0; }
    for (int t = g_test ? 590 : 0; t < 600 && (blink_state(img, NULL) < 0 || slot_state(img, NULL) < 0); t++) Sleep(100); // code still loading
    HANDLE dist = CreateThread(NULL, 0, distance_worker, NULL, 0, NULL);
    if (dist) CloseHandle(dist);
    BOOL blink_ok = blink_state(img, NULL) >= 0, slot_ok = slot_state(img, NULL) >= 0, air_ok = air_state(img) >= 0, gun_ok = gun_state(img, NULL) >= 0;
    if (!blink_ok) logf("camera-cut blink: unexpected code (changed by another mod?), left alone");
    if (!slot_ok) logf("camera menu: unexpected code (another first-person mod?), left alone");
    if (!air_ok) logf("steady view in aircraft: unexpected code (changed by another mod?), left alone");
    if (!gun_ok) logf("gun in the left hand: unexpected code (changed by another mod?), left alone");
    if (!blink_ok && !slot_ok && !air_ok && !gun_ok) return 0;

    BOOL skip = FALSE, slot = FALSE, air = TRUE, gun = TRUE, loaded = FALSE; // the defaults, as in viewmemory.luau
    BYTE *filter = NULL, *page = NULL, *gun_page = NULL;
    int gun_writes = 0;
    LONG gun_seen = 0;
    ULONGLONG st_m = 0;
    LONG seen = 0;
    int air_writes = 0;
    LONG air_seen = 0;
    int writes = 0, slot_writes = 0; // since the last menu change; stops a tug-of-war with another mod
    for (;; Sleep(250)) {
        ULONGLONG m = mtime(g_state);
        if (!loaded || m != st_m) {
            BOOL before = skip, slot_before = slot, air_before = air, gun_before = gun;
            if (read_option("no_cut_blink", &skip) && read_option("camera_menu_slot", &slot) && read_option("steady_air_view", &air) && read_option("left_hand_gun", &gun)) { st_m = m; loaded = TRUE; }
            BOOL keep = TRUE;
            if (loaded && read_option("keep_distance", &keep)) InterlockedExchange(&g_keep_distance, keep);
            if (air != air_before) air_writes = 0;
            if (gun != gun_before) gun_writes = 0;
            if (skip != before) writes = 0;
            if (slot != slot_before) slot_writes = 0;
        }
        if (blink_ok && loaded && writes < 20 && blink_state(img, filter) == !skip) {
            writes++;
            if (skip && !filter && !(filter = make_filter(img))) {
                logf("camera-cut blink: no memory near the game code, not removed");
                writes = 20;
            } else if (send_call(img + PLAY_RVA + CALL_AT, skip ? filter : img + LOOKUP_RVA)) {
                logf("camera-cut blink: %s", skip ? "removed" : "back to normal");
            } else {
                logf("camera-cut blink: could not change the code (error %lu)", GetLastError());
            }
        }
        int st = slot_ok && loaded && slot_writes < 20 ? slot_state(img, page) : -1;
        if (st >= 0 && st != slot) {
            slot_writes++;
            if (slot && !page && !(page = make_slot(img))) {
                logf("camera menu: no memory near the game code, first person not added");
                slot_writes = 20;
            } else if (set_slot(img, page, slot)) {
                logf("camera menu: first person %s", slot ? "added" : "removed again");
            } else {
                logf("camera menu: could not change the code (error %lu)", GetLastError());
            }
        }
        if (air_ok && loaded && air_writes < 20 && air_state(img) == !air) {
            air_writes++;
            if (set_air(img, air)) logf("steady view in aircraft: %s", air ? "on" : "off");
            else logf("steady view in aircraft: could not change it (error %lu)", GetLastError());
        }
        if (gun_ok && loaded && gun_writes < 20 && gun_state(img, gun_page) == !gun) {
            gun_writes++;
            if (gun && !gun_page && !(gun_page = make_gun(img))) {
                logf("gun in the left hand: no memory near the game code, not changed");
                gun_writes = 20;
            } else if (send_call(img + GUN_CALL, gun ? gun_page : img + GUN_FN)) {
                logf("gun in the left hand: %s in first person", gun ? "shown" : "hidden again, as the game does it,");
            } else {
                logf("gun in the left hand: could not change the code (error %lu)", GetLastError());
            }
        }
        if (g_left_guns != gun_seen) { // one line each time a gun appears
            static ULONGLONG last;
            ULONGLONG now = GetTickCount64();
            if (now - last > 3000) logf("gun in the left hand: the game wanted to hide it, drawn");
            last = now;
            gun_seen = g_left_guns;
        }
#ifdef AIR_DIAG
        { static int turn; if (air_ok && loaded && ++turn % 16 == 0) diag(img); }
#endif
        if (air) {
            g_view = (DWORD *)view_mode();
            LONG n = g_air_frames;
            if (n == air_seen && n) { // out of the aircraft or of first person
                logf("steady view in aircraft: %ld frames, up to %ld mm of shake taken out", n, g_air_mm);
                g_air_frames = g_air_mm = 0; n = 0;
            }
            air_seen = n;
        }
        if (filter) { // tells a blink we missed from a flash that is something else
            volatile FilterData *d = (volatile FilterData *)(filter + 0x1000);
            LONG n = d->count;
            if (n != seen && seen < 1000) logf("blink skipped, %ld so far (last from game code +0x%llX)", n, (unsigned long long)(d->caller - img));
            seen = n;
        }
    }
    return 0;
}

// ---------------------------------------------------------------- Tequila native: no key
// Tequila's native version writes "First person" / "Third person" on the screen at every F7
// and has no switch for that. Its setting is one byte in tequila_native.dll, read every frame
// when the camera is chosen, and the first-person FOV a float next to it. With the menu option
// on, the DLL sets the byte itself instead of pressing F7. Both are found through the code
// that reads them, which must be there exactly once; otherwise it stays with F7.
static volatile BYTE *g_tq_on;    // Tequila's first person: 0 / 1
static volatile LONG *g_tq_fov;   // its FOV from side to side (a float, 0 = the game's own)
static BOOL g_direct;             // the menu option, and the byte has been found

static BOOL writable(const volatile void *at) { // plain data only
    MEMORY_BASIC_INFORMATION mi;
    return VirtualQuery((const void *)at, &mi, sizeof mi) && mi.State == MEM_COMMIT && (mi.Protect == PAGE_READWRITE || mi.Protect == PAGE_WRITECOPY);
}
static const BYTE *rip(const BYTE *disp) { int d; memcpy(&d, disp, 4); return disp + 4 + d; }
static BOOL fov_ok(float v) { return v == 0 || (v >= 50 && v <= 130); }

static BOOL find_tequila_values(void) {
    const BYTE *m = (const BYTE *)GetModuleHandleW(L"tequila_native.dll");
    if (!m) return FALSE;
    const IMAGE_NT_HEADERS64 *nt = (const IMAGE_NT_HEADERS64 *)(m + ((const IMAGE_DOS_HEADER *)m)->e_lfanew);
    const IMAGE_SECTION_HEADER *s = IMAGE_FIRST_SECTION(nt);
    const BYTE *on = NULL, *fov = NULL, *fov_on = NULL;
    int ons = 0, fovs = 0;
    for (int k = 0; k < nt->FileHeader.NumberOfSections; k++, s++) {
        if (!(s->Characteristics & IMAGE_SCN_MEM_EXECUTE) || s->Misc.VirtualSize < 64) continue;
        const BYTE *p = m + s->VirtualAddress, *end = p + s->Misc.VirtualSize - 32;
        for (; p < end; p++) {
            // movzx r8d, [on]; test r8b, r8b; je; cmp edx, 2; je
            // since 0.8: ...; je; mov r8b, 1; xchg [held], r8b
            if (p[0] == 0x44 && !memcmp(p, "\x44\x0F\xB6\x05", 4) && !memcmp(p + 8, "\x45\x84\xC0\x74", 4) &&
                (!memcmp(p + 13, "\x83\xFA\x02\x74", 4) || !memcmp(p + 13, "\x41\xB0\x01\x44\x86\x05", 6))) { on = rip(p + 4); ons++; }
            // mov eax, [fov]; mov [rbp+x], eax; test eax, 7FFFFFFFh; je; movzx eax, [on]; test al, al
            if (p[0] == 0x8B && p[1] == 0x05 && p[6] == 0x89 && p[7] == 0x45 && !memcmp(p + 9, "\xA9\xFF\xFF\xFF\x7F\x0F\x84", 7) &&
                !memcmp(p + 20, "\x0F\xB6\x05", 3) && p[27] == 0x84 && p[28] == 0xC0) { fov = rip(p + 2); fov_on = rip(p + 23); fovs++; }
        }
    }
    if (ons != 1 || !writable(on) || *on > 1) return FALSE;
    g_tq_on = (volatile BYTE *)on;
    if (fovs == 1 && fov_on == on && !((ULONG_PTR)fov & 3) && writable(fov)) {
        float v; memcpy(&v, fov, 4);
        if (fov_ok(v)) g_tq_fov = (volatile LONG *)fov;
    }
    return TRUE;
}

// A part of the game's state, looked up like its own accessor at img + rva does.
static BYTE *game_part(DWORD rva, DWORD start, DWORD want) {
    BYTE *img = g_img, c[27], group[0x110], tag, *table;
    if (!img || !peek(img + rva, c, sizeof c) || c[22] != 0xB9 || memcmp(c + 23, &start, 4) != 0) return NULL;
    BYTE *at = img + rva;
    int d[3]; memcpy(&d[0], c + 5, 4); memcpy(&d[1], c + 11, 4); memcpy(&d[2], c + 18, 4);
    DWORD n;
    if (!peek(at + 9 + d[0], &tag, 1) || !peek(at + 15 + d[1], &n, 4) || !peek(at + 22 + d[2], &table, 8) || !n || (n & (n - 1))) return NULL;
    for (DWORD k = 0; k < n && k < 4096; k++) {
        if (!peek(table + (SIZE_T)((start + k) & (n - 1)) * 0x110, group, sizeof group)) return NULL;
        for (int e = 0; e < 16; e++) {
            DWORD id; memcpy(&id, group + 0x10 + e * 16, 4);
            if (group[e] != tag || id != want) continue;
            BYTE *part; memcpy(&part, group + 0x18 + e * 16, 8);
            return part;
        }
    }
    return NULL;
}
// The game's own view mode (2 = first person).
static BYTE *view_mode(void) {
    BYTE *view = game_part(0x5073C40, 0x572BD4, 0x2B95EA5E);
    return view ? view + 0x98 : NULL;
}

// ---------------------------------------------------------------- third-person camera distance
// The game saves the distance (2 = normal, 3 = far) per situation at view +0xBC.. and puts it
// back in the one frame in which the player sits down or gets out, but not in first person
// (+0xD47A57). Getting in in first person and then going to third person misses that frame and
// the camera stays close. So put it back once first person has ended, by the value the game
// itself would set (+0x5710FC0): the chosen distance at +0xAC, one lower than the saved one.
static BOOL distance_known(void) { // the code these offsets were read from
    static const struct { DWORD rva; int n; const char *is; } part[] = {
        {0xD47A57, 7, "\x83\xB9\x98\x00\x00\x00\x02"}, {0xD47B49, 7, "\x48\x8B\x90\xC8\x00\x00\x00"},
        {0xD47B5F, 7, "\x83\xB9\x2C\x01\x00\x00\x01"}, {0xD47B68, 7, "\x83\xB9\x88\x00\x00\x00\x00"},
        {0xD47B71, 6, "\x8A\x82\xFA\x00\x00\x00"}, {0x6DE5DF, 7, "\x8B\x84\x86\xBC\x00\x00\x00"},
        {0x5710FDF, 10, "\xC7\x86\xAC\x00\x00\x00\x01\x00\x00\x00"}, {0x5711006, 10, "\xC7\x86\xAC\x00\x00\x00\x02\x00\x00\x00"}};
    for (int i = 0; i < 8; i++) {
        BYTE b[10];
        if (!peek(g_img + part[i].rva, b, part[i].n) || memcmp(b, part[i].is, part[i].n) != 0) return FALSE;
    }
    return TRUE;
}
// Which saved distance applies, as the game's +0xD47B40: 0 on foot, 1 cars, 2 bikes, 3 and 4 others. -1 = unknown.
static int distance_slot(const BYTE *player) {
    BYTE *vehicle, kind; int seat; DWORD in;
    if (!player || !peek(player + 0xC8, &vehicle, 8)) return -1;
    if (!vehicle) return 0;
    if (!peek(player + 0x12C, &in, 4) || !peek(player + 0x88, &seat, 4)) return -1;
    if (in != 1 && seat < 0) return 0;
    if (!peek(vehicle + 0xFA, &kind, 1)) return -1;
    return kind >= 9 && kind <= 11 ? 3 : kind == 7 || kind == 8 ? 2 : kind == 5 || kind == 6 || kind == 1 ? 4 : 1;
}
typedef struct { DWORD mode; ULONGLONG left; int writes; } Distance;
// v = view +0x98..+0xF8. The value for +0xAC, or -1 to leave it alone.
static int distance_due(const BYTE *v, int slot, Distance *d, ULONGLONG now) {
    DWORD mode, chosen, saved;
    memcpy(&mode, v, 4); memcpy(&chosen, v + 0xAC - 0x98, 4);
    if (d->mode == 2 && mode == 0) { d->left = now; d->writes = 0; }
    d->mode = mode;
    if (mode != 0 || !d->left || now - d->left < 50 || now - d->left > 1500 || d->writes >= 3 || slot < 0 || slot > 4) return -1;
    if (v[0xE8 - 0x98] != 1 || v[0xD0 - 0x98]) return -1; // no saved distances, or a mission's own camera
    memcpy(&saved, v + 0xBC - 0x98 + slot * 4, 4);
    if ((saved != 2 && saved != 3) || (chosen != 1 && chosen != 2) || chosen == saved - 1) return -1;
    d->writes++;
    return (int)saved - 1;
}
static DWORD WINAPI distance_worker(LPVOID unused) {
    (void)unused;
    static const char *where[] = {"on foot", "cars", "bikes", "boats or aircraft", "boats or aircraft"};
    Distance d = {0, 0, 0};
    BYTE *view = NULL, *player = NULL, v[0x60];
    int lines = 0;
    for (int t = 0; !distance_known(); t++) { // code still loading
        if (t == 120) { logf("camera distance: unexpected code (changed by another mod?), left alone"); return 0; }
        Sleep(500);
    }
    for (int n = 0;; n++, Sleep(10)) {
        if (!g_keep_distance) { d.left = 0; Sleep(250); continue; }
        if (n % 25 == 0 || !view) {
            view = game_part(0x5073C40, 0x572BD4, 0x2B95EA5E);
            player = game_part(0x4EA4D10, 0x45A483, 0x22D241F4);
            if (!view) { Sleep(250); continue; }
        }
        if (!peek(view + 0x98, v, sizeof v)) { view = NULL; continue; }
        int slot = distance_slot(player), to = distance_due(v, slot, &d, GetTickCount64());
        if (to < 0 || !writable(view + 0xAC)) continue;
        LONG was; memcpy(&was, v + 0xAC - 0x98, 4);
        if (InterlockedCompareExchange((volatile LONG *)(view + 0xAC), to, was) == was && lines++ < 200)
            logf("camera distance: %s again (%s)", to == 2 ? "far" : "normal", where[slot]);
    }
}

// Out of first person, the camera must not land in the sea at the map's origin: the script
// asks the game itself for third person, and Tequila has to let go in the same frame. So
// watch for the script's call here and return at once, before the frame's camera is chosen.
static BOOL script_left(void) {
    BYTE *mode = view_mode();
    DWORD v;
    if (!mode || !peek(mode, &v, 4) || v != 2) return FALSE;
    LARGE_INTEGER f, a, b;
    QueryPerformanceFrequency(&f); QueryPerformanceCounter(&a);
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    BOOL left = FALSE;
    do {
        left = !peek(mode, &v, 4) || v != 2;
        QueryPerformanceCounter(&b);
    } while (!left && b.QuadPart - a.QuadPart < f.QuadPart / 4);
    return left;
}

// Changes the view: Tequila's byte if that is switched on, else the first-person key.
static void switch_view(const Binding *key, int want) {
    if (!g_direct || !g_page) { press(key); return; }
    if (*g_tq_on == want) return;
    g_page[29] = (BYTE)want;
    g_page[27] = !want;
    MemoryBarrier();
    g_page[28]++;
    BOOL left = FALSE;
    if (want) Sleep(60); // the script's next tick: it covers the player's own switches in black
    else left = script_left();
    *g_tq_on = (BYTE)want;
    MemoryBarrier();
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_NORMAL);
    g_page[27] = 0;
    logf("no key: first person %s%s", want ? "on" : "off", want ? "" : left ? ", together with the game" : ", the script did not answer");
}

static void tequila_fov(LONG want) { // float bits, 0 = Tequila's own setting
    static LONG own, ours; // what Tequila had, what we wrote
    if (!g_tq_fov) return;
    LONG now = *g_tq_fov;
    if (now != ours || !ours) own = now; // set by Tequila (start, its menu)
    LONG to = want ? want : own;
    if (now != to) {
        InterlockedExchange(g_tq_fov, to);
        float v; memcpy(&v, &to, 4);
        logf("first-person FOV %.0f%s", v, want ? "" : " (Tequila's setting)");
    }
    ours = want;
    float o; memcpy(&o, &own, 4);
    if (g_page) g_page[30] = fov_ok(o) ? (BYTE)(o + 0.5f) : 0;
}

// Every 250 ms: find the values, follow the menu.
static void tequila_poll(void) {
    static int tries;
    static ULONGLONG seen = 1;
    static BOOL option;
    static LONG fov;
    if (!tequila_host()) return;
    if (!g_tq_on) {
        if (tries >= 120 || (tries++ & 3)) return; // once a second, for 30 s
        if (!find_tequila_values()) {
            if (tries >= 117) { tries = 120; if (GetModuleHandleW(L"tequila_native.dll")) logf("Tequila native: its first-person switch was not found (new version?), using F7"); }
            return;
        }
        logf("Tequila native: first-person switch found%s", g_tq_fov ? ", FOV too" : "");
    }
    ULONGLONG m = mtime(g_state);
    if (m != seen) {
        BOOL on = FALSE;
        char *doc = read_file(g_state);
        if (doc) { // one read for both: VISE cannot always replace the file while it is open
            option_in(doc, "tequila_direct", &on);
            float v = (float)json_u64(doc, "fp_fov");
            if (v < 70 || v > 120) v = 0;
            memcpy(&fov, &v, 4);
            seen = m;
            if (on != option) logf("switching without a key: %s", on ? "on" : "off");
            option = on;
        }
        free_buf(doc);
    }
    g_direct = option;
    if (g_page) g_page[26] = option ? 2 : 1;
    tequila_fov(fov);
}

// ---------------------------------------------------------------- VISF (another mod)
// 1. The mouse. Windows sends a program's raw mouse input to one window only. VISF shares it
// where the launcher's exe reads it, but Tequila's native version reads it in its DLL: VISF
// then takes the mouse for a window of its own, Tequila gives up its mouse thread for good
// (the view twitches) and later takes the mouse back, so VISF's scene camera has none either.
// Here VISF's registration is not passed on to Windows, and its window gets a copy of every
// mouse packet Tequila reads. Nothing is touched unless both are loaded.
// 2. The view: VISF's log tells when a scene starts and ends (byte 31 of the shared page).
typedef UINT (WINAPI *RawData)(HRAWINPUT, UINT, LPVOID, PUINT, UINT);
typedef BOOL (WINAPI *RawRegister)(PCRAWINPUTDEVICE, UINT, UINT);
static RawData g_host_raw, g_visf_raw;
static RawRegister g_visf_register;
static HWND volatile g_sink;       // VISF's window for the mouse
static volatile LONG g_visf_mouse; // 1 = shared, 2 = VISF was faster
static SRWLOCK g_raw_lock = SRWLOCK_INIT;
static RAWINPUT g_raw_sum;         // what VISF has not fetched yet, in one packet
static BOOL g_raw_waiting;
#define RAW_TICKET ((HRAWINPUT)(ULONG_PTR)0x564D5241) // our packet, not one of Windows' handles
#define MOUSE_PACKET ((UINT)(sizeof(RAWINPUTHEADER) + sizeof(RAWMOUSE)))

static void hand_to_visf(const void *packet) {
    HWND sink = g_sink;
    RAWINPUT r;
    if (!sink) return;
    memcpy(&r, packet, MOUSE_PACKET);
    if (r.header.dwType != RIM_TYPEMOUSE) return;
    AcquireSRWLockExclusive(&g_raw_lock);
    BOOL post = !g_raw_waiting;
    if (post) { g_raw_sum = r; g_raw_waiting = TRUE; }
    else {
        RAWMOUSE *s = &g_raw_sum.data.mouse, *m = &r.data.mouse;
        if (!((s->usFlags | m->usFlags) & MOUSE_MOVE_ABSOLUTE)) { s->lLastX += m->lLastX; s->lLastY += m->lLastY; }
        else { s->usFlags = m->usFlags; s->lLastX = m->lLastX; s->lLastY = m->lLastY; }
        if (m->usButtonFlags & RI_MOUSE_WHEEL)
            s->usButtonData = (USHORT)((SHORT)m->usButtonData + (s->usButtonFlags & RI_MOUSE_WHEEL ? (SHORT)s->usButtonData : 0));
        s->usButtonFlags |= m->usButtonFlags;
        s->ulRawButtons = m->ulRawButtons;
    }
    ReleaseSRWLockExclusive(&g_raw_lock);
    if (post && !PostMessageW(sink, WM_INPUT, RIM_INPUTSINK, (LPARAM)RAW_TICKET)) {
        AcquireSRWLockExclusive(&g_raw_lock);
        g_raw_waiting = FALSE;
        ReleaseSRWLockExclusive(&g_raw_lock);
    }
}

// Tequila reads a packet.
static UINT WINAPI host_raw(HRAWINPUT h, UINT what, LPVOID to, PUINT size, UINT header) {
    UINT got = g_host_raw(h, what, to, size, header);
    if (what == RID_INPUT && to && got != (UINT)-1 && got >= MOUSE_PACKET) {
        DWORD e = GetLastError();
        hand_to_visf(to);
        SetLastError(e);
    }
    return got;
}

// VISF reads a packet: ours, or one from Windows as before.
static UINT WINAPI visf_raw(HRAWINPUT h, UINT what, LPVOID to, PUINT size, UINT header) {
    if (h != RAW_TICKET) return g_visf_raw(h, what, to, size, header);
    UINT need = what == RID_HEADER ? (UINT)sizeof(RAWINPUTHEADER) : MOUSE_PACKET;
    if (!size) { SetLastError(ERROR_INVALID_PARAMETER); return (UINT)-1; }
    if (!to) { *size = need; return 0; }
    if (*size < need) { *size = need; SetLastError(ERROR_INSUFFICIENT_BUFFER); return (UINT)-1; }
    AcquireSRWLockExclusive(&g_raw_lock);
    if (!g_raw_waiting) ZeroMemory(&g_raw_sum.data, sizeof g_raw_sum.data); // fetched already
    memcpy(to, &g_raw_sum, need);
    if (what == RID_INPUT) g_raw_waiting = FALSE;
    ReleaseSRWLockExclusive(&g_raw_lock);
    return need;
}

// VISF asks for the mouse, or gives it back: only its window is noted.
static BOOL WINAPI visf_register(PCRAWINPUTDEVICE d, UINT n, UINT size) {
    RAWINPUTDEVICE rest[16];
    UINT left = 0;
    if (!d || !n || n > 16 || size != sizeof *d) return g_visf_register(d, n, size);
    for (UINT i = 0; i < n; i++) {
        if (d[i].usUsagePage != 1 || d[i].usUsage != 2) { rest[left++] = d[i]; continue; }
        wchar_t name[32] = L"";
        if (d[i].dwFlags & RIDEV_REMOVE) g_sink = NULL;
        else if (d[i].hwndTarget && GetClassNameW(d[i].hwndTarget, name, 32) && wcsncmp(name, L"Intimacy", 8) == 0) g_sink = d[i].hwndTarget;
    }
    return left ? g_visf_register(rest, left, size) : TRUE;
}

// The place where a module keeps the address of a function it imports.
static void **import_slot(HMODULE module, const char *dll, const char *fn) {
    const BYTE *m = (const BYTE *)module;
    const IMAGE_NT_HEADERS64 *nt = (const IMAGE_NT_HEADERS64 *)(m + ((const IMAGE_DOS_HEADER *)m)->e_lfanew);
    DWORD at = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress;
    if (!at) return NULL;
    for (const IMAGE_IMPORT_DESCRIPTOR *d = (const IMAGE_IMPORT_DESCRIPTOR *)(m + at); d->Name; d++) {
        if (_stricmp((const char *)(m + d->Name), dll) != 0 || !d->OriginalFirstThunk) continue;
        const IMAGE_THUNK_DATA64 *name = (const IMAGE_THUNK_DATA64 *)(m + d->OriginalFirstThunk);
        void **slot = (void **)(m + d->FirstThunk);
        for (; name->u1.AddressOfData; name++, slot++)
            if (!IMAGE_SNAP_BY_ORDINAL64(name->u1.Ordinal) &&
                strcmp((const char *)((const IMAGE_IMPORT_BY_NAME *)(m + name->u1.AddressOfData))->Name, fn) == 0) return slot;
    }
    return NULL;
}
// Filled in by Windows yet? (A module can be seen while it is still loading.)
static BOOL slot_ready(void **slot) {
    MEMORY_BASIC_INFORMATION mi;
    return slot && VirtualQuery(*slot, &mi, sizeof mi) && mi.State == MEM_COMMIT &&
           (mi.Protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY));
}
static BOOL slot_set(void **slot, void *to) {
    DWORD old, x;
    if (!VirtualProtect(slot, sizeof *slot, PAGE_READWRITE, &old)) return FALSE;
    InterlockedExchangePointer(slot, to);
    VirtualProtect(slot, sizeof *slot, old, &x);
    return TRUE;
}

// VISF asks for the mouse when the game starts, seconds after the mods are loaded.
static DWORD WINAPI visf_mouse_worker(LPVOID unused) {
    (void)unused;
    for (int i = 0; i < 6000; i++, Sleep(20)) { // 2 minutes
        HMODULE visf = GetModuleHandleW(L"visf.dll"), host = GetModuleHandleW(L"tequila_native.dll");
        if (!visf || !host) continue;
        void **h = import_slot(host, "user32.dll", "GetRawInputData"), **v = import_slot(visf, "user32.dll", "GetRawInputData"),
             **r = import_slot(visf, "user32.dll", "RegisterRawInputDevices");
        if (!h || !v || !r) return 0; // built differently: hands off
        if (!slot_ready(h) || !slot_ready(v) || !slot_ready(r)) continue;
        g_host_raw = (RawData)*h; g_visf_raw = (RawData)*v; g_visf_register = (RawRegister)*r;
        if (!slot_set(v, (void *)visf_raw) || !slot_set(h, (void *)host_raw) || !slot_set(r, (void *)visf_register)) return 0;
        RAWINPUTDEVICE d[16];
        UINT n = 16, got = GetRegisteredRawInputDevices(d, &n, sizeof d[0]);
        LONG state = 1;
        for (UINT k = 0; got != (UINT)-1 && k < got; k++) {
            wchar_t name[32] = L"";
            if (d[k].usUsagePage == 1 && d[k].usUsage == 2 && d[k].hwndTarget && GetClassNameW(d[k].hwndTarget, name, 32) &&
                wcsncmp(name, L"Intimacy", 8) == 0) { g_sink = d[k].hwndTarget; state = 2; }
        }
        g_visf_mouse = state;
        return 0;
    }
    return 0;
}

// Follows VISF's log; the page's byte 31: 0 = no VISF, 1 = there, 2 = in a scene.
static void visf_poll(ULONGLONG now) {
    static HANDLE f = INVALID_HANDLE_VALUE;
    static LONGLONG at;
    static ULONGLONG next;
    static char line[256];
    static int n;
    static LONG said;
    static BOOL scene;
    if (now < next || !g_page) return;
    next = now + 40;
    if (g_visf_mouse != said) {
        said = g_visf_mouse;
        logf("VISF: %s", said == 1 ? "shares the mouse with Tequila" : "had the mouse before we could share it; restart the game if the view twitches");
    }
    if (f == INVALID_HANDLE_VALUE) {
        wchar_t path[MAXP];
        next = now + 1000;
        if (!GetModuleHandleW(L"visf.dll")) return;
        join(path, g_vodka, L"logs\\visf.log");
        f = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
        if (f == INVALID_HANDLE_VALUE) return;
        logf("VISF: following its scenes");
        g_page[31] = 1;
    }
    LARGE_INTEGER size, from;
    if (!GetFileSizeEx(f, &size)) return;
    BOOL was = scene;
    if (size.QuadPart < at) { at = 0; n = 0; scene = FALSE; } // begun anew
    while (at < size.QuadPart) {
        char buf[4096];
        DWORD got = 0;
        from.QuadPart = at;
        if (!SetFilePointerEx(f, from, NULL, FILE_BEGIN) || !ReadFile(f, buf, sizeof buf, &got, NULL) || !got) break;
        at += got;
        for (DWORD i = 0; i < got; i++) {
            if (buf[i] != '\n') { if (n < (int)sizeof line - 1) line[n++] = buf[i]; continue; }
            line[n] = 0; n = 0;
            if (strstr(line, " intimacy: scene STARTED")) scene = TRUE;
            else if (strstr(line, " intimacy: scene STOPPED")) scene = FALSE;
        }
    }
    if (scene != was) logf("VISF: scene %s", scene ? "on" : "over");
    g_page[31] = scene ? 2 : 1;
}

// ---------------------------------------------------------------- worker
static DWORD WINAPI worker(LPVOID unused) {
    (void)unused;
    wchar_t t[8] = L"";
    g_test = GetEnvironmentVariableW(L"VIEWMEMORY_TEST", t, 8) > 0 && t[0] == L'1';
    Sleep(g_test ? 300 : 3000); // let VODKA finish starting
    find_paths();
    g_log = CreateFileW(g_logfile, GENERIC_WRITE, FILE_SHARE_READ, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    logf("ViewMemory " VERSION " loaded");
    log_path("program", g_vodka);
    log_path("state", g_state);
    for (int i = 0; i < g_ndirs; i++) log_path("data dir", g_dirs[i]);
    log_path("bindings", g_bindings);
    HANDLE blink = CreateThread(NULL, 0, code_worker, NULL, 0, NULL);
    if (blink) CloseHandle(blink);
    if (!find_lmb() && !find_settings()) {
        // A fresh VODKA may write settings.ini only once a setting is changed (F7 / F10).
        logf("settings.ini not found yet in the folders above; waiting (press F7 once if this stays)");
        while (!find_lmb() && !find_settings()) Sleep(3000);
    }
    log_path("settings", g_settings);
    if (g_lmb) logf("Larp More Better: first person and keys are read from this file");

    load_memory();
    Binding key, rs;
    KeyList rs_all;
    ULONGLONG bi_m = mtime(g_bindings), fk_m = settings_mtime(), bi_checked = 0;
    if (read_bindings(&key, &rs, &rs_all)) { vodka_fp_key(&key); publish_keys(&rs_all, &key); }
    else {
        binding_from_name("F7", &key); binding_from_name("C", &rs);
        vodka_fp_key(&key);
        bi_m = 0; // retry in the loop
    }
    logf("first-person key %s", fp_key_name(&key));
    logf("automatic-sights key %s (%s)", usable(&rs) ? rs.name : "not usable, sights are not restored", g_lmb ? "lmb.toml look_behind" : "bindings.ini RS");
    if (g_test) logf("test: V %s, B %s, M %s", g_used['V' >> 3] >> ('V' & 7) & 1 ? "used" : "free", g_used['B' >> 3] >> ('B' & 7) & 1 ? "used" : "free", g_used['M' >> 3] >> ('M' & 7) & 1 ? "used" : "free");
#define ONOFF(c) (mem_view[c] ? "on" : "off")
    logf("memory foot=%s vehicle=%s bike=%s boat=%s plane=%s heli=%s", ONOFF(CTX_FOOT), ONOFF(CTX_VEHICLE),
         ONOFF(CTX_BIKE), ONOFF(CTX_BOAT), ONOFF(CTX_PLANE), ONOFF(CTX_HELI));

    FILETIME created, x1, x2, x3;
    GetProcessTimes(GetCurrentProcess(), &created, &x1, &x2, &x3);
    ULONGLONG game_start = ((ULONGLONG)created.dwHighDateTime << 32) | created.dwLowDateTime;

    ULONGLONG st_m = 0, se_m = settings_mtime();
    int fp = read_fp();       // -1 = not known yet: press nothing until it is
    if (fp < 0) se_m = 0;     // retry in the loop
    ULONGLONG last_sight = 0, last_toggle = 0;
    LONG slot_seen = 0;
    int ctx = CTX_NONE;
    BOOL need_apply = FALSE, script_seen = FALSE, warned_no_script = FALSE;
    int inject_expect = -1, inject_tries = 0;
    ULONGLONG inject_at = 0, loaded_at = GetTickCount64();
    ULONGLONG late_until = 0; // a dropped press may still land until then: not the player's choice

    logf("first-person is %s", fp < 0 ? "not readable yet" : fp ? "on" : "off");

    for (;;) {
        Sleep(POLL_MS);
        ULONGLONG now = GetTickCount64();

        // rebinding while playing (F10 -> Controls writes bindings.ini)
        ULONGLONG m;
        visf_poll(now);
        const char *change = NULL; // who asks to change the camera
        if (now - bi_checked >= BINDINGS_POLL_MS) {
            bi_checked = now;
            BOOL was = g_direct;
            tequila_poll();
            if (was && !g_direct) se_m = settings_mtime(); // the file may be older than the view
            m = mtime(g_bindings);
            ULONGLONG k_m = settings_mtime();
            Binding k, r;
            if ((m != bi_m || k_m != fk_m) && read_bindings(&k, &r, &rs_all)) {
                bi_m = m; fk_m = k_m;
                vodka_fp_key(&k);
                publish_keys(&rs_all, &k);
                if (!same_binding(&k, &key)) { key = k; logf("first-person key now %s", fp_key_name(&key)); }
                if (!same_binding(&r, &rs)) { rs = r; logf("automatic-sights key now %s", usable(&rs) ? rs.name : "not usable"); }
            }
        }

        // 1) on foot / in vehicle (from viewmemory.luau)
        m = mtime(g_state);
        if (m != st_m) {
            if (m >= game_start) {
                ULONGLONG sight = 0, toggle = 0;
                int c = read_state(&sight, &toggle);
                if (c >= 0) {
                    st_m = m;
                    script_seen = TRUE;
                    if (sight != 0 && sight != last_sight) {
                        last_sight = sight;
                        if (!usable(&rs)) logf("automatic sights skipped: RS has no key we can press");
                        else if (game_focused()) { press(&rs); logf("automatic sights: RS %s", rs.name); }
                        else logf("automatic sights skipped: game not focused");
                    }
                    if (toggle != 0 && toggle != last_toggle) { last_toggle = toggle; change = "change-camera key"; }
                    if (c != ctx) {
                        ctx = c;
                        g_ctx = c;
                        logf("context %s", ctx_name(ctx));
                        need_apply = (ctx != CTX_NONE);
                    }
                }
            } else st_m = m;
        }
        if (!warned_no_script && !script_seen && now - loaded_at > 600000) {
            warned_no_script = TRUE;
            logf("no data from viewmemory.luau yet: is it in VODKA\\scripts\\ ?");
        }

        // 2) first-person state (VODKA writes settings.ini at once on F7 / F10)
        // In Tequila native without a key: from Tequila itself, the file does not follow.
        m = settings_mtime();
        if (g_direct || m != se_m) {
            int v = g_direct ? *g_tq_on == 1 : read_fp();
            if (v >= 0) {
                se_m = m;
                if (inject_expect >= 0 && v == inject_expect) { logf("key confirmed"); inject_expect = -1; }
                if (fp < 0) {
                    fp = v;
                    logf("first-person is %s", fp ? "on" : "off");
                } else if (v != fp) {
                    fp = v;
                    logf("first-person %s", fp ? "on" : "off");
                    if (now < late_until) {
                        logf("late key press landed: not remembered, restoring");
                        late_until = 0;
                        need_apply = (ctx != CTX_NONE);
                    } else if (ctx_remembered(ctx)) {
                        if (mem_view[ctx] != fp) {
                            mem_view[ctx] = fp; save_memory();
                            logf("remembered %s = %s", ctx_name(ctx), fp ? "on" : "off");
                        }
                    }
                }
            }
        }

        // Change the camera for the player: his choice, exactly as if he had pressed
        // the first-person key himself, so it is also remembered (step 2).
        LONG chosen = g_slot_chosen ? *g_slot_chosen : 0;
        if (chosen != slot_seen) { slot_seen = chosen; change = "camera menu"; }
        if (change) {
            if (!usable(&key)) logf("%s: VODKA's first-person key is off, nothing to press", change);
            else if (inject_expect >= 0) logf("%s: ignored, a view switch is running", change);
            else if (!game_focused()) logf("%s: ignored, game not focused", change);
            else { logf("%s -> %s", change, g_direct ? "view" : key.name); late_until = 0; switch_view(&key, fp <= 0); }
        }

        // 3) our key press did not register: retry once, then give up for this switch.
        // If the context changed meanwhile and the view already fits it, drop the
        // retry: pressing again would only cause an extra cut and a switch back.
        if (inject_expect >= 0 && ctx != CTX_NONE && fp == mem_view[ctx]) {
            logf("pending switch no longer needed (%s view already %s)", ctx_name(ctx), fp ? "on" : "off");
            inject_expect = -1; need_apply = FALSE; late_until = now + CONFIRM_MS;
        }
        if (inject_expect >= 0 && now - inject_at > CONFIRM_MS) {
            if (inject_tries >= 2) { logf("key had no effect twice, giving up for this switch"); inject_expect = -1; need_apply = FALSE; }
            else if (!usable(&key)) inject_expect = -1;
            else if (game_focused()) { inject_tries++; inject_at = now; switch_view(&key, inject_expect); logf("key retry"); }
        }

        // 4) restore the remembered view for a persistent context. Throw is a
        // transient third-person context and must never overwrite foot memory.
        if (need_apply && inject_expect < 0 && ctx != CTX_NONE && fp >= 0) {
            int wanted = mem_view[ctx];
            if (fp == wanted || !usable(&key)) need_apply = FALSE;
            else if (game_focused()) {
                logf("switching %s to first-person %s", ctx_name(ctx), wanted ? "on" : "off");
                inject_expect = wanted; inject_tries = 1; inject_at = now;
                switch_view(&key, wanted);
            }
        }
        publish_views(fp, usable(&key));
    }
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        g_self = inst;
        DisableThreadLibraryCalls(inst);
        HANDLE t = CreateThread(NULL, 0, worker, NULL, 0, NULL);
        if (t) CloseHandle(t);
        t = CreateThread(NULL, 0, visf_mouse_worker, NULL, 0, NULL);
        if (t) CloseHandle(t);
    }
    return TRUE;
}
