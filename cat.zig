const std = @import("std");

const win = std.os.windows;

pub fn main() u8 {
    const handle = openFile() catch |err| switch (err) {
        inline else => |e| {
            print("error." ++ @errorName(e) ++ "\n");
            return 1;
        },
    };
    defer _ = win.ntdll.NtClose(handle);

    cat(handle) catch |err| switch (err) {
        inline else => |e| {
            print("error." ++ @errorName(e) ++ "\n");
            return 1;
        },
    };

    return 0;
}

pub fn cat(handle: win.HANDLE) !void {
    const out = win.peb().ProcessParameters.hStdOutput;
    var main_buffer: [4096]u8 = undefined;
    var second_buffer: [4096]u8 = undefined;

    var last_buf = &main_buffer;
    var next_buf = &second_buffer;

    var op: AsyncReadOp = .{
        .handle = handle,
        .buffer = last_buf,
    };

    if (try op.operate()) try op.wait();

    var last = op.finalize();

    while (last) |data| {
        op.offset += @intCast(data.len);
        op.buffer = next_buf;
        const wasAsync = try op.operate();

        try write_sync(out, data);

        if (wasAsync) try op.wait();

        last = op.finalize();

        const new_buf = last_buf;
        last_buf = next_buf;
        next_buf = new_buf;
    }
}

pub const AsyncReadOp = struct {
    status: win.IO_STATUS_BLOCK = undefined,
    handle: win.HANDLE,
    buffer: []u8,
    offset: win.LARGE_INTEGER = 0,
    running: bool = false,

    pub fn operate(op: *AsyncReadOp) !bool {
        op.running = true;
        const s = win.ntdll.NtReadFile(
            op.handle,
            null,
            @alignCast(&callback),
            null,
            &op.status,
            op.buffer.ptr,
            @intCast(op.buffer.len),
            &op.offset,
            null,
        );

        if (s == .PENDING) return true;

        op.running = false;
        if (s != .SUCCESS)
            return error.WriteToStdOutFailed;

        return false;
    }

    pub fn finalize(op: *AsyncReadOp) ?[]const u8 {
        if (op.running) unreachable;
        if (op.status.u.Status == .END_OF_FILE) return null;
        return op.buffer[0..op.status.Information];
    }

    pub fn wait(op: *const AsyncReadOp) !void {
        while (op.running) {
            const infinite_delay: i64 = std.math.minInt(i64);
            const status = win.ntdll.NtDelayExecution(.TRUE, &infinite_delay);
            switch (status) {
                .USER_APC, .SUCCESS, .ALERTED => continue,
                else => return error.UnexpectedEarlyReturn,
            }
        }
    }

    fn callback(_: ?*anyopaque, status: *win.IO_STATUS_BLOCK, _: win.ULONG) callconv(.winapi) void {
        const parent: *AsyncReadOp = @fieldParentPtr("status", status);
        parent.running = false;
    }
};
pub fn openFile() !win.HANDLE {
    var args_buff: [2048]u16 = undefined;
    var file_buff: [2048]u16 = undefined;
    var iterator: WindowsArgsIterator = .{
        .buffer = &args_buff,
        .input = win.peb().ProcessParameters.CommandLine.sliceZ(),
    };

    _ = iterator.next() orelse return error.InvalidParameters;
    const file_path = iterator.next() orelse return error.InvalidParameters;

    var raw_path: win.UNICODE_STRING = .{ .Buffer = &file_buff, .Length = file_buff.len * @sizeOf(u16), .MaximumLength = file_buff.len * @sizeOf(u16) };
    var file_name: ?[*:0]u16 = null;
    const result = RtlDosPathNameToNtPathName_U_WithStatus(
        file_path.ptr,
        &raw_path,
        &file_name,
        null,
    );

    if (result != .SUCCESS) {
        return error.InvalidParameters;
    }

    if (std.mem.startsWith(u16, raw_path.slice(), &.{ std.mem.nativeToLittle(u16, '\\'), std.mem.nativeToLittle(u16, '\\'), std.mem.nativeToLittle(u16, '.') })) {
        // simple prevention from hooks to different devices, UNC is allowed
        return error.AccessDenied;
    }

    var handle: win.HANDLE = undefined;
    var status_block: win.IO_STATUS_BLOCK = undefined;
    const status_c = win.ntdll.NtOpenFile(
        &handle,
        .{
            .GENERIC = .{ .READ = true },
            .STANDARD = .RIGHTS_ALL,
            .SPECIFIC = .{ .FILE = .{ .READ_DATA = true } },
        },
        &.{ .ObjectName = &raw_path },
        &status_block,
        .VALID_FLAGS,
        .{
            .IO = .ASYNCHRONOUS,
            .NON_DIRECTORY_FILE = true,
            .OPEN_REPARSE_POINT = false,
        },
    );

    return switch (status_c) {
        .INVALID_HANDLE, .FILE_INVALID => error.InvalidHandle,
        .FILE_FORCED_CLOSED, .FILE_CLOSED, .FILE_DELETED => error.HandleClosed,

        .ACCESS_DENIED => error.AccessDenied,
        .SHARING_VIOLATION => error.ShareViolation,
        .OBJECT_NAME_NOT_FOUND, .OBJECT_PATH_NOT_FOUND => error.NotFound,
        .FILE_IS_A_DIRECTORY => error.NotAFile,
        .CANCELLED => error.Cancelled,
        .SUCCESS => handle,
        else => error.InvalidParameters,
    };
}

