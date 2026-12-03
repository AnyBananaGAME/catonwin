yes.

less than 3 KB


Technically you could lower the size by a decent margin if we replace 
```zig
extern "kernel32" fn WriteFile(
    hFile: win.HANDLE,
    lpBuffer: win.LPCVOID,
    nNumberOfBytesToWrite: win.DWORD,
    lpNumberOfBytesWritten: *win.DWORD,
    lpOverlapped: ?*anyopaque,
) callconv(.winapi) win.BOOL;
```

with sum like __impl__WriteFile or sum like that and pass a kernel32 flag during the build
