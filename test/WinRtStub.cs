// Заглушка C#-проекции WinRT (как её видит компилятор .NET Framework) - только для проверки компиляции.
using System.Collections.Generic;
namespace Windows.Storage.Streams
{
    using Windows.Foundation;
    public interface IBuffer { uint Capacity { get; } uint Length { get; set; } }
    public interface IInputStream : System.IDisposable { }
    public interface IRandomAccessStream : IInputStream { ulong Size { get; set; } }
    public interface IRandomAccessStreamWithContentType : IRandomAccessStream { }
    public interface IRandomAccessStreamReference { IAsyncOperation<IRandomAccessStreamWithContentType> OpenReadAsync(); }
    public sealed class DataReaderLoadOperation : IAsyncOperation<uint>
    {
        readonly uint value; AsyncOperationCompletedHandler<uint> handler;
        public DataReaderLoadOperation(uint value) { this.value = value; }
        public AsyncStatus Status { get { return AsyncStatus.Completed; } }
        public AsyncOperationCompletedHandler<uint> Completed { get { return handler; } set { handler = value; if (value != null) value(this, AsyncStatus.Completed); } }
        public uint GetResults() { return value; }
    }
    public sealed class DataReader : System.IDisposable
    {
        readonly WinRtFakes.FakeStream stream;
        public DataReader(IInputStream inputStream) { stream = (WinRtFakes.FakeStream)inputStream; }
        public DataReaderLoadOperation LoadAsync(uint count) { return new DataReaderLoadOperation(System.Math.Min(count, (uint)stream.Bytes.Length)); }
        public void ReadBytes(byte[] value) { System.Array.Copy(stream.Bytes, value, value.Length); }
        public uint UnconsumedBufferLength { get { return (uint)stream.Bytes.Length; } }
        public void Dispose() { }
    }
}
namespace WinRtFakes
{
    using Windows.Foundation;
    using Windows.Storage.Streams;
    public sealed class FakeOp<T> : IAsyncOperation<T>
    {
        readonly T value; readonly AsyncStatus status; AsyncOperationCompletedHandler<T> handler;
        public FakeOp(T value) : this(value, AsyncStatus.Completed) { }
        public FakeOp(T value, AsyncStatus status) { this.value = value; this.status = status; }
        public AsyncStatus Status { get { return status; } }
        public AsyncOperationCompletedHandler<T> Completed { get { return handler; } set { handler = value; if (value != null) value(this, status); } }
        public T GetResults() { return value; }
    }
    public sealed class FakeStream : IRandomAccessStreamWithContentType
    {
        public byte[] Bytes; public bool Disposed;
        public ulong Size { get { return (ulong)Bytes.Length; } set { } }
        public void Dispose() { Disposed = true; }
    }
    public sealed class FakeStreamRef : IRandomAccessStreamReference
    {
        public FakeStream Stream = new FakeStream();
        public IAsyncOperation<IRandomAccessStreamWithContentType> OpenReadAsync() { return new FakeOp<IRandomAccessStreamWithContentType>(Stream); }
    }
}
namespace Windows.Media.Control
{
    using Windows.Foundation;
    using Windows.Storage.Streams;
    public enum GlobalSystemMediaTransportControlsSessionPlaybackStatus { Closed = 0, Opened = 1, Changing = 2, Stopped = 3, Playing = 4, Paused = 5 }
    public sealed class CurrentSessionChangedEventArgs { }
    public sealed class SessionsChangedEventArgs { }
    public sealed class MediaPropertiesChangedEventArgs { }
    public sealed class PlaybackInfoChangedEventArgs { }
    public sealed class TimelinePropertiesChangedEventArgs { }
    public sealed class GlobalSystemMediaTransportControlsSessionTimelineProperties
    {
        public System.TimeSpan StartTime { get; set; } public System.TimeSpan EndTime { get; set; } public System.TimeSpan Position { get; set; }
        public System.DateTimeOffset LastUpdatedTime { get; set; } public System.TimeSpan MinSeekTime { get; set; } public System.TimeSpan MaxSeekTime { get; set; }
    }
    public sealed class GlobalSystemMediaTransportControlsSessionPlaybackControls
    {
        public bool IsPlayPauseToggleEnabled { get; set; } public bool IsPlayEnabled { get; set; } public bool IsPauseEnabled { get; set; }
        public bool IsNextEnabled { get; set; } public bool IsPreviousEnabled { get; set; } public bool IsPlaybackPositionEnabled { get; set; }
    }
    public sealed class GlobalSystemMediaTransportControlsSessionPlaybackInfo
    {
        public GlobalSystemMediaTransportControlsSessionPlaybackStatus PlaybackStatus { get; set; }
        public GlobalSystemMediaTransportControlsSessionPlaybackControls Controls { get; set; }
        public double? PlaybackRate { get; set; }
    }
    public sealed class GlobalSystemMediaTransportControlsSessionMediaProperties
    {
        public string Title { get; set; } public string Artist { get; set; } public string AlbumTitle { get; set; }
        public IRandomAccessStreamReference Thumbnail { get; set; }
    }
    public sealed class GlobalSystemMediaTransportControlsSession
    {
        public string SourceAppUserModelId { get; set; }
        public GlobalSystemMediaTransportControlsSessionMediaProperties Props = new GlobalSystemMediaTransportControlsSessionMediaProperties();
        public GlobalSystemMediaTransportControlsSessionPlaybackInfo Info = new GlobalSystemMediaTransportControlsSessionPlaybackInfo();
        public int Toggles, Nexts, Prevs; public bool Accept = true; public long LastSeek = -1;
        public GlobalSystemMediaTransportControlsSessionTimelineProperties Timeline = new GlobalSystemMediaTransportControlsSessionTimelineProperties();
        public event TypedEventHandler<GlobalSystemMediaTransportControlsSession, TimelinePropertiesChangedEventArgs> TimelinePropertiesChanged;
        public GlobalSystemMediaTransportControlsSessionTimelineProperties GetTimelineProperties() { return Timeline; }
        public IAsyncOperation<bool> TryChangePlaybackPositionAsync(long requestedPlaybackPosition) { LastSeek = requestedPlaybackPosition; return new WinRtFakes.FakeOp<bool>(Accept); }
        public void RaiseTimeline() { var h = TimelinePropertiesChanged; if (h != null) h(this, new TimelinePropertiesChangedEventArgs()); }
        public event TypedEventHandler<GlobalSystemMediaTransportControlsSession, MediaPropertiesChangedEventArgs> MediaPropertiesChanged;
        public event TypedEventHandler<GlobalSystemMediaTransportControlsSession, PlaybackInfoChangedEventArgs> PlaybackInfoChanged;
        public IAsyncOperation<GlobalSystemMediaTransportControlsSessionMediaProperties> TryGetMediaPropertiesAsync() { return new WinRtFakes.FakeOp<GlobalSystemMediaTransportControlsSessionMediaProperties>(Props); }
        public GlobalSystemMediaTransportControlsSessionPlaybackInfo GetPlaybackInfo() { return Info; }
        public IAsyncOperation<bool> TryTogglePlayPauseAsync() { Toggles++; return new WinRtFakes.FakeOp<bool>(Accept); }
        public int Pauses, Plays;
        public IAsyncOperation<bool> TryPauseAsync() { Pauses++; return new WinRtFakes.FakeOp<bool>(Accept); }
        public IAsyncOperation<bool> TryPlayAsync() { Plays++; return new WinRtFakes.FakeOp<bool>(Accept); }
        public IAsyncOperation<bool> TrySkipNextAsync() { Nexts++; return new WinRtFakes.FakeOp<bool>(Accept); }
        public IAsyncOperation<bool> TrySkipPreviousAsync() { Prevs++; return new WinRtFakes.FakeOp<bool>(Accept); }
        public void RaiseProps() { var h = MediaPropertiesChanged; if (h != null) h(this, new MediaPropertiesChangedEventArgs()); }
        public void RaisePlayback() { var h = PlaybackInfoChanged; if (h != null) h(this, new PlaybackInfoChangedEventArgs()); }
        public int Subscribers { get { return (MediaPropertiesChanged == null ? 0 : MediaPropertiesChanged.GetInvocationList().Length) + (PlaybackInfoChanged == null ? 0 : PlaybackInfoChanged.GetInvocationList().Length) + (TimelinePropertiesChanged == null ? 0 : TimelinePropertiesChanged.GetInvocationList().Length); } }
    }
    public sealed class GlobalSystemMediaTransportControlsSessionManager
    {
        public static GlobalSystemMediaTransportControlsSessionManager Instance = new GlobalSystemMediaTransportControlsSessionManager();
        public GlobalSystemMediaTransportControlsSession Current;
        public static IAsyncOperation<GlobalSystemMediaTransportControlsSessionManager> RequestAsync() { return new WinRtFakes.FakeOp<GlobalSystemMediaTransportControlsSessionManager>(Instance); }
        public GlobalSystemMediaTransportControlsSession GetCurrentSession() { return Current; }
        public event TypedEventHandler<GlobalSystemMediaTransportControlsSessionManager, CurrentSessionChangedEventArgs> CurrentSessionChanged;
        public event TypedEventHandler<GlobalSystemMediaTransportControlsSessionManager, SessionsChangedEventArgs> SessionsChanged;
        public void RaiseCurrent() { var h = CurrentSessionChanged; if (h != null) h(this, new CurrentSessionChangedEventArgs()); var h2 = SessionsChanged; if (h2 != null) h2(this, new SessionsChangedEventArgs()); }
        public int Subscribers { get { return (CurrentSessionChanged == null ? 0 : CurrentSessionChanged.GetInvocationList().Length) + (SessionsChanged == null ? 0 : SessionsChanged.GetInvocationList().Length); } }
    }
}
namespace Windows.Security.Cryptography
{
    public static class CryptographicBuffer
    {
        public static Windows.Storage.Streams.IBuffer CreateFromByteArray(byte[] value) { return null; }
        public static void CopyToByteArray(Windows.Storage.Streams.IBuffer buffer, out byte[] value) { value = new byte[0]; }
    }
}
namespace Windows.Foundation
{
    public delegate void TypedEventHandler<TSender, TResult>(TSender sender, TResult args);
    public enum AsyncStatus { Started = 0, Completed = 1, Canceled = 2, Error = 3 }
    public interface IAsyncInfo { AsyncStatus Status { get; } }
    public delegate void AsyncOperationCompletedHandler<TResult>(IAsyncOperation<TResult> asyncInfo, AsyncStatus asyncStatus);
    public interface IAsyncOperation<TResult> : IAsyncInfo { AsyncOperationCompletedHandler<TResult> Completed { get; set; } TResult GetResults(); }
    // Чтобы заглушка, как и настоящая проекция, конфликтовала с System.Drawing по этим именам при using Windows.Foundation.
    public struct Point { } public struct Size { } public struct Rect { }
}
namespace Windows.Devices.Bluetooth { public enum BluetoothError { Success, RadioNotAvailable, ResourceInUse, DeviceNotConnected, OtherError, DisabledByPolicy, NotSupported, DisabledByUser, ConsentRequired, TransportNotSupported } }
namespace Windows.Devices.Bluetooth.Advertisement
{
    using Windows.Foundation;
    using Windows.Storage.Streams;
    public enum BluetoothLEScanningMode { Passive = 0, Active = 1, None = 2 }
    public sealed class BluetoothLEAdvertisementBytePattern
    {
        public BluetoothLEAdvertisementBytePattern() { }
        public BluetoothLEAdvertisementBytePattern(byte dataType, short offset, IBuffer data) { }
    }
    public sealed class BluetoothLEAdvertisementFilter { public IList<BluetoothLEAdvertisementBytePattern> BytePatterns { get { return new List<BluetoothLEAdvertisementBytePattern>(); } } }
    public sealed class BluetoothLEManufacturerData { public ushort CompanyId { get; set; } public IBuffer Data { get; set; } }
    public sealed class BluetoothLEAdvertisement { public IReadOnlyList<BluetoothLEManufacturerData> GetManufacturerDataByCompanyId(ushort companyId) { return new List<BluetoothLEManufacturerData>(); } }
    public sealed class BluetoothLEAdvertisementReceivedEventArgs { public short RawSignalStrengthInDBm { get { return 0; } } public ulong BluetoothAddress { get { return 0; } } public BluetoothLEAdvertisement Advertisement { get { return null; } } }
    public sealed class BluetoothLEAdvertisementWatcherStoppedEventArgs { public Windows.Devices.Bluetooth.BluetoothError Error { get { return 0; } } }
    public sealed class BluetoothLEAdvertisementWatcher
    {
        public BluetoothLEScanningMode ScanningMode { get; set; }
        public BluetoothLEAdvertisementFilter AdvertisementFilter { get { return new BluetoothLEAdvertisementFilter(); } }
        public event TypedEventHandler<BluetoothLEAdvertisementWatcher, BluetoothLEAdvertisementReceivedEventArgs> Received;
        public event TypedEventHandler<BluetoothLEAdvertisementWatcher, BluetoothLEAdvertisementWatcherStoppedEventArgs> Stopped;
        public void Start() { }
        public void Stop() { }
    }
}