/// Debug only, we do not care if it fails and its not buffered
pub fn print(buffer: []const u8) void {
    const err = win.peb().ProcessParameters.hStdError;
    var status: win.IO_STATUS_BLOCK = undefined;
    _ = win.ntdll.NtWriteFile(
        err,
        null,
        null,
        null,
        &status,
        buffer.ptr,
        @intCast(buffer.len),
        null,
        null,
    );
}

pub fn write_sync(handle: win.HANDLE, buffer: []const u8) !void {
    var status: win.IO_STATUS_BLOCK = undefined;
    const s = win.ntdll.NtWriteFile(
        handle,
        null,
        null,
        null,
        &status,
        buffer.ptr,
        @intCast(buffer.len),
        null,
        null,
    );

    if (s != .SUCCESS)
        return error.WriteToStdOutFailed;
}

extern "ntdll" fn RtlDosPathNameToNtPathName_U_WithStatus(
    DosFileName: [*:0]const u16,
    NtFileName: *win.UNICODE_STRING,
    FilePart: ?*?[*:0]u16,
    Reserved: ?*anyopaque,
) callconv(.winapi) win.NTSTATUS;

/// The reason for this iterator is that i work with WTF16 anyway so i do not need to go back and forth with utf8
/// Windows command-line iterator following the post-2008 MSVC C runtime rules
/// (not `CommandLineToArgvW`). Yields WTF-16 LE arguments.
///
/// - https://learn.microsoft.com/en-us/cpp/cpp/main-function-command-line-args#parsing-c-command-line-arguments
/// - https://daviddeley.com/autohotkey/parameters/parameters.htm#WINCRULES
///
/// Unlike the C runtime, an empty command line yields no arguments at all.
pub const WindowsArgsIterator = struct {
    /// WTF-16 LE command line.
    input: [:0]const u16,
    /// Holds the argument returned by the last `next` call; overwritten by the next one.
    /// Parsing never makes an argument longer than its source text, so `buffer.len > input.len`
    /// is always enough (Windows caps command lines at 32767 code units, so `[32768]u16` works).
    buffer: []u16,
    index: usize = 0,

    /// The returned slice points into `buffer` and is only valid until the next call.
    pub fn next(self: *WindowsArgsIterator) ?[:0]const u16 {
        const in = self.input;
        const buf = self.buffer;
        var i = self.index;
        var len: usize = 0;
        var quotes = false;

        if (i == 0) {
            // Program name: no backslash escapes, quotes only toggle.
            if (in[0] == 0) return null;
            while (in[i] != 0) : (i += 1) {
                const c = in[i];
                if (c == '"') {
                    quotes = !quotes;
                } else if ((c == ' ' or c == '\t') and !quotes) {
                    i += 1;
                    break;
                } else {
                    buf[len] = c;
                    len += 1;
                }
            }
        } else {
            while (in[i] == ' ' or in[i] == '\t') i += 1;
            if (in[i] == 0) return null;

            var slashes: usize = 0;
            while (true) : (i += 1) {
                const c = in[i];
                if (c == '\\') {
                    slashes += 1;
                    continue;
                }

                // Backslashes are literal, except before a quote where 2n -> n.
                const n = if (c == '"') slashes / 2 else slashes;
                @memset(buf[len..][0..n], '\\');
                len += n;
                slashes = if (c == '"') slashes % 2 else 0;

                if (c == '"') {
                    if (slashes == 1) { // 2n+1 backslashes: the quote is literal
                        buf[len] = '"';
                        len += 1;
                    } else if (quotes and in[i + 1] == '"') { // `""` inside quotes: one literal quote
                        buf[len] = '"';
                        len += 1;
                        i += 1;
                    } else {
                        quotes = !quotes;
                    }
                } else if (c == 0 or ((c == ' ' or c == '\t') and !quotes)) {
                    break;
                } else {
                    buf[len] = c;
                    len += 1;
                }
                slashes = 0;
            }
        }

        buf[len] = 0;
        self.index = i;
        return buf[0..len :0];
    }
};
