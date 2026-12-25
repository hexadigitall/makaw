using System.Collections;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Makaw.Desktop.Platform;

// Windows 11 QA adapter. The caller owns one session and runs input/teardown off the UI thread.
internal sealed class ConPtySession : IAsyncDisposable
{
    private static readonly TimeSpan CloseTimeout = TimeSpan.FromSeconds(5);
    private const int TranscriptLimit = 64 * 1024;
    private readonly SafeFileHandle _input;
    private readonly SafeFileHandle _output;
    private readonly PseudoConsoleHandle _console;
    private readonly JobHandle _job;
    private readonly SafeWaitHandle _process;
    private readonly Task _drain;
    private readonly StringBuilder _transcript = new();
    private long _outputEnd;
    private int _disposeStarted;

    private ConPtySession(SafeFileHandle input, SafeFileHandle output, PseudoConsoleHandle console,
        JobHandle job, SafeWaitHandle process, int processId)
    {
        (_input, _output, _console, _job, _process, ProcessId) = (input, output, console, job, process, processId);
        // ConPTY uses synchronous pipes. Keep consuming output even while closing the job/console.
        _drain = Task.Factory.StartNew(Drain, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
    }

    internal int ProcessId { get; }

    internal string Transcript
    {
        get { lock (_transcript) { return _transcript.ToString(); } }
    }

    // Incremental raw stream; a slow reader can skip to the bounded tail.
    internal string ReadOutput(ref long cursor, out bool skipped)
    {
        lock (_transcript)
        {
            var first = _outputEnd - _transcript.Length;
            skipped = cursor < first;
            var start = (int)(Math.Max(cursor, first) - first);
            cursor = _outputEnd;
            return _transcript.ToString(start, _transcript.Length - start);
        }
    }

    internal bool OutputClosed => _drain.IsCompleted;

    internal static ConPtySession Start(string shell, string arguments, string cwd, string scratch,
        short columns, short rows)
    {
        if (!Path.IsPathFullyQualified(cwd) || !Directory.Exists(cwd))
        {
            throw new DirectoryNotFoundException("The terminal working directory is not available.");
        }

        if (!Path.IsPathFullyQualified(shell))
        {
            throw new ArgumentException("An absolute shell path is required.", nameof(shell));
        }

        SafeFileHandle? input = null;
        SafeFileHandle? output = null;
        PseudoConsoleHandle? console = null;
        JobHandle? job = null;
        SafeWaitHandle? process = null;
        try
        {
            using var consoleInput = Pipe(out input, readEnd: true);
            using var consoleOutput = Pipe(out output, readEnd: false);
            CheckHResult(CreatePseudoConsole(new Coord(columns, rows), consoleInput, consoleOutput, 0, out var rawConsole),
                "CreatePseudoConsole");
            console = new PseudoConsoleHandle(rawConsole);

            job = CreateJobObjectW(nint.Zero, null);
            if (job.IsInvalid) { throw LastError("CreateJobObject"); }
            var limits = new JobLimits { Basic = new BasicJobLimits { LimitFlags = 0x2000 } }; // KILL_ON_JOB_CLOSE
            if (!SetInformationJobObject(job, 9, ref limits, (uint)Marshal.SizeOf<JobLimits>()))
            {
                throw LastError("SetInformationJobObject");
            }

            using var attributes = new AttributeList(2);
            // JOB_LIST binds the process atomically. No unsupervised interval before starting the shell.
            attributes.Add(0x2000D, attributes.StoreHandle(job.DangerousGetHandle()));
            attributes.Add(0x20016, console.DangerousGetHandle()); // PSEUDOCONSOLE takes the HPCON value itself.
            var info = new StartupInfoEx { StartupInfo = new StartupInfo { Size = Marshal.SizeOf<StartupInfoEx>() },
                Attributes = attributes.Pointer };
            var environment = MakeEnvironment(scratch);
            try
            {
                var command = new StringBuilder($"\"{shell}\" {arguments}");
                const uint flags = 0x80000 | 0x400; // EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT
                if (!CreateProcessW(shell, command, nint.Zero, nint.Zero, false, flags, environment, cwd,
                    ref info, out var child))
                {
                    throw LastError("CreateProcess (pseudoconsole shell)");
                }

                process = new SafeWaitHandle(child.Process, ownsHandle: true);
                using var thread = new SafeWaitHandle(child.Thread, ownsHandle: true);
                var session = new ConPtySession(input, output, console, job, process, child.ProcessId);
                input = output = null;
                console = null;
                job = null;
                process = null;
                return session;
            }
            finally { Marshal.FreeHGlobal(environment); }
        }
        finally
        {
            // Only reached with ownership still here when starting a shell failed.
            job?.Dispose();
            input?.Dispose();
            console?.Dispose();
            output?.Dispose();
            process?.Dispose();
        }
    }

    internal void Resize(short columns, short rows)
    {
        ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposeStarted) != 0, this);
        CheckHResult(ResizePseudoConsole(_console, new Coord(columns, rows)), "ResizePseudoConsole");
    }

    internal void SendInput(string text)
    {
        ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposeStarted) != 0, this);
        var bytes = Encoding.UTF8.GetBytes(text);
        if (!WriteFile(_input, bytes, bytes.Length, out var written, nint.Zero)) { throw LastError("WriteFile (terminal input)"); }
        if (written != bytes.Length) { throw new IOException("Incomplete terminal input write."); }
    }

    internal bool HasExited => WaitForExit(TimeSpan.Zero);

    internal int ExitCode
    {
        get
        {
            if (!HasExited) { throw new InvalidOperationException("The shell is still running."); }
            if (!GetExitCodeProcess(_process, out var code)) { throw LastError("GetExitCodeProcess"); }
            return code;
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (Interlocked.Exchange(ref _disposeStarted, 1) != 0) { return; }
        _job.Dispose(); // Also stops descendants that are not attached to the console.
        _input.Dispose();
        _console.Dispose();
        try
        {
            if (!WaitForExit(CloseTimeout)) { throw new TimeoutException("The owned shell did not exit on session close."); }
            await _drain.WaitAsync(CloseTimeout);
        }
        finally
        {
            _output.Dispose();
            _process.Dispose();
        }
    }

    private bool WaitForExit(TimeSpan timeout) => WaitForSingleObject(_process, (uint)timeout.TotalMilliseconds) switch
    {
        0 => true,
        258 => false,
        _ => throw LastError("WaitForSingleObject (terminal process)"),
    };

    private void Drain()
    {
        using var stream = new FileStream(_output, FileAccess.Read);
        using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: false);
        char[] buffer = new char[2048];
        for (int read; (read = reader.Read(buffer, 0, buffer.Length)) != 0;)
        {
            lock (_transcript)
            {
                _transcript.Append(buffer, 0, read);
                _outputEnd += read;
                if (_transcript.Length > TranscriptLimit) { _transcript.Remove(0, _transcript.Length - TranscriptLimit); }
            }
        }
    }

    private static nint MakeEnvironment(string scratch)
    {
        var env = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (DictionaryEntry pair in Environment.GetEnvironmentVariables())
        {
            env[(string)pair.Key] = (string)pair.Value!;
        }
        env["TEMP"] = scratch;
        env["TMP"] = scratch;
        return Marshal.StringToHGlobalUni(string.Join('\0', env.Select(pair => $"{pair.Key}={pair.Value}")) + '\0');
    }

    private static SafeFileHandle Pipe(out SafeFileHandle peer, bool readEnd)
    {
        if (!CreatePipe(out var read, out var write, nint.Zero, 0))
        {
            var error = LastError("CreatePipe");
            read.Dispose();
            write.Dispose();
            throw error;
        }
        peer = readEnd ? write : read;
        return readEnd ? read : write;
    }

    private static Win32Exception LastError(string operation)
    {
        var code = Marshal.GetLastPInvokeError();
        return new Win32Exception(code, $"{operation} failed: {new Win32Exception(code).Message} ({code}).");
    }

    private static void CheckHResult(int result, string operation)
    {
        if (result < 0) { throw new COMException($"{operation} failed (0x{result:X8}).", result); }
    }

    private sealed class AttributeList : IDisposable
    {
        private nint _jobList;
        internal nint Pointer { get; }

        internal AttributeList(int count)
        {
            nuint size = 0;
            _ = InitializeProcThreadAttributeList(nint.Zero, count, 0, ref size);
            if (size == 0) { throw LastError("InitializeProcThreadAttributeList (size)"); }
            Pointer = Marshal.AllocHGlobal((nint)size);
            if (!InitializeProcThreadAttributeList(Pointer, count, 0, ref size))
            {
                var error = LastError("InitializeProcThreadAttributeList");
                Marshal.FreeHGlobal(Pointer);
                throw error;
            }
        }

        internal void Add(nuint attribute, nint value)
        {
            if (!UpdateProcThreadAttribute(Pointer, 0, attribute, value, (nuint)nint.Size, nint.Zero, nint.Zero))
            {
                throw LastError($"UpdateProcThreadAttribute (0x{attribute:X})");
            }
        }

        internal nint StoreHandle(nint handle)
        {
            _jobList = Marshal.AllocHGlobal(nint.Size);
            Marshal.WriteIntPtr(_jobList, handle);
            return _jobList;
        }

        public void Dispose()
        {
            DeleteProcThreadAttributeList(Pointer);
            Marshal.FreeHGlobal(Pointer);
            Marshal.FreeHGlobal(_jobList);
        }
    }

    private sealed class PseudoConsoleHandle : SafeHandleZeroOrMinusOneIsInvalid
    {
        internal PseudoConsoleHandle(nint value) : base(ownsHandle: true) => SetHandle(value);
        protected override bool ReleaseHandle() { ClosePseudoConsole(handle); return true; }
    }

    private sealed class JobHandle() : SafeHandleZeroOrMinusOneIsInvalid(ownsHandle: true)
    {
        protected override bool ReleaseHandle() => CloseHandle(handle);
    }

    [StructLayout(LayoutKind.Sequential)] private readonly struct Coord(short columns, short rows)
    {
        public readonly short X = columns;
        public readonly short Y = rows;
    }
    [StructLayout(LayoutKind.Sequential)] private struct StartupInfo
    {
        public int Size;
        public nint Reserved, Desktop, Title;
        public int X, Y, Width, Height, BufferWidth, BufferHeight, Fill, Flags;
        public short ShowWindow, ReservedSize;
        public nint ReservedData, Input, Output, Error;
    }
    [StructLayout(LayoutKind.Sequential)] private struct StartupInfoEx { public StartupInfo StartupInfo; public nint Attributes; }
    [StructLayout(LayoutKind.Sequential)] private struct ProcessInfo { public nint Process, Thread; public int ProcessId, ThreadId; }
    [StructLayout(LayoutKind.Sequential)] private struct BasicJobLimits
    {
        public long ProcessTime, JobTime;
        public uint LimitFlags;
        public nuint MinWorkingSet, MaxWorkingSet;
        public uint ActiveProcessLimit;
        public nuint Affinity;
        public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] private struct IoCounters
    {
        public ulong ReadOperations, WriteOperations, OtherOperations, ReadBytes, WriteBytes, OtherBytes;
    }
    [StructLayout(LayoutKind.Sequential)] private struct JobLimits
    {
        public BasicJobLimits Basic;
        public IoCounters Io;
        public nuint ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreatePipe(out SafeFileHandle read, out SafeFileHandle write, nint attributes, uint size);
    [DllImport("kernel32.dll")] private static extern int CreatePseudoConsole(Coord size, SafeFileHandle input,
        SafeFileHandle output, uint flags, out nint console);
    [DllImport("kernel32.dll")] private static extern int ResizePseudoConsole(PseudoConsoleHandle console, Coord size);
    [DllImport("kernel32.dll")] private static extern void ClosePseudoConsole(nint console);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern JobHandle CreateJobObjectW(nint attributes, string? name);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetInformationJobObject(JobHandle job, int informationClass, ref JobLimits value, uint length);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool InitializeProcThreadAttributeList(nint attributes, int count, int flags, ref nuint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UpdateProcThreadAttribute(nint attributes, uint flags, nuint attribute, nint value,
        nuint size, nint previous, nint returnSize);
    [DllImport("kernel32.dll")] private static extern void DeleteProcThreadAttributeList(nint attributes);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreateProcessW(string application, StringBuilder commandLine, nint processAttributes,
        nint threadAttributes, [MarshalAs(UnmanagedType.Bool)] bool inheritHandles, uint flags, nint environment,
        string directory, ref StartupInfoEx startup, out ProcessInfo process);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern uint WaitForSingleObject(SafeWaitHandle handle, uint ms);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetExitCodeProcess(SafeWaitHandle process, out int exitCode);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseHandle(nint handle);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool WriteFile(SafeFileHandle file, byte[] bytes, int length, out int written, nint overlapped);
}
