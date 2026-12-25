using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Platform;

internal delegate void DownloadStartingHandler(NativeDownloadStartingArgs args);

// CsWinRT's CoreWebView2DownloadStartingEventArgs.FromAbi creates an extra
// IInspectable ObjectReference that stays on the finalizer queue. Because WebView2
// projections mark themselves agile, the CLR finalizer thread later releases it
// off the UI STA thread and hits EmbeddedBrowserWebView's thread-affinity break.
// Keep DownloadStarting and its operation on raw COM ABI pointers owned on STA.
internal readonly unsafe ref struct NativeDownloadStartingArgs(nint ptr)
{
    private readonly nint _ptr = ptr;

    internal void SetCancel(bool value)
    {
        var vtbl = *(nint**)_ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, byte, int>)vtbl[8];
        Marshal.ThrowExceptionForHR(fn(_ptr, value ? (byte)1 : (byte)0));
    }

    internal void SetResultFilePath(string path)
    {
        Marshal.ThrowExceptionForHR(BrowserDownloadAbi.WindowsCreateString(path, checked((uint)path.Length), out var hstring));
        try
        {
            var vtbl = *(nint**)_ptr;
            var fn = (delegate* unmanaged[Stdcall]<nint, nint, int>)vtbl[10];
            Marshal.ThrowExceptionForHR(fn(_ptr, hstring));
        }
        finally
        {
            _ = BrowserDownloadAbi.WindowsDeleteString(hstring);
        }
    }

    internal void SetHandled(bool value)
    {
        var vtbl = *(nint**)_ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, byte, int>)vtbl[12];
        Marshal.ThrowExceptionForHR(fn(_ptr, value ? (byte)1 : (byte)0));
    }

    internal NativeDownloadOperation GetDownloadOperation()
    {
        var vtbl = *(nint**)_ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, nint*, int>)vtbl[6];
        nint operationPtr = 0;
        Marshal.ThrowExceptionForHR(fn(_ptr, &operationPtr));
        if (operationPtr == 0) throw new InvalidOperationException("Missing WebView2 download operation.");
        return new(operationPtr);
    }
}

// Deterministic UI-STA ownership only; intentionally no finalizer.
internal sealed unsafe class NativeDownloadOperation(nint ptr) : IDisposable
{
    private nint _ptr = ptr;

    private nint Ptr => _ptr != 0 ? _ptr : throw new ObjectDisposedException(nameof(NativeDownloadOperation));

    internal string Uri => ReadString(6);
    internal string ContentDisposition => ReadString(7);
    internal long TotalBytesToReceive => ReadInt64(9);
    internal long BytesReceived => ReadInt64(10);
    internal string ResultFilePath => ReadString(12);
    internal CoreWebView2DownloadState State => (CoreWebView2DownloadState)ReadInt32(13);

    internal void Cancel()
    {
        var ptr = Ptr;
        var vtbl = *(nint**)ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, int>)vtbl[22];
        Marshal.ThrowExceptionForHR(fn(ptr));
    }

    public void Dispose()
    {
        var ptr = _ptr;
        if (ptr == 0) return;
        _ptr = 0;
        Marshal.Release(ptr);
    }

    private string ReadString(int slot)
    {
        var ptr = Ptr;
        var vtbl = *(nint**)ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, nint*, int>)vtbl[slot];
        nint hstring = 0;
        Marshal.ThrowExceptionForHR(fn(ptr, &hstring));
        return BrowserDownloadAbi.ReadAndFreeHString(hstring);
    }

    private long ReadInt64(int slot)
    {
        var ptr = Ptr;
        var vtbl = *(nint**)ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, long*, int>)vtbl[slot];
        long value = 0;
        Marshal.ThrowExceptionForHR(fn(ptr, &value));
        return value;
    }

    private int ReadInt32(int slot)
    {
        var ptr = Ptr;
        var vtbl = *(nint**)ptr;
        var fn = (delegate* unmanaged[Stdcall]<nint, int*, int>)vtbl[slot];
        int value = 0;
        Marshal.ThrowExceptionForHR(fn(ptr, &value));
        return value;
    }
}

internal sealed unsafe class DownloadStartingSubscription : IDisposable
{
    private static readonly Guid IidIUnknown = new("00000000-0000-0000-C000-000000000046");
    private static readonly Guid IidIAgileObject = new("94EA2B94-E9CC-49E0-C0FF-EE64CA8F5B90");
    private static readonly Guid IidCoreWebView2_4 = new("4AC595CE-1502-5775-B2C8-22C11A369C25");
    private static readonly Guid IidDownloadStartingHandler = new("08E8E94E-C013-5F7E-9EEE-927B0BA983C9");
    private static readonly nint HandlerVtbl = CreateVtbl();

    [StructLayout(LayoutKind.Sequential)]
    private struct HandlerComObject
    {
        public nint Vtbl;
        public int RefCount;
        public nint GcHandle;
    }

    private nint _core4Ptr;
    private readonly long _token;

    private DownloadStartingSubscription(nint core4Ptr, long token)
    {
        _core4Ptr = core4Ptr;
        _token = token;
    }

