const std = @import("std");
const win = std.os.windows;

extern "kernel32" fn ReadFile(
    hFile: win.HANDLE,
    lpBuffer: win.LPVOID,
    nNumberOfBytesToRead: win.DWORD,
    lpNumberOfBytesRead: *win.DWORD,
    lpOverlapped: ?*anyopaque,
) callconv(.winapi) win.BOOL;

extern "kernel32" fn WriteFile(
    hFile: win.HANDLE,
    lpBuffer: win.LPCVOID,
    nNumberOfBytesToWrite: win.DWORD,
    lpNumberOfBytesWritten: *win.DWORD,
    lpOverlapped: ?*anyopaque,
) callconv(.winapi) win.BOOL;

extern "kernel32" fn CreateFileW(
    lpFileName: win.LPCWSTR,
    dwDesiredAccess: win.DWORD,
    dwShareMode: win.DWORD,
    lpSecurityAttributes: ?*anyopaque,
    dwCreationDisposition: win.DWORD,
    dwFlagsAndAttributes: win.DWORD,
    hTemplateFile: ?win.HANDLE,
) callconv(.winapi) win.HANDLE;

extern "kernel32" fn CloseHandle(hObject: win.HANDLE) callconv(.winapi) win.BOOL;

const GENERIC_READ: win.DWORD = 0x8000_0000;
const FILE_SHARE_ALL: win.DWORD = 0x0000_0007;
const OPEN_EXISTING: win.DWORD = 3;
const FILE_FLAG_SEQUENTIAL_SCAN: win.DWORD = 0x0800_0000;

fn isSpace(c: win.WCHAR) bool {
    return c == ' ' or c == '\t';
}

fn getArg(pPtr: *[*:0]const win.WCHAR, outBuf: []win.WCHAR) ?[:0]win.WCHAR {
    var p = pPtr.*;
    while (isSpace(p[0])) : (p += 1) {}
    if (p[0] == 0) {
        pPtr.* = p;
        return null;
    }

    var len: usize = 0;
    var inQuotes = false;
    while (p[0] != 0) : (p += 1) {
        const c = p[0];
        if (c == '"') {
            inQuotes = !inQuotes;
            continue;
        }
        if (!inQuotes and isSpace(c)) break;
        if (len + 1 < outBuf.len) {
            outBuf[len] = c;
            len += 1;
        }
    }

    outBuf[len] = 0;
    pPtr.* = p;
    return outBuf[0..len :0];
}

fn copy(src: win.HANDLE, dst: win.HANDLE, buf: []u8) void {
    while (true) {
        var n: win.DWORD = 0;
        if (!ReadFile(src, buf.ptr, @intCast(buf.len), &n, null).toBool() or n == 0) return;

        var rem: []const u8 = buf[0..n];
        while (rem.len > 0) {
            if (!WriteFile(dst, rem.ptr, @intCast(rem.len), &n, null).toBool() or n == 0) return;
            rem = rem[n..];
        }
    }
}

var buffer: [32768]win.WCHAR = undefined;
var ioBuffer: [256 * 1024]u8 = undefined;

pub export fn wWinMainCRTStartup() callconv(.winapi) u32 {
    const params = win.peb().ProcessParameters;
    var p: [*:0]const win.WCHAR = @ptrCast(params.CommandLine.Buffer orelse return 1);

    const stdIn = params.hStdInput;
    const stdOut = params.hStdOutput;

    _ = getArg(&p, &buffer) orelse return 1; // exe path?
    // std.log.debug("{s}", .{std.unicode.fmtUtf16Le(arg1)});

    var hasArgs = false;
    var exitCode: u8 = 0;
    while (getArg(&p, &buffer)) |arg| {
        hasArgs = true;
        // std.log.debug("arg: {f}", .{std.unicode.fmtUtf16Le(arg)});

        // cant be a file
        if (arg.len == 1 and arg[0] == '-') {
            copy(stdIn, stdOut, &ioBuffer);
            continue;
        }

        const file = CreateFileW(
            arg.ptr,
            GENERIC_READ,
            FILE_SHARE_ALL,
            null,
            OPEN_EXISTING,
            FILE_FLAG_SEQUENTIAL_SCAN,
            null,
        );
        if (file == win.INVALID_HANDLE_VALUE) {
            var n: win.DWORD = 0;
            const msg = "cat: open error\r\n";
            _ = WriteFile(params.hStdError, msg.ptr, msg.len, &n, null);
            exitCode = 1;
            continue;
        }

        copy(file, stdOut, &ioBuffer);
        _ = CloseHandle(file);
    }

    if (!hasArgs) {
        copy(stdIn, stdOut, &ioBuffer);
    }

    return exitCode;
}