    internal static DownloadStartingSubscription Attach(CoreWebView2 core, DownloadStartingHandler handler)
    {
        var corePtr = ((WinRT.IWinRTObject)core).NativeObject.ThisPtr;
        Marshal.ThrowExceptionForHR(Marshal.QueryInterface(corePtr, in IidCoreWebView2_4, out var core4Ptr));

        var comObj = (HandlerComObject*)NativeMemory.AllocZeroed((nuint)sizeof(HandlerComObject));
        comObj->Vtbl = HandlerVtbl;
        comObj->RefCount = 1;
        comObj->GcHandle = GCHandle.ToIntPtr(GCHandle.Alloc(handler));

        long token = 0;
        int hr;
        try
        {
            var vtbl = *(nint**)core4Ptr;
            var addFn = (delegate* unmanaged[Stdcall]<nint, nint, long*, int>)vtbl[8];
            hr = addFn(core4Ptr, (nint)comObj, &token);
        }
        finally
        {
            _ = ReleaseCore(comObj);
        }

        if (hr < 0)
        {
            Marshal.Release(core4Ptr);
            Marshal.ThrowExceptionForHR(hr);
        }

        return new(core4Ptr, token);
    }

    public void Dispose()
    {
        var ptr = _core4Ptr;
        if (ptr == 0) return;
        _core4Ptr = 0;
        try
        {
            var vtbl = *(nint**)ptr;
            var removeFn = (delegate* unmanaged[Stdcall]<nint, long, int>)vtbl[9];
            _ = removeFn(ptr, _token);
        }
        finally
        {
            Marshal.Release(ptr);
        }
    }

    private static nint CreateVtbl()
    {
        var vtbl = (nint*)RuntimeHelpers.AllocateTypeAssociatedMemory(typeof(DownloadStartingSubscription), sizeof(nint) * 4);
        vtbl[0] = (nint)(delegate* unmanaged[Stdcall]<nint, Guid*, nint*, int>)&QueryInterface;
        vtbl[1] = (nint)(delegate* unmanaged[Stdcall]<nint, uint>)&AddRef;
        vtbl[2] = (nint)(delegate* unmanaged[Stdcall]<nint, uint>)&Release;
        vtbl[3] = (nint)(delegate* unmanaged[Stdcall]<nint, nint, nint, int>)&Invoke;
        return (nint)vtbl;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int QueryInterface(nint thisPtr, Guid* riid, nint* ppv)
    {
        if (thisPtr == 0 || riid == null || ppv == null) return unchecked((int)0x80004003);
        var iid = *riid;
        if (iid == IidIUnknown || iid == IidIAgileObject || iid == IidDownloadStartingHandler)
        {
            _ = AddRefCore((HandlerComObject*)thisPtr);
            *ppv = thisPtr;
            return 0;
        }
        *ppv = 0;
        return unchecked((int)0x80004002);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static uint AddRef(nint thisPtr) => AddRefCore((HandlerComObject*)thisPtr);

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static uint Release(nint thisPtr) => ReleaseCore((HandlerComObject*)thisPtr);

    private static uint AddRefCore(HandlerComObject* obj) =>
        (uint)Interlocked.Increment(ref obj->RefCount);

    private static uint ReleaseCore(HandlerComObject* obj)
    {
        var count = Interlocked.Decrement(ref obj->RefCount);
        if (count == 0)
        {
            if (obj->GcHandle != 0)
            {
                GCHandle.FromIntPtr(obj->GcHandle).Free();
                obj->GcHandle = 0;
            }
            NativeMemory.Free(obj);
        }
        return (uint)count;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int Invoke(nint thisPtr, nint senderPtr, nint argsPtr)
    {
        if (thisPtr == 0 || argsPtr == 0) return unchecked((int)0x80004003);
        try
        {
            var obj = (HandlerComObject*)thisPtr;
            if (obj->GcHandle == 0) return unchecked((int)0x80004005);
            if (GCHandle.FromIntPtr(obj->GcHandle).Target is DownloadStartingHandler handler)
                handler(new(argsPtr));
            return 0;
        }
        catch
        {
            return unchecked((int)0x80004005);
        }
    }
}

internal static unsafe class BrowserDownloadAbi
{
    internal static string ReadAndFreeHString(nint hstring)
    {
        if (hstring == 0) return "";
        try
        {
            var buffer = WindowsGetStringRawBuffer(hstring, out var length);
            return buffer == null || length == 0 ? "" : new string(buffer, 0, checked((int)length));
        }
        finally
        {
            _ = WindowsDeleteString(hstring);
        }
    }

    [DllImport("api-ms-win-core-winrt-string-l1-1-0.dll", ExactSpelling = true)]
    internal static extern int WindowsCreateString([MarshalAs(UnmanagedType.LPWStr)] string sourceString, uint length, out nint hstring);

    [DllImport("api-ms-win-core-winrt-string-l1-1-0.dll", ExactSpelling = true)]
    internal static extern int WindowsDeleteString(nint hstring);

    [DllImport("api-ms-win-core-winrt-string-l1-1-0.dll", ExactSpelling = true)]
    private static extern char* WindowsGetStringRawBuffer(nint hstring, out uint length);
}
